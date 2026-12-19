import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../models/addon/addon.dart';
import '../../models/movie/movie.dart';
import '../../models/movie/movie_section.dart';
import '../../utils/search/relevance_scorer.dart';
import '../metadata/metadata_service.dart';
import '../p2p/p2p_settings_service.dart';
import '../storage/json_document_store.dart';
import '../content/content_settings.dart';
import 'keyless_addons.dart';

/// Manages installed Stremio metadata addons.
///
/// - Persists addon list + enabled state to SharedPreferences.
/// - On first launch, installs Cinemeta as default.
/// - Provides [fetchAllHomeSections] to aggregate catalogs across all active addons.
class AddonManager {
  AddonManager._();
  static final AddonManager instance = AddonManager._();

  static const String _storageKey = 'installed_addons_v5';

  static final JsonDocumentStore<List<InstalledAddon>> _store =
      JsonDocumentStore<List<InstalledAddon>>(
        key: _storageKey,
        version: 1,
        decode: (value) => (value as List)
            .map(
              (entry) => InstalledAddon.fromJson(entry as Map<String, dynamic>),
            )
            .toList(),
        encode: (addons) => addons.map((addon) => addon.toJson()).toList(),
        migrations: <int, JsonMigration>{0: (value) => value},
      );

  List<InstalledAddon> _addons = [];
  bool _initialized = false;

  void _ensureBuiltInsExist() {
    bool changed = false;
    if (!_addons.any(
      (a) => a.manifest.id == 'builtin.zplay' || a.baseUrl == 'builtin:zplay',
    )) {
      _addons.add(zplayBuiltin);
      changed = true;
    }
    if (!_addons.any(
      (a) =>
          a.manifest.id == 'builtin.zplayhttp' ||
          a.baseUrl == 'builtin:zplayhttp',
    )) {
      _addons.add(zplayHttpBuiltin);
      changed = true;
    }
    if (changed && _initialized) {
      _save();
    }
  }

  List<InstalledAddon> get addons {
    _ensureBuiltInsExist();
    return List.unmodifiable(_addons);
  }

  /// NSFW-only addons (declared adult, or rated that way by the user) only
  /// contribute content while the global Adult Content switch is on. Hybrid and
  /// SFW addons stay active either way.
  bool _adultAllowed(InstalledAddon addon) =>
      ContentSettings.adultEnabled.value || !addon.isNsfwOnly;

  /// Every addon that passes [test] and is allowed to contribute content.
  ///
  /// The five `active*` getters below differ only in that test; built-ins are
  /// materialised first because they are not persisted until touched.
  List<InstalledAddon> _active(bool Function(InstalledAddon) test) {
    _ensureBuiltInsExist();
    return _addons.where((a) => test(a) && _adultAllowed(a)).toList();
  }

  List<InstalledAddon> get activeAddons => _active((a) => a.enabled);

  List<InstalledAddon> get activeCatalogAddons =>
      _active((a) => a.isCatalogsActive);

  List<InstalledAddon> get activeSearchAddons =>
      _active((a) => a.isSearchActive);

  List<InstalledAddon> get activeSubtitleAddons =>
      _active((a) => a.isSubtitlesActive);

  /// Built-ins never serve as Stremio addons: they are surfaced through
  /// [isZplayActive] and [isZplayHttpActive] instead.
  List<InstalledAddon> get activeStreamAddons =>
      _active((a) => a.isStreamsActive && !a.baseUrl.startsWith('builtin:'));

  bool get isZplayActive {
    _ensureBuiltInsExist();
    final p2p = _addons.firstWhere(
      (a) => a.manifest.id == 'builtin.zplay' || a.baseUrl == 'builtin:zplay',
      orElse: () => zplayBuiltin,
    );
    return p2p.isStreamsActive;
  }

  bool get isZplayHttpActive {
    _ensureBuiltInsExist();
    final http = _addons.firstWhere(
      (a) =>
          a.manifest.id == 'builtin.zplayhttp' ||
          a.baseUrl == 'builtin:zplayhttp',
      orElse: () => zplayHttpBuiltin,
    );
    return http.isStreamsActive;
  }

