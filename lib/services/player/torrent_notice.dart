import 'package:shared_preferences/shared_preferences.dart';

/// Remembers whether the one-time peer-to-peer notice has been shown.
abstract final class TorrentNotice {
  static const String prefsKey = 'torrent_first_run_notice_seen';

  static const String message =
      'Torrent streams are peer-to-peer: while you watch, you also share with '
      'other viewers, and they can see your IP address. A VPN is recommended. '
      'You are responsible for what you watch where you live.';

  /// True once, the first time it is asked; it is marked seen at the same time
  /// so it can never come back, even if the dialog is dismissed with Back.
  static Future<bool> claim() async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(prefsKey) ?? false) return false;
    await prefs.setBool(prefsKey, true);
    return true;
  }
}
