import 'dart:math' as math;

import '../../models/stream/stream_model.dart';

/// Ranks torrent streams for the click-and-play fallback.
///
/// Junk (cam, telesync, screeners, anything under 480p) is dropped. The rest are
/// scored on seeders, resolution and file size, and a torrent that reports zero
/// seeders goes last. Pure: it never touches the network or any app state.
abstract final class TorrentRank {
  static const double _gb = 1024 * 1024 * 1024;

  static final RegExp _junkPattern = RegExp(
    r'(?<![a-z0-9])(?:cam|cam-?rip|hd-?cam|ts|hd-?ts|tele-?sync|telesync|tc|hd-?tc|tele-?cine|scr|screener|dvd-?scr|pdvd|r5)(?![a-z0-9])',
    caseSensitive: false,
  );

  static final RegExp _lowResPattern = RegExp(
    r'(?<![0-9])(?:144|240|360)p',
    caseSensitive: false,
  );

  static final RegExp _remuxPattern = RegExp(r'remux', caseSensitive: false);

  /// Seeder count at which a source counts as healthy.
  static const int healthySeeders = 10;

  static String _text(StreamSource s) => '${s.title ?? ''} ${s.name ?? ''}';

  /// True for cam, telesync and screener rips, and for anything below 480p.
  static bool isJunk(StreamSource s) {
    final text = _text(s);
    return _junkPattern.hasMatch(text) || _lowResPattern.hasMatch(text);
  }

  static bool _isRemux2160(StreamSource s) =>
      s.quality == '4K' && _remuxPattern.hasMatch(_text(s));

  static bool _isHuge(StreamSource s) {
    final bytes = s.sizeBytes;
    return bytes != null && bytes / _gb > 15;
  }

  static bool _isHeavy(StreamSource s) => _isHuge(s) || _isRemux2160(s);

  /// Score for one source; higher is better. [penalise] switches on the
  /// large-file and 2160p remux penalty.
  static double score(StreamSource s, {required bool penalise}) {
    var total = 0.0;

    final seeders = s.seeders;
    if (seeders != null && seeders > 0) {
      total += 30 * math.log(math.min(seeders, 1000) + 1) / math.ln10;
    }

    final quality = s.quality;
    switch (quality) {
      case '1080p':
        total += 40;
      case '4K':
        total += 30;
      case '720p':
        total += 25;
      case '480p':
        total += 10;
      default:
        total += 15;
    }

    final bytes = s.sizeBytes;
    if (bytes != null) {
      final gb = bytes / _gb;
      if (quality == '1080p') {
        if (gb >= 1 && gb <= 4) {
          total += 25;
        } else if (gb < 1) {
          total += 5;
        } else {
          total += 10;
        }
      } else if (quality == '720p') {
        if (gb >= 0.7 && gb <= 2) {
          total += 25;
        } else if (gb < 0.7) {
          total += 5;
        } else {
          total += 8;
        }
      }
    }

    if (penalise && _isHeavy(s)) total -= 60;
    return total;
  }

  /// [sources] without junk, best first. A torrent with a known seeder count of
  /// zero is placed after all the others. Ties keep their original order.
  ///
  /// Very large files and 2160p remuxes are penalised only when some other
  /// torrent has at least [healthySeeders] seeders to take their place.
  static List<StreamSource> rank(Iterable<StreamSource> sources) {
    final kept = sources.where((s) => !isJunk(s)).toList();
    final penalise = kept.any(
      (s) => !_isHeavy(s) && (s.seeders ?? 0) >= healthySeeders,
    );

    final entries = <({StreamSource source, double score, bool dead, int i})>[
      for (var i = 0; i < kept.length; i++)
        (
          source: kept[i],
          score: score(kept[i], penalise: penalise),
          dead: kept[i].seeders == 0,
          i: i,
        ),
    ];
    entries.sort((a, b) {
      if (a.dead != b.dead) return a.dead ? 1 : -1;
      final byScore = b.score.compareTo(a.score);
      return byScore != 0 ? byScore : a.i.compareTo(b.i);
    });
    return [for (final e in entries) e.source];
  }
}
