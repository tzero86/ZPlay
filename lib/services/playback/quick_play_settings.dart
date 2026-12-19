import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Whether Play starts the best source right away instead of opening the
/// source picker.
abstract final class QuickPlaySettings {
  static const _key = 'quickPlayEnabled';
  static const _versionKey = 'quickPlaySettingsVersion';

  /// Version of the default-behaviour migration. Version 2 turns quick play on
  /// for every install that never stored an explicit choice.
  static const int version = 2;

  static final ValueNotifier<bool> enabled = ValueNotifier<bool>(false);

  /// Reads the stored choice. With none stored, quick play is on — fresh
  /// installs and existing installs that never touched it alike — and the
  /// default is written back so it stays stable. An explicit stored choice,
  /// including false, is always respected.
  static Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getBool(_key);
    final resolved = stored ?? true;
    enabled.value = resolved;
    if (stored == null) {
      await prefs.setBool(_key, resolved);
    }
    if (prefs.getInt(_versionKey) != version) {
      await prefs.setInt(_versionKey, version);
    }
  }

  static Future<void> setEnabled(bool v) async {
    enabled.value = v;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_key, v);
    await prefs.setInt(_versionKey, version);
  }
}
