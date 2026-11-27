import 'package:flutter_test/flutter_test.dart';
import 'package:zplay/models/player/skip_segment_model.dart';
import 'package:zplay/services/player/chapter_markers.dart';

EngineChapter c(int sec, [String t = '']) =>
    EngineChapter(Duration(seconds: sec), t);
const hour = Duration(hours: 1);

void main() {
  test('classifyChapterTitle recognises opening and ending words', () {
    for (final t in ['OP', 'OP2', 'Opening', 'Intro', 'Introduction']) {
      expect(classifyChapterTitle(t), ChapterKind.intro, reason: t);
    }
    for (final t in ['ED 1', 'Ending', 'Outro']) {
      expect(classifyChapterTitle(t), ChapterKind.outro, reason: t);
    }
    expect(classifyChapterTitle('Credits'), ChapterKind.credits);
    expect(classifyChapterTitle('End Credits'), ChapterKind.credits);
    expect(classifyChapterTitle('Recap'), ChapterKind.recap);
    expect(classifyChapterTitle('Previously'), ChapterKind.recap);
    expect(classifyChapterTitle('Preview'), ChapterKind.preview);
    expect(classifyChapterTitle('Next Time'), ChapterKind.preview);
  });

  test('classifyChapterTitle returns other for generic and empty titles', () {
    for (final t in ['', 'Chapter 3', 'Edge of Tomorrow', 'Part A']) {
      expect(classifyChapterTitle(t), ChapterKind.other, reason: t);
    }
  });

  test('cleanChapterTitle strips control chars and U+FFFD and truncates at 80',
      () {
    expect(cleanChapterTitle('  He\u0000llo�   World\n'), 'He llo World');
    expect(cleanChapterTitle('x' * 500).length, 80);
    expect(cleanChapterTitle(null), '');
  });

  test('cleanChapterTitle blanks generic numbered and timestamp titles', () {
    for (final t in ['Chapter 3', 'Chapitre 12', '00:12:30', '12:30']) {
      expect(cleanChapterTitle(t), '', reason: t);
    }
    expect(cleanChapterTitle('The Heist'), 'The Heist');
  });

  test('sanitizeChapters sorts and collapses duplicates within 500ms', () {
    final out = sanitizeChapters([
      c(60, 'B'),
      c(0),
      const EngineChapter(Duration(milliseconds: 200), 'A'),
    ], hour);
    expect(out, [c(0, 'A'), c(60, 'B')]);
  });

  test('sanitizeChapters drops starts at or beyond duration and negatives', () {
    final out = sanitizeChapters(
        [c(-5, 'n'), c(0, 'a'), c(10, 'b'), c(3600, 'end'), c(4000, 'x')],
        hour);
    expect(out, [c(0, 'a'), c(10, 'b')]);
  });

  test('sanitizeChapters returns empty for a single chapter', () {
    expect(sanitizeChapters([c(0, 'a')], hour), isEmpty);
    expect(sanitizeChapters([], hour), isEmpty);
  });

  test('sanitizeChapters caps at 200 keeping first last and marker kinds', () {
    final raw = [
      for (var i = 0; i < 1000; i++) c(i * 3, i == 500 ? 'Opening' : 'T$i'),
    ];
    final out = sanitizeChapters(raw, const Duration(hours: 2));
    expect(out.length, lessThanOrEqualTo(200));
    expect(out.first, raw.first);
    expect(out.last, raw.last);
    expect(out.contains(raw[500]), isTrue);
  });

  test('sanitizeChapters with unknown duration only sorts and dedupes', () {
    final out =
        sanitizeChapters([c(99999, 'z'), c(0, 'a'), c(0, 'b')], Duration.zero);
    expect(out, [c(0, 'a'), c(99999, 'z')]);
  });

  test('syntheticChapters maps intro and credits segments to titled ticks', () {
    final out = syntheticChapters(const [
      MediaSkipSegment(type: 'intro', startMs: 10000, endMs: 90000),
      MediaSkipSegment(type: 'credits', startMs: 3300000),
    ], hour);
    expect(out.map((e) => e.title), ['Intro', '', 'Credits']);
    expect(out.first.start, const Duration(seconds: 10));
    expect(out[1].start, const Duration(seconds: 90));
  });

  test('syntheticChapters skips null starts and zero length', () {
    final out = syntheticChapters(const [
      MediaSkipSegment(type: 'intro', endMs: 5000),
      MediaSkipSegment(type: 'recap', startMs: 1000, endMs: 1000),
    ], hour);
    expect(out, isEmpty);
  });

  test('chapterSkipSegments finds intro in the first 40 percent', () {
    final out = chapterSkipSegments(
        [c(0, 'Prologue'), c(60, 'Opening'), c(150, 'Part 1')], hour,
        haveTypes: {});
    expect(out.single.type, 'intro');
    expect(out.single.startMs, 60000);
    expect(out.single.endMs, 150000);
  });

  test('chapterSkipSegments ignores an Opening at 55 percent', () {
    final out = chapterSkipSegments(
        [c(0, 'a'), c(1980, 'Opening'), c(2070, 'b')], hour,
        haveTypes: {});
    expect(out, isEmpty);
  });

  test('chapterSkipSegments finds credits after 50 percent', () {
    final out =
        chapterSkipSegments([c(0, 'a'), c(3200, 'Ending')], hour, haveTypes: {});
    expect(out.single.type, 'credits');
    expect(out.single.endMs, 3600000);
  });

  test('chapterSkipSegments respects haveTypes so IntroDB wins', () {
    final out = chapterSkipSegments(
        [c(0, 'a'), c(60, 'Opening'), c(150, 'b'), c(3200, 'Credits')], hour,
        haveTypes: {'intro'});
    expect(out.map((e) => e.type), ['credits']);
  });

  test('chaptersToRail maps start and title one to one', () {
    final r = chaptersToRail([c(0, 'a'), c(5, 'b')]);
    expect(r.map((e) => e.title), ['a', 'b']);
    expect(r[1].start, const Duration(seconds: 5));
  });

  const film = Duration(minutes: 120);
  int m(int min) => min * 60;

  test('a mid-file story chapter called The Ending is not credits', () {
    final out = chapterSkipSegments(
        [c(0, 'a'), c(m(66), 'The Ending'), c(m(100), 'b')], film,
        haveTypes: {});
    expect(out, isEmpty);
    final toEnd = chapterSkipSegments(
        [c(0, 'a'), c(m(66), 'The Ending')], film,
        haveTypes: {});
    expect(toEnd, isEmpty);
  });

  test('End Credits as the last 8 percent is credits', () {
    final out = chapterSkipSegments(
        [c(0, 'a'), c(m(110), 'End Credits')], film,
        haveTypes: {});
    expect(out.single.type, 'credits');
  });

  test('Ending running to the end of the file is credits', () {
    final out = chapterSkipSegments([c(0, 'a'), c(m(112), 'Ending')], film,
        haveTypes: {});
    expect(out.single.type, 'credits');
  });

  test('Opening Night is not an intro and Opening Credits is not credits', () {
    expect(classifyChapterTitle('Opening Night'), ChapterKind.other);
    final out = chapterSkipSegments(
        [c(0, 'Opening Credits'), c(90, 'a')], film,
        haveTypes: {});
    expect(out.single.type, 'intro');
  });

  test('Next Episode Preview at the end is a preview', () {
    final out = chapterSkipSegments(
        [c(0, 'a'), c(m(118), 'Next Episode Preview')], film,
        haveTypes: {});
    expect(out.single.type, 'preview');
  });

  test('durationFirstKnown only fires on the zero to known edge', () {
    expect(durationFirstKnown(Duration.zero, hour), isTrue);
    expect(durationFirstKnown(hour, hour * 2), isFalse);
    expect(durationFirstKnown(Duration.zero, Duration.zero), isFalse);
    // A reset to zero on source change re-arms it.
    expect(durationFirstKnown(Duration.zero, hour), isTrue);
  });

  test('chapterReadStillValid discards reads from another open', () {
    expect(chapterReadStillValid(1, 'u', 1, 'u'), isTrue);
    expect(chapterReadStillValid(1, 'u', 2, 'u'), isFalse);
    expect(chapterReadStillValid(1, 'u', 1, 'v'), isFalse);
  });

  test('syntheticChapters accepts any case of segment type', () {
    final out = syntheticChapters(const [
      MediaSkipSegment(type: 'Intro', startMs: 1000, endMs: 5000),
    ], hour);
    expect(out.first.title, 'Intro');
  });

  test('a lone segment without an end gives one chapter, so no rail ticks', () {
    expect(
        syntheticChapters(
            const [MediaSkipSegment(type: 'intro', startMs: 1000)], hour),
        isEmpty);
  });
}
