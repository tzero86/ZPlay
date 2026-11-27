import 'package:flutter_test/flutter_test.dart';
import 'package:zplay/models/movie/video.dart';
import 'package:zplay/services/player/up_next_logic.dart';

Video v(int? s, int? e, {String? released}) =>
    Video(id: 'id-$s-$e', title: 't', season: s, episode: e, released: released);

void main() {
  final now = DateTime(2026, 6, 1);
  Video? next(List<Video> l, Video c) => nextEpisodeAfter(l, c, now: now);

  test('nextEpisodeAfter returns the following episode in the same season', () {
    final l = [v(1, 1), v(1, 2), v(1, 3)];
    expect(next(l, l[0]), l[1]);
  });
  test('nextEpisodeAfter rolls to the next season at a season end', () {
    final l = [v(1, 1), v(1, 2), v(2, 1)];
    expect(next(l, l[1]), l[2]);
  });
  test('nextEpisodeAfter skips season 0 specials', () {
    final l = [v(0, 1), v(1, 1), v(1, 2)];
    expect(next(l, l[1]), l[2]);
    expect(next([v(1, 1), v(0, 1)], v(1, 1)), isNull);
  });
  test('nextEpisodeAfter is null on the final episode', () {
    final l = [v(1, 1), v(1, 2)];
    expect(next(l, l[1]), isNull);
  });
  test('nextEpisodeAfter skips unreleased and numberless entries', () {
    final l = [
      v(1, 1),
      v(1, null),
      v(1, 2, released: '2027-01-01T00:00:00Z'),
      v(1, 3, released: '2020-01-01T00:00:00Z'),
    ];
    expect(next(l, l[0]), l[3]);
    expect(next(l, l[3]), isNull);
  });
  test('nextEpisodeAfter copes with unsorted input', () {
    final l = [v(2, 1), v(1, 2), v(1, 1)];
    expect(next(l, l[2]), l[1]);
    expect(next(l, l[1]), l[0]);
  });

  Duration d(int sec) => Duration(seconds: sec);
  test('upNextWindow uses the last 4 percent clamped to 30 and 90 seconds', () {
    // 10 min: 4% = 24 s -> clamp 30 s.
    expect(upNextWindow(position: d(569), duration: d(600)), isFalse);
    expect(upNextWindow(position: d(570), duration: d(600)), isTrue);
    // 40 min: 4% = 96 s -> clamp 90 s.
    expect(upNextWindow(position: d(2309), duration: d(2400)), isFalse);
    expect(upNextWindow(position: d(2310), duration: d(2400)), isTrue);
    // 30 min: 4% = 72 s.
    expect(upNextWindow(position: d(1727), duration: d(1800)), isFalse);
    expect(upNextWindow(position: d(1728), duration: d(1800)), isTrue);
  });
  test('upNextWindow uses credits start when it is after half the runtime', () {
    expect(
      upNextWindow(
        position: d(2000),
        duration: d(2400),
        creditsStart: d(2000),
      ),
      isTrue,
    );
    expect(
      upNextWindow(
        position: d(1999),
        duration: d(2400),
        creditsStart: d(2000),
      ),
      isFalse,
    );
  });
  test('upNextWindow ignores a credits start before half', () {
    expect(
      upNextWindow(
        position: d(1000),
        duration: d(2400),
        creditsStart: d(900),
      ),
      isFalse,
    );
    expect(
      upNextWindow(
        position: d(2310),
        duration: d(2400),
        creditsStart: d(900),
      ),
      isTrue,
    );
  });
  test('upNextWindow is false for a zero duration', () {
    expect(upNextWindow(position: Duration.zero, duration: Duration.zero), isFalse);
  });

  test('upNextWindow is false for a runtime under 90 seconds', () {
    expect(upNextWindow(position: d(0), duration: d(60)), isFalse);
    expect(upNextWindow(position: d(59), duration: d(89)), isFalse);
  });

  test('shouldShowUpNext needs every condition', () {
    bool show({
      bool isSeries = true,
      bool isLive = false,
      bool loading = false,
      bool stalled = false,
      bool dismissed = false,
      bool inWindow = true,
      bool hasNext = true,
    }) => shouldShowUpNext(
      isSeries: isSeries,
      isLive: isLive,
      loading: loading,
      stalled: stalled,
      dismissed: dismissed,
      inWindow: inWindow,
      hasNext: hasNext,
    );
    expect(show(), isTrue);
    expect(show(isSeries: false), isFalse);
    expect(show(isLive: true), isFalse);
    expect(show(loading: true), isFalse);
    expect(show(stalled: true), isFalse);
    expect(show(dismissed: true), isFalse);
    expect(show(inWindow: false), isFalse);
    expect(show(hasNext: false), isFalse);
  });

  test('upNextPaused freezes for a user pause, an overlay or a load', () {
    bool p({
      bool playing = true,
      Duration remaining = const Duration(seconds: 40),
      bool overlay = false,
      bool loading = false,
    }) => upNextPaused(
      playing: playing,
      remaining: remaining,
      overlayOpen: overlay,
      loading: loading,
    );
    expect(p(), isFalse);
    expect(p(playing: false), isTrue);
    expect(p(playing: false, remaining: d(1)), isFalse);
    expect(p(overlay: true), isTrue);
    expect(p(loading: true), isTrue);
  });
}
