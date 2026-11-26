import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Whether Play starts the best source right away instead of opening the
/// source picker.
abstract final class QuickPlaySettings {
  static const _key = 'quickPlayEnabled';

  /// Written by Home the first time it is shown, so at startup its absence
  /// means this install has never reached Home: a fresh install.
  static const _firstRunSignalKey = 'home_intro_seen';

  static final ValueNotifier<bool> enabled = ValueNotifier<bool>(false);

  /// Reads the stored choice. With none stored, a fresh install starts on and
  /// an existing install starts off, so an upgrade never changes behaviour;
  /// the default is written back so it stays stable once Home sets the signal.
  static Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getBool(_key);
    if (stored != null) {
      enabled.value = stored;
      return;
    }
    final fresh = !(prefs.getBool(_firstRunSignalKey) ?? false);
    enabled.value = fresh;
    await prefs.setBool(_key, fresh);
  }

  static Future<void> setEnabled(bool v) async {
    enabled.value = v;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_key, v);
  }
}