  /// Returns the logo URL or asset path for a given addon name or id.
  String? getAddonLogo(String addonName) {
    _ensureBuiltInsExist();
    final nameLower = addonName.trim().toLowerCase();
    if (nameLower == 'zplay' ||
        nameLower == 'zplayhttp' ||
        nameLower.startsWith('builtin')) {
      return 'asset:assets/icon_small.png';
    }
    for (final addon in _addons) {
      if (addon.manifest.name.toLowerCase() == nameLower ||
          addon.manifest.id.toLowerCase() == nameLower) {
        if (addon.manifest.logo != null && addon.manifest.logo!.isNotEmpty) {
          return addon.manifest.logo;
        }
      }
    }
    return null;
  }

  static final InstalledAddon zplayBuiltin = InstalledAddon(
    baseUrl: 'builtin:zplay',
    manifest: AddonManifest(
      id: 'builtin.zplay',
      name: 'ZPlay',
      version: '3.0.0',
      description:
          'Built-in BitTorrent P2P streaming engine (TorrServer). Plays torrents, magnets, and infohashes directly.',
      resources: ['stream'],
      types: ['movie', 'series', 'anime'],
      idPrefixes: ['tt', 'tmdb:', 'kitsu:', 'mal:'],
      catalogs: [],
    ),
    enabled: true,
    enableCatalogs: false,
    enableSearch: false,
    enableSubtitles: false,
    enableStreams: true,
  );

  static final InstalledAddon zplayHttpBuiltin = InstalledAddon(
    baseUrl: 'builtin:zplayhttp',
    manifest: AddonManifest(
      id: 'builtin.zplayhttp',
      name: 'ZPlayHTTP',
      version: '3.0.0',
      description:
          'Built-in fast HTTP stream scrapers (111477, Cinejoy, Vuflix, Movy, RiveStream, Vadapav, VidCore, VidSrc, etc.)',
      resources: ['stream'],
      types: ['movie', 'series', 'anime'],
      idPrefixes: ['tt', 'tmdb:', 'kitsu:', 'mal:'],
      catalogs: [],
    ),
    enabled: true,
    enableCatalogs: false,
    enableSearch: false,
    enableSubtitles: false,
    enableStreams: true,
  );

  // ── Initialization ────────────────────────────────────────────────────

  /// The read currently in flight, so callers that arrive while one is running
  /// wait on it instead of starting a second one.
  Future<void>? _reading;

  /// Loads the installed list once. Later calls are no-ops.
  ///
  /// The startup warm-up and a profile import run concurrently by construction:
  /// the import fires from the shell's first frame, which the deferred service
  /// warm-up is still painting behind. One read is shared, so the two cannot
  /// install the built-ins twice, save twice over each other, or hand
  /// [P2pSettingsService] a list from before the import.
  Future<void> initialize() {
    if (_initialized) return Future<void>.value();
    return _reading ??= _hydrate().whenComplete(() => _reading = null);
  }

  /// Re-reads the installed list from storage.
  ///
  /// [initialize] loads it once, behind an [_initialized] guard, so a profile
  /// import that replaces `installed_addons_v5` under a running app would keep
  /// the pre-import list in memory - and the next [_save] would write that
  /// stale list back over the imported one. Same path as startup, deliberately:
  /// after a restore the running app should hold what a restart would load.
  Future<void> reload() async {
    // Let a read that is already in flight finish first. It applied the list
    // the store held before the import, so reading alongside it would leave
    // which list is in memory decided by which read finished last.
    await _reading;
    _initialized = false;
    await initialize();
  }

