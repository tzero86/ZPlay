import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../models/addon/addon.dart';
import '../../models/stream/stream_model.dart';
import '../debrid/debrid_key_health.dart';
import 'addon_manager.dart';

/// Remembers which addons recently answered with an error clip (a short video
/// that says the key is invalid) instead of the stream.
///
/// A flagged addon is skipped by the source search and left out of the source
/// list for [ttl]. Flags are kept by manifest id (or provider name when the
/// addon is not installed), never by URL, so no key is stored. Built-in
/// providers are never flagged.
abstract final class AddonClipFlag {
  static const Duration ttl = Duration(hours: 6);
  static const String _prefsKey = 'addon_clip_flags_v1';

  static final Map<String, int> _flaggedAtMs = <String, int>{};
  static final ValueNotifier<int> _changes = ValueNotifier<int>(0);
  static DateTime Function() _clock = DateTime.now;
  static bool _loaded = false;

  /// Bumps whenever a flag is added, expires or is cleared.
  static ValueListenable<int> get changes => _changes;

  /// Reads the persisted flags. Safe to call more than once.
  static Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = json.decode(raw);
      if (decoded is! Map) return;
      for (final entry in decoded.entries) {
        final value = entry.value;
        if (value is int) _flaggedAtMs.putIfAbsent(entry.key.toString(), () => value);
      }
      _changes.value++;
    } catch (_) {
      // Unreadable flags just mean nothing is flagged.
    }
  }

  /// The flag key for [s]: its installed addon's manifest id, else its
  /// provider or addon name. Null for built-in providers.
  static String? keyFor(StreamSource s) {
    final addon = _installedFor(s);
    if (addon != null) {
      final id = addon.manifest.id.trim().toLowerCase();
      return id.isEmpty || id.startsWith('builtin') ? null : id;
    }
    final name = s.addonName.trim().toLowerCase();
    if (name.isEmpty || name == 'zplayhttp' || name == 'iptv') return null;
    final providerId = s.providerId?.trim().toLowerCase() ?? '';
    return providerId.isNotEmpty ? providerId : name;
  }

  /// Whether the addon behind [s] is currently flagged.
  static bool isFlagged(StreamSource s) {
    final key = keyFor(s);
    return key != null && isKeyFlagged(key);
  }

  /// Whether the addon with manifest id [id] is currently flagged.
  static bool isKeyFlagged(String id) {
    final at = _flaggedAtMs[id.trim().toLowerCase()];
    if (at == null) return false;
    final age = _clock().millisecondsSinceEpoch - at;
    if (age >= 0 && age < ttl.inMilliseconds) return true;
    _flaggedAtMs.remove(id.trim().toLowerCase());
    return false;
  }

  /// The counterpart of [DebridKeyHealth.streamUsable] for addon clips.
  static bool streamUsable(StreamSource s) => !isFlagged(s);

  /// Flags the addon behind [s]. Returns true only when this is a new flag, so
  /// the caller shows its notice once. An addon URL with a debrid key or
  /// placeholder is also reported to [DebridKeyHealth].
  static bool flag(StreamSource s) {
    final key = keyFor(s);
    if (key == null) return false;
    final fresh = !isKeyFlagged(key);
    _flaggedAtMs[key] = _clock().millisecondsSinceEpoch;
    final addon = _installedFor(s);
    if (addon != null &&
        (DebridKeyHealth.hasEmbeddedKey(addon.baseUrl) ||
            DebridKeyHealth.hasPlaceholderKey(addon.baseUrl))) {
      DebridKeyHealth.reportAuthFailure(addonBaseUrl: addon.baseUrl);
    }
    _changes.value++;
    unawaited(_persist());
    return fresh;
  }

  /// Forgets the flag of the addon with manifest id [id].
  static void clear(String id) {
    if (_flaggedAtMs.remove(id.trim().toLowerCase()) == null) return;
    _changes.value++;
    unawaited(_persist());
  }

  /// Installed, enabled addons that are flagged right now.
  static List<InstalledAddon> flaggedAddons() {
    try {
      return <InstalledAddon>[
        for (final a in AddonManager.instance.addons)
          if (a.enabled && isKeyFlagged(a.manifest.id)) a,
      ];
    } catch (_) {
      return const <InstalledAddon>[];
    }
  }

  /// The name to show for the addon behind [s].
  static String displayName(StreamSource s) {
    final name = _installedFor(s)?.manifest.name.trim() ?? '';
    return name.isNotEmpty ? name : s.addonName;
  }

  /// The player notice shown once per flag.
  static String playerNotice(String addonName) =>
      '$addonName sent an error video instead of the stream '
      '(its debrid key may be invalid) - skipping it';

  static InstalledAddon? _installedFor(StreamSource s) {
    final addonName = s.addonName.trim().toLowerCase();
    final providerId = s.providerId?.trim().toLowerCase() ?? '';
    try {
      for (final addon in AddonManager.instance.addons) {
        final id = addon.manifest.id.trim().toLowerCase();
        final name = addon.manifest.name.trim().toLowerCase();
        final matchesName =
            addonName.isNotEmpty && (name == addonName || id == addonName);
        final matchesProvider = providerId.isNotEmpty && id == providerId;
        if (matchesName || matchesProvider) return addon;
      }
    } catch (_) {}
    return null;
  }

  static Future<void> _persist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsKey, json.encode(_flaggedAtMs));
    } catch (_) {}
  }

  @visibleForTesting
  static void debugReset({DateTime Function()? clock}) {
    _flaggedAtMs.clear();
    _loaded = false;
    _clock = clock ?? DateTime.now;
  }
}
