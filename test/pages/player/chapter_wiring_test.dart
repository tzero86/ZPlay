import 'package:flutter_test/flutter_test.dart';
import 'package:zplay/models/player/skip_segment_model.dart';
import 'package:zplay/services/player/chapter_markers.dart';
import 'package:zplay/services/player/up_next_logic.dart';

EngineChapter c(int sec, [String t = '']) =>
    EngineChapter(Duration(seconds: sec), t);
const hour = Duration(hours: 1);

void main() {
  test('exo path with IntroDB intro and credits yields two synthetic rail ticks',
      () {
    final plan = buildChapterPlan(
      raw: const [],
      dbSegments: const [
        MediaSkipSegment(type: 'intro', startMs: 10000),
        MediaSkipSegment(type: 'credits', startMs: 3300000),
      ],
      duration: hour,
      isLive: false,
    );
    expect(plan.rail.map((e) => e.title), ['Intro', 'Credits']);
    expect(plan.derivedSegments, isEmpty);
  });

  test('mpv path with chapters and no IntroDB yields chapter-derived intro and credits segments',
      () {
    final plan = buildChapterPlan(
      raw: [c(0, 'a'), c(60, 'Opening'), c(150, 'b'), c(3200, 'Ending')],
      dbSegments: const [],
      duration: hour,
      isLive: false,
    );
    expect(plan.rail.length, 4);
    expect(plan.derivedSegments.map((e) => e.type), ['intro', 'credits']);
  });

  test('IntroDB intro suppresses chapter-derived intro but keeps chapter credits',
      () {
    final plan = buildChapterPlan(
      raw: [c(0, 'a'), c(60, 'Opening'), c(150, 'b'), c(3200, 'Ending')],
      dbSegments: const [
        MediaSkipSegment(type: 'intro', startMs: 5000, endMs: 70000),
      ],
      duration: hour,
      isLive: false,
    );
    expect(plan.derivedSegments.map((e) => e.type), ['credits']);
  });

  test('empty chapters and empty segments yield an empty rail', () {
    final plan = buildChapterPlan(
        raw: const [], dbSegments: const [], duration: hour, isLive: false);
    expect(plan.rail, isEmpty);
    expect(plan.derivedSegments, isEmpty);
  });

  test('live streams and unknown duration yield nothing', () {
    final raw = [c(0, 'a'), c(60, 'Opening')];
    expect(
        buildChapterPlan(
                raw: raw, dbSegments: const [], duration: hour, isLive: true)
            .rail,
        isEmpty);
    expect(
        buildChapterPlan(
                raw: raw,
                dbSegments: const [],
                duration: Duration.zero,
                isLive: false)
            .rail,
        isEmpty);
  });

  test('rebuild after duration becomes known drops chapters beyond duration',
      () {
    final raw = [c(0, 'a'), c(60, 'b'), c(5000, 'late')];
    expect(durationFirstKnown(Duration.zero, hour), isTrue);
    expect(
        buildChapterPlan(
                raw: raw,
                dbSegments: const [],
                duration: Duration.zero,
                isLive: false)
            .rail,
        isEmpty);
    final plan = buildChapterPlan(
        raw: raw, dbSegments: const [], duration: hour, isLive: false);
    expect(plan.rail.map((e) => e.title), ['a', 'b']);
  });

  test('a credits chapter before 50 percent yields no derived credits start',
      () {
    final plan = buildChapterPlan(
      raw: [c(0, 'a'), c(1000, 'Credits'), c(1100, 'b')],
      dbSegments: const [],
      duration: hour,
      isLive: false,
    );
    expect(plan.derivedSegments.where((s) => s.type == 'credits'), isEmpty);
  });

  test('a late End Credits chapter feeds the Up Next window', () {
    final plan = buildChapterPlan(
      raw: [c(0, 'a'), c(3300, 'End Credits')],
      dbSegments: const [],
      duration: hour,
      isLive: false,
    );
    final credits = plan.derivedSegments.single;
    expect(
      upNextWindow(
          position: const Duration(minutes: 56),
          duration: hour,
          creditsStart: credits.start),
      isTrue,
    );
  });
}