  Future<void> _hydrate() async {
    final stored = await _readStored();

    if (stored != null) {
      _addons = List<InstalledAddon>.from(stored);
    }

    // First launch → install Cinemeta. It is seeded as a hybrid source: its
    // catalogs mix mainstream and adult titles, so it must keep working with
    // the Adult Content switch off while still being discoverable under `18+`.
    final freshInstall = _addons.isEmpty;
    if (freshInstall) {
      try {
        await addAddon('https://v3-cinemeta.strem.io');
        for (final addon in _addons) {
          if (addon.manifest.id == 'com.linvo.cinemeta' ||
              addon.baseUrl.contains('cinemeta')) {
            addon.adultRating = AddonAdultRating.hybrid;
          }
        }
        await _save();
      } catch (_) {
        // Offline — will retry next time
      }
    }

    // Keyless defaults: a fresh install waits for them so the first screen
    // already has them; an existing install adds any that are missing in the
    // background.
    if (freshInstall) {
      await runKeylessMigration();
    } else {
      unawaited(runKeylessMigration());
    }

    // Ensure ZPlay P2P engine is registered in the list
    if (!_addons.any(
      (a) => a.manifest.id == 'builtin.zplay' || a.baseUrl == 'builtin:zplay',
    )) {
      _addons.add(zplayBuiltin);
      await _save();
    }

    // Ensure ZPlayHTTP is registered in the list
    if (!_addons.any(
      (a) =>
          a.manifest.id == 'builtin.zplayhttp' ||
          a.baseUrl == 'builtin:zplayhttp',
    )) {
      _addons.add(zplayHttpBuiltin);
      await _save();
    }

    // Sync P2P state
    final p2pAddon = _addons.firstWhere(
      (a) => a.manifest.id == 'builtin.zplay' || a.baseUrl == 'builtin:zplay',
      orElse: () => zplayBuiltin,
    );
    P2pSettingsService.isP2pEnabled.value = p2pAddon.isStreamsActive;

    _initialized = true;
  }

  /// The stored list, read from preferences.
  ///
  /// [readStoredForTesting] stands in for the read so a test can hold one call
  /// in flight while another starts, which preferences alone is too fast to
  /// allow.
  Future<List<InstalledAddon>?> _readStored() async {
    final override = readStoredForTesting;
    if (override != null) {
      final raw = await override();
      if (raw == null) return null;
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .map(
            (entry) => InstalledAddon.fromJson(entry as Map<String, dynamic>),
          )
          .toList();
    }
    return _store.read();
  }

  /// Test seam for [_readStored]. Returns the legacy JSON the store accepts,
  /// so a test can hold one call in flight without building model objects.
  @visibleForTesting
  static Future<String?> Function()? readStoredForTesting;

  // ── Add / Remove / Toggle / Reorder ───────────────────────────────────

  /// Reorder addons by index and persist to storage.
  Future<void> reorderAddons(int oldIndex, int newIndex) async {
    if (oldIndex < 0 || oldIndex >= _addons.length) return;
    if (newIndex < 0 || newIndex > _addons.length) return;

    if (oldIndex < newIndex) {
      newIndex -= 1;
    }
    final item = _addons.removeAt(oldIndex);
    _addons.insert(newIndex, item);
    MetadataService.clearCache();
    await _save();
  }

  /// Move addon up by 1 position.
  Future<void> moveAddonUp(int index) async {
    if (index <= 0 || index >= _addons.length) return;
    final item = _addons.removeAt(index);
    _addons.insert(index - 1, item);
    MetadataService.clearCache();
    await _save();
  }

  /// Move addon down by 1 position.
  Future<void> moveAddonDown(int index) async {
    if (index < 0 || index >= _addons.length - 1) return;
    final item = _addons.removeAt(index);
    _addons.insert(index + 1, item);
    MetadataService.clearCache();
    await _save();
  }

  /// Test seam for the manifest download.
  @visibleForTesting
  static Future<AddonManifest> Function(String baseUrl)?
  manifestFetcherForTesting;

  Future<AddonManifest> _fetchManifest(String baseUrl) {
    final override = manifestFetcherForTesting;
    if (override != null) return override(baseUrl);
    return MetadataService.fetchManifest(baseUrl);
  }

  Future<void>? _keylessMigration;

  /// One-time, versioned migration that installs the keyless default addons
  /// (Torrentio without Debrid, Public Domain Movies, Archive Cinema).
  ///
  /// Skips an addon that is already installed (matched by manifest id or host)
  /// and one the user removed earlier. Offline or failing downloads leave the
  /// version unrecorded, so the next launch tries again. Other addons are never
  /// touched.
  Future<void> runKeylessMigration() =>
      _keylessMigration ??= _keylessMigrate().whenComplete(
        () => _keylessMigration = null,
      );

