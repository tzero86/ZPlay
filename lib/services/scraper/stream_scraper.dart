import 'dart:async';
import 'package:flutter/foundation.dart';
import '../../models/stream/stream_model.dart';
import '../debrid/debrid_service.dart';
import '../p2p/p2p_settings_service.dart';
import 'builtin_providers_settings_service.dart';
import 'provider_health.dart';

/// The browser this app's built-in providers present to the sites they scrape.
///
/// Forty-three of the site scrapers carried this string as their own
/// `static const _ua`, so a site that started refusing one Chrome version had
/// to be fixed forty-three times — and three of them had already drifted to
/// other builds. Sites that need a different string (a few check the version)
/// keep their own; this is the default they all agree on.
const String kZplayUserAgent =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

abstract class StreamScraper {
  String get name;
  String get providerId => runtimeType.toString().replaceAll('Scraper', '').toLowerCase();
  String get providerName => runtimeType.toString().replaceAll('Scraper', '');

  /// Yields sources progressively one-by-one as they are resolved.
  Stream<StreamSource> scrapeStream({
    required String type,
    required String title,
    int? year,
    int? season,
    int? episode,
    String? imdbId,
  }) async* {
    final list = await scrape(
      type: type,
      title: title,
      year: year,
      season: season,
      episode: episode,
      imdbId: imdbId,
    );
    for (final s in list) {
      yield s;
    }
  }

  /// Bulk scrape fallback.
  Future<List<StreamSource>> scrape({
    required String type,
    required String title,
    int? year,
    int? season,
    int? episode,
    String? imdbId,
  }) async {
    return [];
  }
}

/// Base for a built-in provider that returns direct HTTP sources.
///
/// Only the name is shared; everything else is the site's own business.
abstract class HttpScraper extends StreamScraper {
  @override
  String get name => 'ZPlayHTTP';
}

class ScraperManager {
  ScraperManager._internal();
  static final ScraperManager instance = ScraperManager._internal();

  final List<StreamScraper> _scrapers = [];
  final List<StreamSubscription> _activeSubscriptions = [];
  bool get hasScrapers => _scrapers.isNotEmpty;

  void registerScraper(StreamScraper scraper) {
    if (!_scrapers.any((s) => s.runtimeType == scraper.runtimeType)) {
      _scrapers.add(scraper);
    }
  }

  void unregisterTorrentScrapers() {
    _scrapers.removeWhere((s) => s.name == 'ZPlay');
  }

  /// Cancels all ongoing scraper executions immediately.
  void cancelActiveScrapes() {
    if (_activeSubscriptions.isNotEmpty) {
      debugPrint('[ScraperManager] Cancelling ${_activeSubscriptions.length} active scrapers...');
      final subs = List<StreamSubscription>.from(_activeSubscriptions);
      _activeSubscriptions.clear();
      for (final sub in subs) {
        sub.cancel();
      }
    }
  }

