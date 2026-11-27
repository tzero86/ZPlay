import 'package:flutter_test/flutter_test.dart';
import 'package:zplay/services/player/cue_sync.dart';
import 'package:zplay/services/subtitles/subtitle_parser.dart';

SubCue c(double s, double e, [String t = 'x']) =>
    SubCue(start: s, end: e, text: t);

void main() {
  test('sortedCues sorts by start and drops non-finite times', () {
    final r = sortedCues([c(5, 6, 'b'), c(double.nan, 1), c(1, 2, 'a'), c(5, 7, 'c')]);
    expect(r.map((e) => e.text), ['a', 'b', 'c']);
  });
  test('sortedCues returns the same list when already sorted', () {
    final l = [c(1, 2), c(3, 4)];
    expect(identical(sortedCues(l), l), isTrue);
  });
  final l = [c(1, 3), c(5, 7), c(10, 12)];
  test('cueIndexAt finds the cue covering the time', () {
    expect(cueIndexAt(l, 1), 0);
    expect(cueIndexAt(l, 6), 1);
    expect(cueIndexAt(l, 11.9), 2);
  });
  test('cueIndexAt returns -1 in a gap and before the first cue', () {
    expect(cueIndexAt(l, 4), -1);
    expect(cueIndexAt(l, 0.5), -1);
    expect(cueIndexAt(l, 12), -1);
  });
  test('cueIndexAt returns -1 for an empty list', () {
    expect(cueIndexAt(const [], 3), -1);
  });
  test('cueIndexAt prefers a still-covering earlier cue when cues overlap', () {
    final o = [c(0, 100), c(5, 6), c(7, 8)];
    expect(cueIndexAt(o, 7.5), 2);
    expect(cueIndexAt(o, 9), 0);
  });
  test('cueIndexAt over 5000 cues stays fast', () {
    final big = [for (var i = 0; i < 5000; i++) c(i * 2.0, i * 2.0 + 1)];
    final sw = Stopwatch()..start();
    for (var i = 0; i < 10000; i++) {
      expect(cueIndexAt(big, 4000.5), 2000);
    }
    expect(sw.elapsedMilliseconds, lessThan(500));
  });
  test('nearestCueIndex picks the closest start and the earlier on a tie', () {
    expect(nearestCueIndex(l, 4), 1);
    expect(nearestCueIndex(l, 3), 0);
    expect(nearestCueIndex(l, 0), 0);
    expect(nearestCueIndex(l, 99), 2);
  });
  test('nearestCueIndex returns -1 for an empty list', () {
    expect(nearestCueIndex(const [], 1), -1);
  });
  test('delayToSyncCue is position minus start rounded to a tenth', () {
    expect(delayToSyncCue(c(10, 12), 12.34), 2.3);
    expect(delayToSyncCue(c(10, 12), 8), -2.0);
  });
  test('delayToSyncCue is absolute so a prior delay does not change the result', () {
    expect(delayToSyncCue(c(10, 12), 15), 5.0);
    expect(delayToSyncCue(c(10, 12), 15), 5.0);
  });
  test('delayToSyncCue clamps to the max and returns 0 for NaN', () {
    expect(delayToSyncCue(c(0, 1), 5000), 600);
    expect(delayToSyncCue(c(5000, 5001), 0), -600);
    expect(delayToSyncCue(c(0, 1), double.nan), 0);
  });
  test('searchCues is case-insensitive caps at 500 and returns empty for no match', () {
    final many = [for (var i = 0; i < 800; i++) c(i.toDouble(), i + 1.0, 'Hello')];
    expect(searchCues(many, ' hello ').length, 500);
    expect(searchCues(many, 'zzz'), isEmpty);
    expect(searchCues(many, '  '), isEmpty);
  });
  test('cueDisplayText collapses newlines and strips replacement chars', () {
    expect(cueDisplayText(c(0, 1, '  a\n b\uFFFD\t c ')), 'a b c');
    expect(cueDisplayText(c(0, 1, '\uFFFD')), '');
  });
}