  Future<void> _keylessMigrate() async {
    final prefs = await SharedPreferences.getInstance();
    if ((prefs.getInt(KeylessAddons.versionPrefsKey) ?? 0) >=
        KeylessAddons.migrationVersion) {
      return;
    }
    final removed = await KeylessAddons.removedKeys();
    var complete = true;
    for (final def in KeylessAddons.defaults) {
      if (removed.contains(def.key)) continue;
      if (_addons.any(def.matches)) continue;
      try {
        await addAddon(def.manifestUrl).timeout(const Duration(seconds: 12));
      } catch (e) {
        if (!e.toString().contains('already installed')) complete = false;
      }
    }
    if (complete) {
      await prefs.setInt(
        KeylessAddons.versionPrefsKey,
        KeylessAddons.migrationVersion,
      );
    }
  }

  /// Replaces every Debrid-configured Torrentio with the free, keyless one.
  ///
  /// The first one is switched in place (Torrentio answers the same manifest id
  /// for every variant, so a second entry could not be installed) and enabled;
  /// any others are disabled. Returns the keyless addon, or null when no
  /// Debrid-configured Torrentio is installed.
  Future<InstalledAddon?> useKeylessTorrentio() async {
    final debrid = _addons.where(KeylessAddons.isDebridTorrentio).toList();
    if (debrid.isEmpty) return null;
    final first = debrid.first;
    final updated = await replaceAddonUrl(
      first.manifest.id,
      KeylessAddons.torrentio.manifestUrl,
    );
    updated.enabled = true;
    for (final other in debrid.skip(1)) {
      other.enabled = false;
    }
    MetadataService.clearCache();
    await _save();
    return updated;
  }

  /// Install an addon by its base URL or manifest URL.
  Future<InstalledAddon> addAddon(String url) async {
    final baseUrl = _normalizeBaseUrl(url);

    // Duplicate check by URL
    if (_addons.any((a) => a.baseUrl == baseUrl)) {
      throw Exception('This addon is already installed');
    }

    final manifest = await _fetchManifest(baseUrl);

    // Duplicate check by addon ID
    if (_addons.any((a) => a.manifest.id == manifest.id)) {
      throw Exception('An addon with ID "${manifest.id}" is already installed');
    }

    final addon = InstalledAddon(
      baseUrl: baseUrl,
      manifest: manifest,
      enabled: true,
    );

    _addons.add(addon);
    MetadataService.clearCache();
    await _save();
    return addon;
  }

  /// Trims a pasted addon URL down to the base URL form the app stores.
  ///
  /// Placeholders such as `{realdebrid}` are preserved, they are resolved when a
  /// request is built and never persisted as a key.
  String _normalizeBaseUrl(String url) {
    var baseUrl = url.trim();

    // Convert stremio:// or stremio: URI scheme to https://
    if (baseUrl.startsWith('stremio://')) {
      baseUrl = 'https://${baseUrl.substring('stremio://'.length)}';
    } else if (baseUrl.startsWith('stremio:')) {
      baseUrl = 'https://${baseUrl.substring('stremio:'.length)}';
    } else if (!baseUrl.startsWith('http://') &&
        !baseUrl.startsWith('https://')) {
      baseUrl = 'https://$baseUrl';
    }

    if (baseUrl.endsWith('/manifest.json')) {
      baseUrl = baseUrl.substring(0, baseUrl.length - '/manifest.json'.length);
    }
    if (baseUrl.endsWith('/')) {
      baseUrl = baseUrl.substring(0, baseUrl.length - 1);
    }
    return baseUrl;
  }

  /// Points an installed addon at a different base URL, keeping its settings.
  ///
  /// Used to connect or disconnect a Debrid configured URL on an addon that is
  /// already installed. [addAddon] refuses this because it rejects duplicate
  /// manifest ids, and a Debrid configured addon keeps the same id (Torrentio
  /// answers `com.stremio.torrentio.addon` for every provider variant), so the
  /// existing entry is replaced in place to preserve the user's ordering and
  /// per-feature toggles. Falls back to a plain install when the id is unknown.
  Future<InstalledAddon> replaceAddonUrl(
    String addonId,
    String newBaseUrl,
  ) async {
    final index = _addons.indexWhere((a) => a.manifest.id == addonId);
    if (index < 0) {
      return addAddon(newBaseUrl);
    }

    final baseUrl = _normalizeBaseUrl(newBaseUrl);
    final manifest = await _fetchManifest(baseUrl);
    final old = _addons[index];
    final updated = InstalledAddon(
      baseUrl: baseUrl,
      manifest: manifest,
      enabled: old.enabled,
      enableCatalogs: old.enableCatalogs,
      enableSearch: old.enableSearch,
      enableSubtitles: old.enableSubtitles,
      enableStreams: old.enableStreams,
      adultRating: old.adultRating,
    );

    _addons[index] = updated;
    MetadataService.clearCache();
    await _save();
    return updated;
  }

