// Adapted from VyseTV (GPL-3.0, Ayman): lib/screens/player/player_chrome.dart
import 'package:flutter/foundation.dart';

/// A chapter in the video file: where it starts and what it is called.
@immutable
class PlayerChapter {
  const PlayerChapter(this.start, this.title);

  final Duration start;
  final String title;

  @override
  bool operator ==(Object other) =>
      other is PlayerChapter && other.start == start && other.title == title;

  @override
  int get hashCode => Object.hash(start, title);

  @override
  String toString() => 'PlayerChapter($start, $title)';
}

/// The chapter playing at [at]: the last one whose start is at or before it.
///
/// [chapters] must be sorted by start. Null when there are none, or when [at]
/// is before the first.
PlayerChapter? chapterAt(List<PlayerChapter> chapters, Duration at) {
  PlayerChapter? now;
  for (final c in chapters) {
    if (c.start > at) break;
    now = c;
  }
  return now;
}
