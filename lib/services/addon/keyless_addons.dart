import 'package:shared_preferences/shared_preferences.dart';

import '../../models/addon/addon.dart';
import '../debrid/debrid_key_health.dart';

/// One addon every install should have, with no account or key needed.
class KeylessAddon {
  /// Stable short name used to remember that the user removed it.
  final String key;
  final String manifestUrl;

  /// Manifest ids this addon is known by.
  final Set<String> ids;

  /// Host of the base URL; an installed addon on this host counts as this one.
  final String host;

  /// When set, the base URL must also contain this text (for shared hosts).
  final String pathMarker;

  const KeylessAddon({
    required this.key,
    required this.manifestUrl,
    required this.host,
    this.ids = const <String>{},
    this.pathMarker = '',
  });

  /// Whether [addon] is this addon, matched by manifest id or base host.
  bool matches(InstalledAddon addon) {
    if (ids.contains(addon.manifest.id)) return true;
    final host = Uri.tryParse(addon.baseUrl)?.host.toLowerCase() ?? '';
    if (host != this.host) return false;
    return pathMarker.isEmpty ||
        addon.baseUrl.toLowerCase().contains(pathMarker);
  }
}

/// The preinstalled keyless addons, the one-time migration bookkeeping, and the
/// rules for offering the free Torrentio when a Debrid key has expired.
abstract final class KeylessAddons {
  static const KeylessAddon torrentio = KeylessAddon(
    key: 'torrentio',
    manifestUrl:
        'https://torrentio.strem.fun/sort=seeders|qualityfilter=480p,scr,cam/manifest.json',
    host: 'torrentio.strem.fun',
    ids: <String>{'com.stremio.torrentio.addon'},
  );

  static const KeylessAddon publicDomain = KeylessAddon(
    key: 'publicdomain',
    manifestUrl:
        'https://caching.stremio.net/publicdomainmovies.now.sh/manifest.json',
    host: 'caching.stremio.net',
    pathMarker: 'publicdomainmovies',
  );

  static const KeylessAddon archiveCinema = KeylessAddon(
    key: 'archivecinema',
    manifestUrl: 'https://stremio-archive-org.vercel.app/manifest.json',
    host: 'stremio-archive-org.vercel.app',
  );

  static const List<KeylessAddon> defaults = <KeylessAddon>[
    torrentio,
    publicDomain,
    archiveCinema,
  ];

  /// Bump to run the migration again for a changed default set.
  static const int migrationVersion = 1;

  static const String versionPrefsKey = 'keyless_addons_migration_version';
  static const String removedPrefsKey = 'keyless_addons_removed';

  /// Keys of default addons the user removed; the migration never re-adds them.
  static Future<Set<String>> removedKeys() async {
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getStringList(removedPrefsKey) ?? const <String>[]).toSet();
  }

  /// Remembers that the user removed [addon], if it is one of the defaults.
  static Future<void> recordRemoval(InstalledAddon addon) async {
    for (final def in defaults) {
      if (!def.matches(addon)) continue;
      final prefs = await SharedPreferences.getInstance();
      final removed = (prefs.getStringList(removedPrefsKey) ?? <String>[])
          .toSet()
        ..add(def.key);
      await prefs.setStringList(removedPrefsKey, removed.toList());
    }
  }

  /// Whether [addon] is a Torrentio-style addon (Torrentio or a host of it).
  static bool isTorrentioStyle(InstalledAddon addon) =>
      addon.manifest.id.toLowerCase().contains('torrentio') ||
      addon.baseUrl.toLowerCase().contains('torrentio');

  /// Whether [addon] is a Torrentio-style addon set up with a Debrid key, either
  /// typed into the URL or as a placeholder the app fills in.
  static bool isDebridTorrentio(InstalledAddon addon) =>
      isTorrentioStyle(addon) &&
      (DebridKeyHealth.hasEmbeddedKey(addon.baseUrl) ||
          DebridKeyHealth.hasPlaceholderKey(addon.baseUrl));

  /// Whether the expired-key notice should offer "Use free Torrentio instead".
  ///
  /// True only when a Debrid-configured Torrentio is installed and the key it
  /// depends on has expired: the app key for a placeholder URL, its own key for
  /// an embedded one.
  static bool shouldOfferSwap({
    required DebridKeyState appKey,
    required Iterable<InstalledAddon> addons,
    required DebridKeyState Function(String baseUrl) addonKeyState,
  }) {
    for (final addon in addons) {
      if (!isDebridTorrentio(addon)) continue;
      if (DebridKeyHealth.hasEmbeddedKey(addon.baseUrl)) {
        if (addonKeyState(addon.baseUrl) == DebridKeyState.expired) {
          return true;
        }
      } else if (appKey == DebridKeyState.expired) {
        return true;
      }
    }
    return false;
  }
}