  Future<void> removeAddon(String addonId) async {
    if (addonId == 'builtin.zplay' || addonId == 'builtin.zplayhttp') {
      // For built-in providers, disable instead of deleting
      await toggleAddon(addonId, false);
      return;
    }
    for (final addon in _addons.where((a) => a.manifest.id == addonId).toList()) {
      await KeylessAddons.recordRemoval(addon);
    }
    _addons.removeWhere((a) => a.manifest.id == addonId);
    MetadataService.clearCache();
    await _save();
  }

  Future<void> toggleAddon(String addonId, bool enabled) async {
    for (final addon in _addons) {
      if (addon.manifest.id == addonId) {
        addon.enabled = enabled;
        break;
      }
    }
    if (addonId == 'builtin.zplay') {
      await P2pSettingsService.setP2pEnabled(enabled);
    }
    MetadataService.clearCache();
    await _save();
  }

  /// Sets how much adult material an addon serves.
  ///
  /// [AddonAdultRating.nsfw] addons are excluded from every active-addon getter
  /// while the global Adult Content switch is off; hybrid addons stay active and
  /// additionally show up in the Discover 18+ view.
  Future<void> setAddonAdultRating(
    String addonId,
    AddonAdultRating rating,
  ) async {
    for (final addon in _addons) {
      if (addon.manifest.id == addonId) {
        addon.adultRating = rating;
        break;
      }
    }
    MetadataService.clearCache();
    await _save();
  }

  Future<void> updateAddonFeature({
    required String addonId,
    bool? enableCatalogs,
    bool? enableSearch,
    bool? enableSubtitles,
    bool? enableStreams,
  }) async {
    for (final addon in _addons) {
      if (addon.manifest.id == addonId) {
        if (enableCatalogs != null) addon.enableCatalogs = enableCatalogs;
        if (enableSearch != null) addon.enableSearch = enableSearch;
        if (enableSubtitles != null) addon.enableSubtitles = enableSubtitles;
        if (enableStreams != null) addon.enableStreams = enableStreams;
        break;
      }
    }
    if (addonId == 'builtin.zplay' && enableStreams != null) {
      await P2pSettingsService.setP2pEnabled(enableStreams);
    }
    MetadataService.clearCache();
    await _save();
  }

  Future<void> _save() async {
    await _store.write(List<InstalledAddon>.from(_addons));
  }

  // ── Home sections ─────────────────────────────────────────────────────

  /// Fetch all home page sections from every active addon's catalogs.
  /// Each addon's catalogs are fetched concurrently.
  Future<List<MovieSection>> fetchAllHomeSections() async {
    final active = activeCatalogAddons;

    final addonFutures = active.map(_fetchAddonSections);
    final results = await Future.wait(addonFutures);

    final allSections = <MovieSection>[];
    for (final sections in results) {
      allSections.addAll(sections);
    }

    return allSections;
  }

  /// Streams home page sections one by one as they load, so the UI can populate dynamically.
  Stream<MovieSection> streamHomeSections() async* {
    final active = activeCatalogAddons;
    final List<Future<MovieSection?>> sectionFutures = [];

    // 1. Kick off all network requests concurrently
    for (final addon in active) {
      // Only auto-load catalogs where NO extra has isRequired: true
      final catalogsToFetch = addon.manifest.catalogs
          .where((c) => c.canAutoLoadOnHome)
          .toList();

      for (final catalog in catalogsToFetch) {
        sectionFutures.add(() async {
          try {
            // Bound each catalog so one slow (e.g. adult) source can't
            // head-of-line-block later sections past the timeout. Yield
            // order is unchanged, so UI stability is preserved.
            final movies = await MetadataService.fetchCatalog(
              baseUrl: addon.baseUrl,
              type: catalog.type,
              catalogId: catalog.id,
            ).timeout(const Duration(seconds: 10));
            if (movies.isEmpty) return null;

            return MovieSection(
              title: _catalogDisplayName(catalog),
              subtitle: addon.manifest.name,
              contentType: catalog.type,
              addonBaseUrl: addon.baseUrl,
              catalog: catalog,
              movies: movies,
            );
          } catch (_) {
            return null; // Gracefully handle failure
          }
        }());
      }
    }

    // 2. Yield them in order so the UI stays stable (top addons appear first)
    for (final future in sectionFutures) {
      final section = await future;
      if (section != null) yield section;
    }
  }

