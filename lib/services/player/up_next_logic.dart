// Trigger rule lifted in logic only from VyseTV (GPL-3.0, Ayman): `_checkUpNext`
// in lib/screens/player/player_page.dart.
import '../../models/movie/video.dart';

/// The episode that follows [current] in season then episode order, or null.
///
/// Season 0 (specials) is ignored unless [current] is itself in it. Entries
/// without an episode number and entries whose `released` date is in the
/// future (relative to [now]) are skipped.
Video? nextEpisodeAfter(List<Video> videos, Video current, {DateTime? now}) {
  final DateTime clock = now ?? DateTime.now();
  final int curSeason = current.season ?? 1;
  final int? curEpisode = current.episode;
  if (curEpisode == null) return null;

  bool before(int s, int e) =>
      s < curSeason || (s == curSeason && e <= curEpisode);

  Video? best;
  for (final Video v in videos) {
    final int? e = v.episode;
    if (e == null) continue;
    final int s = v.season ?? 1;
    if (s == 0 && curSeason != 0) continue;
    if (before(s, e)) continue;
    final DateTime? released = v.released == null
        ? null
        : DateTime.tryParse(v.released!);
    if (released != null && released.isAfter(clock)) continue;
    if (best == null) {
      best = v;
      continue;
    }
    final int bs = best.season ?? 1;
    if (s < bs || (s == bs && e < best.episode!)) best = v;
  }
  return best;
}

/// Whether the Up next card should be on screen at [position].
///
/// It opens at [creditsStart] when that lies past half the runtime, otherwise
/// in the last 4 percent of [duration] clamped to 30..90 seconds.
bool upNextWindow({
  required Duration position,
  required Duration duration,
  Duration? creditsStart,
}) {
  if (duration <= Duration.zero) return false;
  if (creditsStart != null &&
      creditsStart * 2 > duration &&
      creditsStart < duration) {
    return position >= creditsStart;
  }
  final int windowMs = (duration.inMilliseconds * 0.04).round().clamp(
    30000,
    90000,
  );
  return position >= duration - Duration(milliseconds: windowMs);
}
