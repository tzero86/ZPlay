/// The painted, chapter-aware scrub rail inside [PlayerSeekBar]: its caption
/// line, the hover/drag bubble, the held target while a stream catches up, the
/// zero-duration case, RTL, the repaint budget and the grow under focus.
library;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:zplay/dpad/focusable_wrapper.dart';
import 'package:zplay/models/player/player_chapter.dart';
import 'package:zplay/widgets/player/player_seek_bar.dart';

import '../dpad/support/focus_probe.dart';

const _tenMinutes = Duration(minutes: 10);

Widget _host(Widget child, {double width = 960}) => MaterialApp(
  home: Scaffold(
    body: Center(
      child: SizedBox(width: width, child: child),
    ),
  ),
);

class _Bar {
  _Bar({
    Duration position = Duration.zero,
    this.duration = _tenMinutes,
    this.chapters = const [],
    this.ticking = true,
  }) : position = ValueNotifier(position);

  final ValueNotifier<Duration> position;
  final ValueNotifier<Duration?> buffered = ValueNotifier(null);
  final Duration duration;
  final List<PlayerChapter> chapters;
  final bool ticking;
  final seeks = <Duration>[];
  final scrubbing = <bool>[];

  Widget widget() => PlayerSeekBar(
    positionListenable: position,
    duration: duration,
    bufferedListenable: buffered,
    chapters: chapters,
    ticking: ticking,
    onSeek: seeks.add,
    onScrubbingChanged: scrubbing.add,
  );

  void dispose() {
    position.dispose();
    buffered.dispose();
  }
}

Future<_Bar> _pump(
  WidgetTester tester,
  _Bar bar, {
  double width = 960,
  Widget Function(Widget)? wrap,
}) async {
  tester.view.physicalSize = const Size(1280, 720);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  addTearDown(bar.dispose);
  final w = bar.widget();
  await tester.pumpWidget(_host(wrap == null ? w : wrap(w), width: width));
  await tester.pump();
  return bar;
}

Rect _rail(WidgetTester tester) => tester.getRect(find.byKey(PlayerSeekBar.railKey));

Offset _at(WidgetTester tester, double fraction) {
  final r = _rail(tester);
  return Offset(r.left + r.width * fraction, r.center.dy);
}

String? _value(WidgetTester tester) =>
    tester.getSemantics(find.bySemanticsLabel('Playback position')).value;

FocusNode _node(WidgetTester tester) =>
    focusNodeOf(tester, find.byType(FocusableWrapper));