  Future<List<MovieSection>> _fetchAddonSections(InstalledAddon addon) async {
    // Only auto-load catalogs where NO extra has isRequired: true
    final catalogsToFetch = addon.manifest.catalogs
        .where((c) => c.canAutoLoadOnHome)
        .toList();

    final futures = catalogsToFetch.map((catalog) async {
      try {
        // Same bound as the streamed path: one slow source can't stall the
        // whole home list past the timeout.
        final movies = await MetadataService.fetchCatalog(
          baseUrl: addon.baseUrl,
          type: catalog.type,
          catalogId: catalog.id,
        ).timeout(const Duration(seconds: 10));

        return MovieSection(
          title: _catalogDisplayName(catalog),
          subtitle: addon.manifest.name,
          contentType: catalog.type,
          addonBaseUrl: addon.baseUrl,
          catalog: catalog,
          movies: movies,
        );
      } catch (_) {
        return null;
      }
    }).toList();

    final results = await Future.wait(futures);

    return results
        .where((s) => s != null && s.movies.isNotEmpty)
        .cast<MovieSection>()
        .toList();
  }

  /// Returns all available catalogs from active catalog addons.
  /// Includes selector-only catalogs (e.g. Tag, Performer) for Discover.
  List<({InstalledAddon addon, AddonCatalog catalog})>
  getAvailableDiscoverCatalogs({String? type}) {
    final active = activeCatalogAddons;
    final list = <({InstalledAddon addon, AddonCatalog catalog})>[];
    for (final addon in active) {
      for (final catalog in addon.manifest.catalogs) {
        if (type != null && type.isNotEmpty && catalog.type != type) {
          continue;
        }
        list.add((addon: addon, catalog: catalog));
      }
    }
    return list;
  }

  /// Search across all active addons that support search.
  /// Optionally streams each [MovieSection] via [onSectionResult] as soon as it arrives.
  /// [onSourceError] is called once per addon whose search threw, naming that
  /// addon: the addon is the unit a user installs and blames, so counting per
  /// catalog would turn one dead multi-catalog addon into several phantom
  /// sources.
  Future<List<MovieSection>> searchAll(
    String query, {
    void Function(MovieSection section)? onSectionResult,
    void Function(String source, Object error)? onSourceError,
  }) async {
    final active = activeSearchAddons;
    final futures = <Future<MovieSection?>>[];
    // Keyed by the addon's position in [active] rather than its name, so two
    // addons sharing a display name stay distinct.
    final failures = <int, Object>{};
    void reportFailure(int addonIndex, String name, Object error) {
      if (failures.containsKey(addonIndex)) return;
      failures[addonIndex] = error;
      onSourceError?.call(name, error);
    }

    for (final addon in active) {
      final addonIndex = active.indexOf(addon);
      final addonName = addon.manifest.name;
      // Skip addons whose search extra is known to be ignored (Cinemeta).
      if (!MetadataService.catalogSearchIsTrustworthy(addon.baseUrl)) continue;

      final searchCatalogs = addon.manifest.catalogs
          .where((c) => c.supportsSearch)
          .toList();

      for (final catalog in searchCatalogs) {
        futures.add(() async {
          try {
            final movies = await MetadataService.search(
              baseUrl: addon.baseUrl,
              type: catalog.type,
              catalogId: catalog.id,
              query: query,
            );

            // An addon that answers with zero matches is healthy and simply
            // has nothing for this query. Only a throw is a dead source.
            if (movies.isEmpty) return null;

            // Sort movies within this section by relevance score
            final sortedMovies = List<Movie>.from(movies);
            sortedMovies.sort((a, b) {
              final scoreA = RelevanceScorer.score(title: a.name, query: query);
              final scoreB = RelevanceScorer.score(title: b.name, query: query);
              return scoreB.compareTo(scoreA);
            });

            final section = MovieSection(
              title: _catalogDisplayName(catalog),
              subtitle: addon.manifest.name,
              contentType: catalog.type,
              addonBaseUrl: addon.baseUrl,
              catalog: catalog,
              movies: sortedMovies,
            );

            onSectionResult?.call(section);
            return section;
          } catch (e) {
            reportFailure(addonIndex, addonName, e);
            return null;
          }
        }());
      }
    }

    final results = await Future.wait(futures);
    final validSections = results
        .where((s) => s != null && s.movies.isNotEmpty)
        .cast<MovieSection>()
        .toList();

    // Sort sections by the relevance score of their top match
    validSections.sort((a, b) {
      final topScoreA = a.movies.isNotEmpty
          ? RelevanceScorer.score(title: a.movies.first.name, query: query)
          : 0.0;
      final topScoreB = b.movies.isNotEmpty
          ? RelevanceScorer.score(title: b.movies.first.name, query: query)
          : 0.0;
      return topScoreB.compareTo(topScoreA);
    });

    return validSections;
  }

