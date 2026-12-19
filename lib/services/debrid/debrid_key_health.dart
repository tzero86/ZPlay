import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../models/addon/addon.dart';
import '../../models/stream/stream_model.dart';
import '../addon/addon_manager.dart';
import 'debrid_service.dart';
import 'providers/debrid_provider.dart';

/// Health of a Debrid key the app knows about.
enum DebridKeyState {
  /// Not checked yet, or the last check could not decide.
  unknown,

  /// The provider accepted the key.
  ok,

  /// The provider rejected the key.
  expired,

  /// There is no key to check (no selected service, blank key, or an addon
  /// URL without an embedded key).
  none,
}

/// Tracks whether the app key and keys embedded in installed addon URLs are
/// still accepted by their Debrid providers.
///
/// Only hashes of addon URLs and state names are persisted; keys are never
/// stored or logged by this service.
abstract final class DebridKeyHealth {
  static const String _appStateKey = 'debrid_key_health_app_state';
  static const String _addonStatesKey = 'debrid_key_health_addon_states';
  static const String _lastRefreshKey = 'debrid_key_health_last_refresh_v2';

  static const Duration _refreshInterval = Duration(hours: 6);
  static const Duration _verifyTimeout = Duration(seconds: 8);

  static final ValueNotifier<DebridKeyState> _appKey =
      ValueNotifier<DebridKeyState>(DebridKeyState.unknown);
  static final Map<String, DebridKeyState> _addonStates =
      <String, DebridKeyState>{};

  static bool _loaded = false;
  static Future<void>? _loading;
  static int? _lastRefreshMs;
  static DateTime Function() _clock = DateTime.now;
  static Future<DebridKeyCheck> Function(String providerName, String key)?
  _verifier;
  static Timer? _timer;

  static final RegExp _keyOptionPattern = RegExp(
    r'(?<![A-Za-z0-9_])(realdebrid|alldebrid|premiumize|debridlink|torbox|debrid)\s*=\s*([^|/?#&\s]+)',
    caseSensitive: false,
  );

  static final RegExp _placeholderOptionPattern = RegExp(
    r'(?<![A-Za-z0-9_])(realdebrid|alldebrid|premiumize|debridlink|torbox|debrid)\s*=\s*(\{|%7b)',
    caseSensitive: false,
  );

  static const List<String> _debridHostMarkers = <String>[
    'real-debrid.com',
    'torbox.app',
    'alldebrid.com',
    'premiumize.me',
    'debrid-link.com',
  ];

  /// Debrid tags addons put in the stream name or title: `[RD+]`,
  /// `[RD download]`, `[TB]`, `[AD+]`, `[PM]`, `[DL+]`.
  static final RegExp _debridTagPattern = RegExp(
    r'\[(rd|tb|ad|pm|dl)(?=[+\]\s-])',
    caseSensitive: false,
  );

  /// Health of the app's selected Debrid provider key.
  static ValueListenable<DebridKeyState> get appKey => _appKey;

  /// Health of the key embedded in [addonBaseUrl], or [DebridKeyState.none]
  /// when the URL carries no embedded key (including placeholder URLs).
  static DebridKeyState addonKeyState(String addonBaseUrl) {
    final extracted = _extractAddonKey(addonBaseUrl);
    if (extracted == null) return DebridKeyState.none;
    return _addonStates[_hashUrl(addonBaseUrl)] ?? DebridKeyState.unknown;
  }

  /// Whether [url] carries a real key typed into it (not a placeholder).
  static bool hasEmbeddedKey(String url) => _extractAddonKey(url) != null;

  /// Whether [url] holds a placeholder such as `realdebrid={realdebrid}`.
  static bool hasPlaceholderKey(String url) => _hasPlaceholderKey(url);

  /// Re-checks the app key and every installed addon's embedded key.
  ///
  /// Throttled to once every six hours unless [force] is true. Persisted state
  /// is always loaded first so the synchronous getters see it.
  static Future<void> refresh({bool force = false}) async {
    try {
      await _ensureLoaded();
      final nowMs = _clock().millisecondsSinceEpoch;
      final last = _lastRefreshMs;
      if (!force && last != null) {
        final elapsed = nowMs - last;
        if (elapsed >= 0 && elapsed < _refreshInterval.inMilliseconds) {
          return;
        }
      }
      await _refreshKeys();
      _lastRefreshMs = _clock().millisecondsSinceEpoch;
      await _persist();
    } catch (_) {
      // Health checks are best effort and never surface errors.
    }
  }