  Stream<StreamSource> scrapeAll({
    required String type,
    required String title,
    int? year,
    int? season,
    int? episode,
    String? imdbId,
  }) {
    final controller = StreamController<StreamSource>();

    // A torrent scraper stays useful when either the local P2P engine can play
    // the magnet or an active Debrid service can resolve it in the cloud.
    final torrentsUsable = P2pSettingsService.isP2pEnabled.value ||
        DebridService.isDebridReady.value;
    final isCustom = BuiltinProvidersSettingsService.instance.isCustom;

    // The torrent drop both modes share; custom mode then narrows this to the
    // providers the user left enabled.
    final usable = torrentsUsable
        ? _scrapers
        : _scrapers.where((s) => s.name != 'ZPlay');

    final List<StreamScraper> activeScrapers;
    if (isCustom) {
      final filtered = usable.where((s) {
        if (s.name == 'ZPlayHTTP') {
          return BuiltinProvidersSettingsService.instance.isProviderEnabled(s.providerId);
        }
        return true;
      }).toList();

      final hasRegisteredHttp = _scrapers.any((s) => s.name == 'ZPlayHTTP');
      final httpScrapersInFiltered = filtered.where((s) => s.name == 'ZPlayHTTP').toList();
      if (hasRegisteredHttp && httpScrapersInFiltered.isEmpty) {
        debugPrint('[ScraperManager] WARNING: Custom mode has 0 ZPlayHTTP scrapers enabled. Falling back to default enabled HTTP scrapers to prevent scraping outage.');
        filtered.addAll(_scrapers.where((s) => s.name == 'ZPlayHTTP'));
      }

      filtered.sort((a, b) {
        if (a.name == 'ZPlayHTTP' && b.name == 'ZPlayHTTP') {
          final rankA = BuiltinProvidersSettingsService.instance.getProviderRank(a.providerId);
          final rankB = BuiltinProvidersSettingsService.instance.getProviderRank(b.providerId);
          return rankA.compareTo(rankB);
        }
        return 0;
      });
      activeScrapers = filtered;
    } else {
      activeScrapers = usable.toList();
    }

    // Skip built-in providers that are currently benched by repeated failures.
    activeScrapers.removeWhere(
      (s) => s.name == 'ZPlayHTTP' && ProviderHealth.isBenched(s.providerId),
    );

    if (activeScrapers.isEmpty) {
      controller.close();
      return controller.stream;
    }

    debugPrint('[ScraperManager] Scraping across ${activeScrapers.length} active scrapers (${activeScrapers.map((s) => s.runtimeType).join(", ")}) for "$title" (Torrents usable: $torrentsUsable, Custom mode: $isCustom)...');

    int pendingScrapers = activeScrapers.length;
    final seenHashes = <String>{};
    final seenUrls = <String>{};
    final List<StreamSubscription> currentRunSubs = [];

    void checkClose() {
      if (pendingScrapers <= 0 && !controller.isClosed) {
        controller.close();
      }
    }

    controller.onCancel = () {
      for (final s in currentRunSubs) {
        s.cancel();
      }
      _activeSubscriptions.removeWhere((s) => currentRunSubs.contains(s));
      currentRunSubs.clear();
    };

    for (final scraper in activeScrapers) {
      final isBuiltinHttp = scraper.name == 'ZPlayHTTP';
      var foundStreams = false;
      var recorded = false;
      final stopwatch = isBuiltinHttp ? (Stopwatch()..start()) : null;
      final sub = scraper
          .scrapeStream(
        type: type,
        title: title,
        year: year,
        season: season,
        episode: episode,
        imdbId: imdbId,
      )
          .listen(
        (rawSource) {
          foundStreams = true;
          if (controller.isClosed) return;

          final source = (rawSource.providerId == null || rawSource.providerId!.isEmpty)
              ? rawSource.copyWith(
                  providerId: scraper.providerId,
                  providerName: scraper.providerName,
                )
              : rawSource;

          // Without the local P2P engine and without Debrid, a torrent source
          // could not be played at all, so drop it instead of offering a dead row.
          if (!torrentsUsable &&
              (source.addonName == 'ZPlay' ||
                  (source.infoHash != null && source.infoHash!.isNotEmpty))) {
            return;
          }

          // Torrent sources pass directly with deduplication
          if (source.infoHash != null && source.infoHash!.isNotEmpty) {
            final hashLower = source.infoHash!.toLowerCase();
            if (seenHashes.contains(hashLower)) return;
            seenHashes.add(hashLower);
            controller.add(source);
            return;
          }

          final rawUrl = source.url ?? source.externalUrl;
          if (rawUrl != null && rawUrl.startsWith('http')) {
            if (seenUrls.contains(rawUrl)) return;
            seenUrls.add(rawUrl);
            // Emit immediately as streams are found so the UI displays them progressively!
            controller.add(source);
          } else {
            controller.add(source);
          }
        },
        onError: (_) {},
        onDone: () {
          if (isBuiltinHttp && !recorded) {
            recorded = true;
            stopwatch!.stop();
            // Playability is not probed here yet; the search pipeline will
            // wire the probe signal later, so found streams are optimistically
            // recorded as playable.
            ProviderHealth.recordResult(
              scraper.providerId,
              foundStreams: foundStreams,
              playable: foundStreams,
              latency: stopwatch.elapsed,
            );
          }
          pendingScrapers--;
          checkClose();
        },
      );
      currentRunSubs.add(sub);
      _activeSubscriptions.add(sub);
    }

    return controller.stream;
  }
}