  /// Fetch catalogs filtered by a specific genre across all active addons.
  Future<List<MovieSection>> fetchByGenre(String genre) async {
    final active = activeCatalogAddons;
    final futures = <Future<MovieSection?>>[];

    for (final addon in active) {
      // Find catalogs that explicitly support filtering by genre via their 'extra' properties.
      final genreCatalogs = addon.manifest.catalogs.where((c) {
        final supportsGenre = c.genres.isNotEmpty;
        final isCinemetaTop =
            addon.manifest.id == 'com.linvo.cinemeta' && c.id == 'top';
        return supportsGenre || isCinemetaTop;
      }).toList();

      for (final catalog in genreCatalogs) {
        futures.add(() async {
          try {
            final movies = await MetadataService.fetchCatalog(
              baseUrl: addon.baseUrl,
              type: catalog.type,
              catalogId: catalog.id,
              genre: genre,
            );

            if (movies.isEmpty) return null;

            return MovieSection(
              title: '${_catalogDisplayName(catalog)} - $genre',
              subtitle: addon.manifest.name,
              contentType: catalog.type,
              addonBaseUrl: addon.baseUrl,
              catalog: catalog,
              movies: movies,
            );
          } catch (_) {
            return null;
          }
        }());
      }
    }

    final results = await Future.wait(futures);
    return results
        .where((s) => s != null && s.movies.isNotEmpty)
        .cast<MovieSection>()
        .toList();
  }

  /// Generate a human-readable name for a catalog.
  /// A Home rail's title. Addons name catalogs per type ("Popular" for films
  /// *and* for series), so two rails would read identically; say which one it
  /// is when the name does not already. Browse keeps [catalogDisplayName]: its
  /// type is chosen separately, so the suffix would only repeat it.
  String _catalogDisplayName(AddonCatalog catalog) {
    final name = catalog.name;
    if (name == null || name.isEmpty) return catalogDisplayName(catalog);
    const labels = {'movie': 'Movies', 'series': 'Series', 'anime': 'Anime'};
    final typeLabel = labels[catalog.type];
    if (typeLabel == null) return name;
    final lower = name.toLowerCase();
    const typeWords = ['movie', 'film', 'series', 'show', 'tv', 'anime'];
    return typeWords.any(lower.contains) ? name : '$name $typeLabel';
  }

  String catalogDisplayName(AddonCatalog catalog) {
    if (catalog.name != null && catalog.name!.isNotEmpty) {
      return catalog.name!;
    }

    final typeLabel = catalog.type == 'series'
        ? 'Series'
        : (catalog.type == 'anime'
              ? 'Anime'
              : (catalog.type == 'collections' || catalog.type == 'collection'
                    ? 'Collections'
                    : (catalog.type == 'movie' ? 'Movies' : catalog.type)));

    switch (catalog.id) {
      case 'top':
        return 'Popular $typeLabel';
      case 'year':
        return 'New $typeLabel';
      case 'imdbRating':
        return 'Top Rated $typeLabel';
      default:
        final id = catalog.id;
        final capitalized = id.isEmpty
            ? id
            : '${id[0].toUpperCase()}${id.substring(1)}';
        return '$capitalized $typeLabel';
    }
  }
}