  /// Starts the periodic health check timer and kicks off an immediate check.
  static void start() {
    if (_timer != null) return;
    _timer = Timer.periodic(_refreshInterval, (_) {
      unawaited(refresh());
    });
    _firstCheck = refresh();
    unawaited(_firstCheck);
  }

  static Future<void>? _firstCheck;

  /// Completes once the startup check has answered, or after [limit]: Play waits
  /// on it so a search started right after launch already knows an expired key.
  static Future<void> settled({Duration limit = const Duration(seconds: 3)}) {
    final first = _firstCheck;
    if (first == null) return Future.value();
    return first.timeout(limit, onTimeout: () {});
  }

  /// Whether [s] can be played without hitting an expired Debrid key.
  ///
  /// Direct and non-Debrid streams are always usable.
  static bool streamUsable(StreamSource s) {
    final isMagnet = s.isMagnet;
    final debridReady = DebridService.isDebridReady.value;
    final debridDependent =
        s.isDebrid ||
        _hasDebridTag(s.name) ||
        _hasDebridTag(s.title) ||
        _hasDebridHostMarker(s.url) ||
        _hasDebridHostMarker(s.externalUrl) ||
        (isMagnet && debridReady);
    if (!debridDependent) return true;

    // An addon with its own key answers for that key; any other debrid stream -
    // including an addon whose URL only holds a placeholder such as
    // `realdebrid={realdebrid}`, which ZPlay fills with the app key at request
    // time - answers for the app key.
    final addonUrl = _findAddonUrlForStream(s);
    if (addonUrl != null && _extractAddonKey(addonUrl) != null) {
      if (addonKeyState(addonUrl) == DebridKeyState.expired) return false;
    } else if (_appKey.value == DebridKeyState.expired) {
      return false;
    }

    if (isMagnet && debridReady && _appKey.value == DebridKeyState.expired) {
      return false;
    }
    return true;
  }

  /// Records that a Debrid request failed authentication.
  ///
  /// With no [addonBaseUrl] the app key is marked expired. With an addon URL
  /// carrying an embedded key that addon is marked expired; a placeholder URL
  /// points at the app key, and anything else is a no-op.
  static void reportAuthFailure({String? addonBaseUrl}) {
    try {
      var changed = false;
      if (addonBaseUrl == null) {
        _appKey.value = DebridKeyState.expired;
        changed = true;
      } else if (_extractAddonKey(addonBaseUrl) != null) {
        _addonStates[_hashUrl(addonBaseUrl)] = DebridKeyState.expired;
        changed = true;
      } else if (_hasPlaceholderKey(addonBaseUrl)) {
        _appKey.value = DebridKeyState.expired;
        changed = true;
      }
      if (changed) unawaited(_persistAfterLoad());
    } catch (_) {
      // Reporting a failure must never throw.
    }
  }

  // ── Testing hooks ──────────────────────────────────────────────────────────

  @visibleForTesting
  static void debugReset() {
    _timer?.cancel();
    _timer = null;
    _appKey.value = DebridKeyState.unknown;
    _addonStates.clear();
    _loaded = false;
    _loading = null;
    _lastRefreshMs = null;
    _verifier = null;
    _clock = DateTime.now;
  }

  @visibleForTesting
  static void debugSetVerifier(
    Future<DebridKeyCheck> Function(String providerName, String key)? verifier,
  ) {
    _verifier = verifier;
  }

  @visibleForTesting
  static void debugSetClock(DateTime Function()? clock) {
    _clock = clock ?? DateTime.now;
  }

  @visibleForTesting
  static ({String alias, String key})? debugExtractAddonKey(String url) =>
      _extractAddonKey(url);

  // ── Refresh internals ──────────────────────────────────────────────────────

