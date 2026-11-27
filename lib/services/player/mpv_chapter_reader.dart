// Adapted from VyseTV (GPL-3.0, Ayman): lib/screens/player/player_page.dart (chapter-list/* reads)
import 'dart:async';

import 'chapter_markers.dart';

typedef MpvPropertyGetter = Future<String> Function(String name);

/// Reads mpv's `chapter-list/*` properties. Never throws: any failure yields
/// fewer (or no) chapters.
class MpvChapterReader {
  MpvChapterReader(this._get, {this.maxCount = 500});

  final MpvPropertyGetter _get;
  final int maxCount;

  Future<List<EngineChapter>> read() async {
    final int count;
    try {
      count = int.tryParse((await _get('chapter-list/count')).trim()) ?? 0;
    } catch (_) {
      return const [];
    }
    if (count <= 0) return const [];
    final n = count < maxCount ? count : maxCount;
    final out = <EngineChapter>[];
    for (var i = 0; i < n; i++) {
      if (i > 0 && i % 25 == 0) await Future<void>.delayed(Duration.zero);
      try {
        final secs = double.tryParse((await _get('chapter-list/$i/time')).trim());
        if (secs == null || !secs.isFinite) continue;
        String title = '';
        try {
          title = cleanChapterTitle(await _get('chapter-list/$i/title'));
        } catch (_) {}
        out.add(EngineChapter(
          Duration(microseconds: (secs * 1000000).round()),
          title,
        ));
      } catch (_) {
        continue;
      }
    }
    return out;
  }
}