void main() {
  testWidgets('the caption shows the chapter at the playhead', (tester) async {
    await _pump(
      tester,
      _Bar(
        position: const Duration(seconds: 70),
        chapters: const [
          PlayerChapter(Duration.zero, 'A'),
          PlayerChapter(Duration(seconds: 60), 'B'),
        ],
      ),
    );
    expect(find.text('B'), findsOneWidget);
    expect(find.text('A'), findsNothing);
  });

  testWidgets('with no chapters the caption has no chapter text', (tester) async {
    await _pump(tester, _Bar(position: const Duration(seconds: 70)));
    expect(tester.takeException(), isNull);
    expect(find.text('B'), findsNothing);
  });

  testWidgets('the caption shows when it ends', (tester) async {
    await _pump(
      tester,
      _Bar(
        duration: const Duration(minutes: 45),
        position: const Duration(minutes: 15),
      ),
    );
    expect(find.textContaining('ends '), findsOneWidget);
  });

  testWidgets('a narrow caption drops when it ends', (tester) async {
    await _pump(
      tester,
      _Bar(
        duration: const Duration(minutes: 45),
        position: const Duration(minutes: 15),
      ),
      width: 600,
    );
    expect(find.textContaining('ends '), findsNothing);
  });

  testWidgets('hovering shows the bubble with time and chapter, leaving hides it', (
    tester,
  ) async {
    await _pump(
      tester,
      _Bar(chapters: const [PlayerChapter(Duration(minutes: 4), 'Middle')]),
    );
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(_at(tester, 0.5));
    await tester.pump();
    expect(find.text('5:00'), findsOneWidget);
    expect(find.text('Middle'), findsOneWidget);

    await mouse.moveTo(Offset.zero);
    await tester.pump();
    expect(find.text('5:00'), findsNothing);
    expect(find.text('Middle'), findsNothing);
  });

  testWidgets('dragging previews without seeking and commits once on release', (
    tester,
  ) async {
    final bar = await _pump(tester, _Bar());
    final drag = await tester.startGesture(_at(tester, 0.1));
    await tester.pump();
    await drag.moveTo(_at(tester, 0.3));
    await tester.pump();
    await drag.moveTo(_at(tester, 0.6));
    await tester.pump();
    expect(bar.seeks, isEmpty, reason: 'a drag previews, it does not seek');
    await drag.up();
    await tester.pump();
    expect(bar.seeks, [const Duration(minutes: 6)]);
    expect(bar.scrubbing, [true, false]);
  });

  testWidgets('the thumb holds a committed target until the position arrives', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final bar = await _pump(tester, _Bar(position: const Duration(minutes: 1)));

    await tester.tapAt(_at(tester, 0.5));
    await tester.pump();
    expect(bar.seeks, [const Duration(minutes: 5)]);
    expect(_value(tester), '5:00 of 10:00',
        reason: 'the thumb holds the target while the stream catches up');

    bar.position.value = const Duration(minutes: 4, seconds: 59);
    await tester.pump();
    expect(_value(tester), '4:59 of 10:00',
        reason: 'once the position arrives the playhead is followed again');

    bar.position.value = const Duration(minutes: 1);
    await tester.pump();
    await tester.tapAt(_at(tester, 0.5));
    await tester.pump();
    expect(_value(tester), '5:00 of 10:00');
    await tester.pump(const Duration(seconds: 3));
    expect(_value(tester), '1:00 of 10:00',
        reason: 'a target the stream never reaches is let go after 3 s');
    handle.dispose();
  });

  testWidgets('repeated arrows accumulate while the position lags', (tester) async {
    final bar = await _pump(tester, _Bar(position: const Duration(minutes: 1)));
    _node(tester).requestFocus();
    await tester.pump();
    expect(_node(tester).hasFocus, isTrue);

    for (var i = 0; i < 3; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    }
    expect(bar.seeks.last, const Duration(minutes: 1, seconds: 30));

    bar.position.value = const Duration(minutes: 1, seconds: 30);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    expect(bar.seeks.last, const Duration(minutes: 1, seconds: 20));
  });

  testWidgets('a zero-duration rail is inert and paints without error', (tester) async {
    final bar = await _pump(
      tester,
      _Bar(duration: Duration.zero, position: const Duration(seconds: 42)),
    );
    await tester.tapAt(_at(tester, 0.5));
    await tester.pump();
    await tester.dragFrom(_at(tester, 0.1), const Offset(300, 0));
    await tester.pump();
    _node(tester).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();

    expect(bar.seeks, isEmpty);
    expect(bar.scrubbing, isEmpty);
    expect(tester.takeException(), isNull);
    expect(find.text('0:42'), findsOneWidget);
    expect(find.textContaining('ends '), findsNothing);
  });

  testWidgets('in RTL the rail still runs left to right', (tester) async {
    final bar = await _pump(
      tester,
      _Bar(),
      wrap: (w) => Directionality(textDirection: TextDirection.rtl, child: w),
    );
    await tester.tapAt(_at(tester, 0.25));
    await tester.pump();
    expect(bar.seeks, [const Duration(minutes: 2, seconds: 30)]);

    bar.position.value = const Duration(minutes: 2, seconds: 30);
    await tester.pump();
    _node(tester).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    expect(bar.seeks.last, const Duration(minutes: 2, seconds: 40),
        reason: 'right is forward in either direction');
  });

  testWidgets('a rail that is not ticking schedules no frame on a position tick', (
    tester,
  ) async {
    final bar = await _pump(tester, _Bar(ticking: false));
    await tester.pump();
    bar.position.value += const Duration(seconds: 1);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('a ticking rail schedules a frame on a position tick', (tester) async {
    final bar = await _pump(tester, _Bar());
    await tester.pump();
    bar.position.value += const Duration(seconds: 1);
    expect(tester.binding.hasScheduledFrame, isTrue);
  });

  group('the rail grows under D-pad focus', () {
    double grow(WidgetTester tester) =>
        (tester.state(find.byType(PlayerSeekBar)) as dynamic).debugGrow as double;

    final elsewhere = FocusNode(debugLabel: 'elsewhere');
    tearDownAll(elsewhere.dispose);

    Future<_Bar> pumpRemote(WidgetTester tester, {bool reduced = false}) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final bar = _Bar();
      addTearDown(bar.dispose);
      Widget page = Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(width: 960, child: bar.widget()),
              Focus(focusNode: elsewhere, child: const SizedBox(width: 40, height: 40)),
            ],
          ),
        ),
      );
      if (reduced) {
        final inner = page;
        page = Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: inner,
          ),
        );
      }
      await tester.pumpWidget(dpadHost(page));
      await enterRemoteMode(tester);
      return bar;
    }

    testWidgets('and shrinks when focus leaves', (tester) async {
      await pumpRemote(tester);
      expect(grow(tester), 0);
      final node = _node(tester);
      node.requestFocus();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 140));
      expect(grow(tester), 1);

      elsewhere.requestFocus();
      await tester.pump();
      expect(node.hasFocus, isFalse);
      await tester.pump(const Duration(milliseconds: 140));
      expect(grow(tester), 0);
    });

    testWidgets('at once under reduced motion', (tester) async {
      await pumpRemote(tester, reduced: true);
      _node(tester).requestFocus();
      await tester.pump();
      expect(grow(tester), 1);
    });
  });
}
