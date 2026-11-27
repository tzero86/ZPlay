import 'package:flutter_test/flutter_test.dart';
import 'package:zplay/services/player/chapter_markers.dart';
import 'package:zplay/services/player/mpv_chapter_reader.dart';

MpvPropertyGetter fake(Map<String, Object> props) => (name) async {
      final v = props[name];
      if (v is Exception) throw v;
      return (v as String?) ?? '';
    };

void main() {
  test('read returns entries with times and cleaned titles', () async {
    final r = MpvChapterReader(fake({
      'chapter-list/count': '2',
      'chapter-list/0/time': '0.000000',
      'chapter-list/0/title': 'Chapter 1',
      'chapter-list/1/time': '90.5',
      'chapter-list/1/title': '  Opening ',
    }));
    expect(await r.read(), [
      const EngineChapter(Duration.zero, ''),
      const EngineChapter(Duration(milliseconds: 90500), 'Opening'),
    ]);
  });

  test('read returns empty when count is zero or non-numeric', () async {
    expect(await MpvChapterReader(fake({'chapter-list/count': '0'})).read(), isEmpty);
    expect(await MpvChapterReader(fake({'chapter-list/count': 'x'})).read(), isEmpty);
    expect(await MpvChapterReader(fake({})).read(), isEmpty);
  });

  test('read skips an entry whose time is not a number', () async {
    final r = MpvChapterReader(fake({
      'chapter-list/count': '2',
      'chapter-list/0/time': 'nan?',
      'chapter-list/1/time': '5',
    }));
    expect((await r.read()).single.start, const Duration(seconds: 5));
  });

  test('read skips an entry whose getter throws and keeps the rest', () async {
    final r = MpvChapterReader(fake({
      'chapter-list/count': '2',
      'chapter-list/0/time': Exception('boom'),
      'chapter-list/1/time': '5',
    }));
    expect((await r.read()).length, 1);
  });

  test('read returns empty when the count getter throws', () async {
    final r = MpvChapterReader(fake({'chapter-list/count': Exception('x')}));
    expect(await r.read(), isEmpty);
  });

  test('read caps at maxCount', () async {
    var calls = 0;
    final r = MpvChapterReader((name) async {
      calls++;
      if (name == 'chapter-list/count') return '100000';
      return name.endsWith('/time') ? '1' : '';
    }, maxCount: 60);
    expect((await r.read()).length, 60);
    expect(calls, lessThan(200));
  });

  test('read tolerates empty titles', () async {
    final r = MpvChapterReader(fake({
      'chapter-list/count': '1',
      'chapter-list/0/time': '3',
    }));
    expect((await r.read()).single.title, '');
  });
}
