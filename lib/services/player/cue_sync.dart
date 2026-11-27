// Adapted from VyseTV (GPL-3.0, Ayman): lib/screens/player/subtitle_sync_panel.dart (active-cue binary search, sync-to-cue offset, row layout idea)
import '../subtitles/subtitle_parser.dart';

/// Stable sort by start; drops cues with non-finite times. Returns the same
/// instance when already sorted and clean.
List<SubCue> sortedCues(List<SubCue> cues) {
  var clean = true;
  for (var i = 0; i < cues.length; i++) {
    final c = cues[i];
    if (!c.start.isFinite || !c.end.isFinite) {
      clean = false;
      break;
    }
    if (i > 0 && cues[i - 1].start > c.start) {
      clean = false;
      break;
    }
  }
  if (clean) return cues;
  final indexed = <MapEntry<int, SubCue>>[];
  for (var i = 0; i < cues.length; i++) {
    final c = cues[i];
    if (c.start.isFinite && c.end.isFinite) indexed.add(MapEntry(i, c));
  }
  indexed.sort((a, b) {
    final d = a.value.start.compareTo(b.value.start);
    return d != 0 ? d : a.key.compareTo(b.key);
  });
  return [for (final e in indexed) e.value];
}

int _lastStartAtOrBefore(List<SubCue> sorted, double t) {
  var lo = 0, hi = sorted.length - 1, ans = -1;
  while (lo <= hi) {
    final mid = (lo + hi) >> 1;
    if (sorted[mid].start <= t) {
      ans = mid;
      lo = mid + 1;
    } else {
      hi = mid - 1;
    }
  }
  return ans;
}

int cueIndexAt(List<SubCue> sorted, double timeSec) {
  if (sorted.isEmpty || timeSec.isNaN) return -1;
  final i = _lastStartAtOrBefore(sorted, timeSec);
  if (i < 0) return -1;
  final lowest = i - 8 < 0 ? 0 : i - 8;
  for (var k = i; k >= lowest; k--) {
    if (timeSec < sorted[k].end) return k;
  }
  return -1;
}

int nearestCueIndex(List<SubCue> sorted, double timeSec) {
  if (sorted.isEmpty) return -1;
  if (timeSec.isNaN) return 0;
  final i = _lastStartAtOrBefore(sorted, timeSec);
  if (i < 0) return 0;
  if (i == sorted.length - 1) return i;
  final before = timeSec - sorted[i].start;
  final after = sorted[i + 1].start - timeSec;
  return after < before ? i + 1 : i;
}

double delayToSyncCue(SubCue cue, double positionSec,
    {double maxAbsSec = 600}) {
  if (!cue.start.isFinite || !positionSec.isFinite) return 0;
  final raw = ((positionSec - cue.start) * 10).round() / 10;
  return raw.clamp(-maxAbsSec, maxAbsSec).toDouble();
}

List<int> searchCues(List<SubCue> sorted, String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return const [];
  final out = <int>[];
  for (var i = 0; i < sorted.length && out.length < 500; i++) {
    if (sorted[i].text.toLowerCase().contains(q)) out.add(i);
  }
  return out;
}

final _ws = RegExp(r'\s+');
final _junk = RegExp(r'[\uFFFD\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F]');

String cueDisplayText(SubCue cue) =>
    cue.text.replaceAll(_junk, '').replaceAll(_ws, ' ').trim();
