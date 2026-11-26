import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:http/io_client.dart';

/// Shared disk cache for the artwork/metadata images the UI streams from addons,
/// TMDB and user catalogs.
///
/// The `cached_network_image` default manager evicts aggressively and keeps a
/// short stale window, which makes browsing back into a catalog re-download
/// every poster. A single named manager keeps posters on disk across sessions
/// and bounds the cache so it cannot grow without limit.
class AppImageCache {
  AppImageCache._();

  static const String cacheKey = 'zplayImages';

  /// Hard budget for the artwork store, kept deliberately generous: on the
  /// television the cache is what stops every rail from re-downloading a wall
  /// of posters, so the count is not shrunk to save a little disk.
  ///
  /// 2000, not 800: measured 2026-11-26 the store was pinned at 800 with
  /// ~300 insertions a day from music, sports, audiobook and anime art, so a
  /// hero still was evicted within about a week and fetched again in full.
  /// The average object is ~175 KB, so the ceiling is ~350 MB of disk.
  static const int maxCachedObjects = 2000;

  /// How long a connect may take before the download gives up.
  ///
  /// The package's default client has no timeout at all, and its queue runs
  /// ten downloads at a time: a host that accepts nothing held a slot until
  /// the OS gave up, and every image behind it waited. Connect only - a slow
  /// but moving download of a large still is left to finish.
  static const Duration connectionTimeout = Duration(seconds: 10);

  /// How long an untouched artwork file may sit before the store's periodic
  /// cleanup is allowed to sweep it.
  ///
  /// Art is resolved keylessly through metahub
  /// (`images.metahub.space/{background,poster,logo}/.../{imdbId}/img`), and
  /// those URLs are content-addressed by immutable IMDb id: the picture at one
  /// never changes, so a "stale" hit is still the correct picture and a short
  /// window would only re-download unchanged art on every revisit. The period
  /// is therefore purely disk reclaim for titles nobody comes back to. When a
  /// cached response really is wrong (dead link, replaced scan), the escape
  /// hatch is Settings -> Clear cache, which empties this store on demand.
  static const Duration stalePeriod = Duration(days: 30);

  static final CacheManager manager = CacheManager(
    Config(
      cacheKey,
      maxNrOfCacheObjects: maxCachedObjects,
      stalePeriod: stalePeriod,
      fileService: HttpFileService(
        httpClient: IOClient(
          HttpClient()..connectionTimeout = connectionTimeout,
        ),
      ),
    ),
  );

  /// Empties the artwork disk cache. Throws if the store cannot be cleared;
  /// callers report that rather than swallowing it.
  ///
  /// Runs through [emptyCacheForTesting] when one is set: `CacheManager`'s
  /// store is an sqflite database behind a platform channel a widget test
  /// cannot open, and the Settings clear control has to be provable there.
  static Future<void> emptyCache() {
    final override = emptyCacheForTesting;
    if (override != null) return override();
    return manager.emptyCache();
  }

  /// Spy hook for [emptyCache]. Production leaves this null.
  @visibleForTesting
  static Future<void> Function()? emptyCacheForTesting;
}