  static Future<void> _refreshKeys() async {
    final service = DebridService();
    var selectedService = 'None';
    try {
      selectedService = (await service.getSelectedService()).trim();
    } catch (_) {}
    final selectedProvider = service.providers[selectedService];

    try {
      if (selectedProvider == null ||
          selectedService.isEmpty ||
          selectedService == 'None') {
        _appKey.value = DebridKeyState.none;
      } else {
        final storedKey = await selectedProvider.getKey();
        final key = storedKey?.trim() ?? '';
        if (key.isEmpty) {
          _appKey.value = DebridKeyState.none;
        } else {
          final check = await _runCheck(selectedProvider.name, key);
          _appKey.value = _transition(_appKey.value, check);
        }
      }
    } catch (_) {
      _appKey.value = _transition(
        _appKey.value,
        const DebridKeyCheck.unknown(),
      );
    }

    List<InstalledAddon> addons = const <InstalledAddon>[];
    try {
      await AddonManager.instance.initialize();
      addons = AddonManager.instance.addons;
    } catch (_) {}

    final checked = <String, DebridKeyCheck>{};
    for (final addon in addons) {
      final url = addon.baseUrl;
      if (url.startsWith('builtin:')) continue;
      try {
        final extracted = _extractAddonKey(url);
        if (extracted == null) continue;

        final hash = _hashUrl(url);
        final current = _addonStates[hash] ?? DebridKeyState.unknown;
        final providerName = _providerNameForAlias(
          extracted.alias,
          selectedService,
        );
        if (providerName == null) {
          _addonStates[hash] = _transition(
            current,
            const DebridKeyCheck.unknown(),
          );
          continue;
        }

        final cacheKey = '$providerName\u0000${extracted.key}';
        var check = checked[cacheKey];
        if (check == null) {
          check = await _runCheck(providerName, extracted.key);
          checked[cacheKey] = check;
        }
        _addonStates[hash] = _transition(current, check);
      } catch (_) {
        // One addon failure never aborts the rest.
      }
    }
  }

  static Future<DebridKeyCheck> _runCheck(
    String providerName,
    String key,
  ) async {
    final trimmed = key.trim();
    if (trimmed.isEmpty) return const DebridKeyCheck.unknown();
    try {
      final verifier = _verifier;
      if (verifier != null) {
        return await verifier(providerName, trimmed).timeout(_verifyTimeout);
      }
      final provider = DebridService().providers[providerName];
      if (provider == null) return const DebridKeyCheck.unknown();
      return await provider.checkKey(trimmed).timeout(_verifyTimeout);
    } catch (_) {
      return const DebridKeyCheck.unknown();
    }
  }

  static DebridKeyState _transition(
    DebridKeyState current,
    DebridKeyCheck check,
  ) {
    switch (check.outcome) {
      case DebridKeyCheckOutcome.ok:
        return DebridKeyState.ok;
      case DebridKeyCheckOutcome.expired:
        return DebridKeyState.expired;
      case DebridKeyCheckOutcome.unknown:
        return current == DebridKeyState.expired
            ? DebridKeyState.expired
            : DebridKeyState.unknown;
    }
  }

  static String? _providerNameForAlias(String alias, String selectedService) {
    switch (alias) {
      case 'realdebrid':
        return 'Real-Debrid';
      case 'torbox':
        return 'TorBox';
      case 'alldebrid':
        return 'AllDebrid';
      case 'premiumize':
        return 'Premiumize';
      case 'debridlink':
        return 'Debrid-Link';
      case 'debrid':
        return DebridService().providers[selectedService]?.name;
    }
    return null;
  }

  // ── Stream helpers ─────────────────────────────────────────────────────────

  static String? _findAddonUrlForStream(StreamSource s) {
    final addonName = s.addonName.trim().toLowerCase();
    final providerId = s.providerId?.trim().toLowerCase() ?? '';
    try {
      for (final addon in AddonManager.instance.addons) {
        final id = addon.manifest.id.trim().toLowerCase();
        final name = addon.manifest.name.trim().toLowerCase();
        final matchesName =
            addonName.isNotEmpty && (name == addonName || id == addonName);
        final matchesProvider = providerId.isNotEmpty && id == providerId;
        if (!matchesName && !matchesProvider) continue;
        if (_extractAddonKey(addon.baseUrl) != null) return addon.baseUrl;
      }
    } catch (_) {}
    return null;
  }

  static bool _hasDebridTag(String? label) =>
      label != null && _debridTagPattern.hasMatch(label);

  static bool _hasDebridHostMarker(String? url) {
    if (url == null || url.isEmpty) return false;
    final lower = url.toLowerCase();
    for (final marker in _debridHostMarkers) {
      if (lower.contains(marker)) return true;
    }
    return false;
  }

  // ── URL key extraction ─────────────────────────────────────────────────────

