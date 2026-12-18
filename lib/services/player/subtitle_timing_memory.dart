// Idea from VyseTV (GPL-3.0, Ayman): lib/data/subtitles/sync_memory.dart
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../models/subtitle/subtitle_model.dart';
import '../subtitles/subtitle_parser.dart';

/// The subtitle delay a viewer settled on, remembered on this device per title (and episode) and
/// subtitle file, so the same file opened again for the same title is in time at once.
abstract final class SubtitleTimingMemory {
  static const prefsKey = 'subtitle_timing_memory_v1';

  /// The oldest entries go first.
  static const maxEntries = 300;

  /// Reads and writes run one after the other, so two quick settles never lose one.
  static Future<void> _queue = Future.value();

  /// What a subtitle file is, whichever list it came from.
  static String subtitleId(SubtitleVariant v) => '${v.providerName}|${v.downloadUrl}';

  static String keyFor({
    required String title,
    int? season,
    int? episode,
    required String subtitleId,
  }) => '${title.trim().toLowerCase()}|${season ?? ''}|${episode ?? ''}|$subtitleId';

  static Future<T> _run<T>(Future<T> Function(SharedPreferences prefs) job) {
    final next = _queue.then((_) async => job(await SharedPreferences.getInstance()));
    _queue = next.then((_) {}, onError: (_) {});
    return next;
  }

  static Map<String, dynamic> _all(SharedPreferences prefs) {
    try {
      final j = json.decode(prefs.getString(prefsKey) ?? '{}');
      return j is Map<String, dynamic> ? j : {};
    } catch (_) {
      return {};
    }
  }

  /// The delay in seconds remembered for [key], or null.
  static Future<double?> recall(String key) => _run((prefs) async {
    final v = _all(prefs)[key];
    return v is num && v.isFinite ? v.toDouble() : null;
  });

  /// Remembers [delaySec] for [key]; a delay of zero is nothing to restore, so it forgets.
  static Future<void> remember(String key, double delaySec) => _run((prefs) async {
    final all = _all(prefs)..remove(key);
    if (delaySec.abs() >= 0.05 && delaySec.isFinite) {
      all[key] = (delaySec * 10).round() / 10;
    }
    while (all.length > maxEntries) {
      all.remove(all.keys.first);
    }
    await prefs.setString(prefsKey, json.encode(all));
  });

  static Future<void> forget(String key) => _run((prefs) async {
    final all = _all(prefs);
    if (all.remove(key) != null) await prefs.setString(prefsKey, json.encode(all));
  });

  /// The one shift that turns [before] into [after], or null when the cues moved by different
  /// amounts (a drift correction is not a delay and is not remembered as one).
  static double? uniformShift(List<SubCue> before, List<SubCue> after) {
    if (before.isEmpty || before.length != after.length) return null;
    final shift = after.first.start - before.first.start;
    for (var i = 1; i < before.length; i++) {
      if ((after[i].start - before[i].start - shift).abs() > 0.05) return null;
    }
    return shift;
  }
}