  static ({String alias, String key})? _extractAddonKey(String url) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return null;
    for (final candidate in _urlCandidates(trimmed)) {
      final match = _matchKeyOption(candidate);
      if (match != null) return match;
    }
    return _matchKeyOption(_decodeComponent(trimmed));
  }

  static Iterable<String> _urlCandidates(String url) sync* {
    final uri = Uri.tryParse(url);
    if (uri != null) {
      for (final segment in uri.pathSegments) {
        if (segment.isNotEmpty) yield segment;
      }
      for (final segment in uri.path.split('/')) {
        if (segment.isEmpty) continue;
        final decoded = _decodeComponent(segment);
        if (decoded != segment) yield decoded;
      }
      if (uri.query.isNotEmpty) {
        yield uri.query;
        final decodedQuery = _decodeComponent(uri.query);
        if (decodedQuery != uri.query) yield decodedQuery;
      }
      for (final entry in uri.queryParameters.entries) {
        yield '${entry.key}=${entry.value}';
      }
    }
    yield url.replaceAll(RegExp('%7C', caseSensitive: false), '|');
  }

  static ({String alias, String key})? _matchKeyOption(String text) {
    if (text.isEmpty) return null;
    for (final match in _keyOptionPattern.allMatches(text)) {
      final alias = match.group(1)!.toLowerCase();
      final key = match.group(2)!;
      if (key.isEmpty) continue;
      final lowerKey = key.toLowerCase();
      if (key.contains('{') ||
          key.contains('}') ||
          lowerKey.contains('%7b') ||
          lowerKey.contains('%7d')) {
        continue;
      }
      return (alias: alias, key: key);
    }
    return null;
  }

  static bool _hasPlaceholderKey(String url) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return false;
    if (_placeholderOptionPattern.hasMatch(trimmed)) return true;
    final decoded = _decodeComponent(trimmed);
    return decoded != trimmed &&
        _placeholderOptionPattern.hasMatch(decoded);
  }

  static String _decodeComponent(String value) {
    try {
      return Uri.decodeComponent(value);
    } catch (_) {
      return value;
    }
  }

  static String _hashUrl(String url) =>
      sha256.convert(utf8.encode(url.trim())).toString();

  // ── Persistence ────────────────────────────────────────────────────────────

  static Future<void> _ensureLoaded() {
    if (_loaded) return Future<void>.value();
    final inFlight = _loading;
    if (inFlight != null) return inFlight;
    final future = _loadPersisted().whenComplete(() {
      _loading = null;
    });
    _loading = future;
    return future;
  }

  static Future<void> _loadPersisted() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final storedApp = _parseState(prefs.getString(_appStateKey));
      if (_appKey.value == DebridKeyState.unknown &&
          storedApp != DebridKeyState.unknown) {
        _appKey.value = storedApp;
      }

      final rawAddons = prefs.getString(_addonStatesKey);
      if (rawAddons != null && rawAddons.isNotEmpty) {
        try {
          final decoded = json.decode(rawAddons);
          if (decoded is Map) {
            for (final entry in decoded.entries) {
              final hash = entry.key.toString();
              if (hash.isEmpty) continue;
              final state = _parseState(entry.value?.toString());
              _addonStates.putIfAbsent(hash, () => state);
            }
          }
        } catch (_) {
          // Corrupt stored map is ignored; next refresh rewrites it.
        }
      }

      final storedLast = prefs.getInt(_lastRefreshKey);
      if (storedLast != null) _lastRefreshMs = storedLast;
    } catch (_) {
      // Preferences unavailable: start from the default in-memory state.
    } finally {
      _loaded = true;
    }
  }

  static Future<void> _persistAfterLoad() async {
    try {
      await _ensureLoaded();
      await _persist();
    } catch (_) {}
  }

  static Future<void> _persist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_appStateKey, _appKey.value.name);
      final encoded = <String, String>{
        for (final entry in _addonStates.entries) entry.key: entry.value.name,
      };
      await prefs.setString(_addonStatesKey, json.encode(encoded));
      final last = _lastRefreshMs;
      if (last != null) await prefs.setInt(_lastRefreshKey, last);
    } catch (_) {
      // Persisting health state is best effort.
    }
  }

  static DebridKeyState _parseState(String? name) {
    for (final state in DebridKeyState.values) {
      if (state.name == name) return state;
    }
    return DebridKeyState.unknown;
  }
}
