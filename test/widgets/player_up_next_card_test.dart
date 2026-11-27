/// The Up next card: countdown, trace, buttons, and the D-pad rules around them.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zplay/models/movie/video.dart';
import 'package:zplay/widgets/player/player_up_next_card.dart';

import '../dpad/support/focus_probe.dart';

final _ep = Video(id: 'e', title: 'The Next One', season: 2, episode: 5);
const _trace = ValueKey('up-next-trace');

Widget _host(
  Widget card, {
  TextDirection dir = TextDirection.ltr,
  bool reduce = false,
  double textScale = 1,
}) => dpadHost(
  Directionality(
    textDirection: dir,
    child: Builder(
      builder: (c) => MediaQuery(
        data: MediaQuery.of(c).copyWith(
          disableAnimations: reduce,
          textScaler: TextScaler.linear(textScale),
        ),
        child: Scaffold(body: Align(alignment: Alignment.bottomRight, child: card)),
      ),
    ),
  ),
);

Widget _card({
  bool auto = true,
  bool paused = false,
  VoidCallback? onPlay,
  VoidCallback? onCancel,
  bool autofocusPlay = false,
  Duration countdown = const Duration(seconds: 3),
}) => UpNextCard(
  episode: _ep,
  auto: auto,
  paused: paused,
  onPlay: onPlay ?? () {},
  onCancel: onCancel ?? () {},
  countdown: countdown,
  autofocusPlay: autofocusPlay,
);

double _progress(WidgetTester t) =>
    ((t.widget<CustomPaint>(find.byKey(_trace)).painter) as dynamic).progress
        as double;

void main() {
  testWidgets('auto card calls onPlay once after the countdown', (t) async {
    var plays = 0;
    await t.pumpWidget(_host(_card(onPlay: () => plays++)));
    await t.pump(const Duration(milliseconds: 2900));
    expect(plays, 0);
    await t.pump(const Duration(milliseconds: 300));
    await t.pump(const Duration(seconds: 5));
    expect(plays, 1);
  });

  testWidgets('Play now calls onPlay once and the timer end does not call it again',
      (t) async {
    var plays = 0;
    await t.pumpWidget(_host(_card(onPlay: () => plays++)));
    await t.tap(find.text('Play now'));
    await t.pump(const Duration(seconds: 5));
    expect(plays, 1);
  });

  testWidgets('Cancel calls onCancel and the countdown never fires after it',
      (t) async {
    var plays = 0, cancels = 0;
    await t.pumpWidget(
      _host(_card(onPlay: () => plays++, onCancel: () => cancels++)),
    );
    await t.tap(find.text('Cancel'));
    await t.pump(const Duration(seconds: 5));
    expect(cancels, 1);
    expect(plays, 0);
  });

  testWidgets('auto false never fires and paints no trace', (t) async {
    var plays = 0;
    await t.pumpWidget(_host(_card(auto: false, onPlay: () => plays++)));
    await t.pump(const Duration(seconds: 10));
    expect(plays, 0);
    expect(find.byKey(_trace), findsNothing);
    expect(find.textContaining('Starting in'), findsNothing);
  });

  testWidgets('paused freezes the trace and resuming continues from the same progress',
      (t) async {
    final paused = ValueNotifier(false);
    await t.pumpWidget(
      _host(
        ValueListenableBuilder<bool>(
          valueListenable: paused,
          builder: (_, p, _) => _card(paused: p),
        ),
      ),
    );
    await t.pump(const Duration(milliseconds: 1500));
    final mid = _progress(t);
    expect(mid, closeTo(0.5, 0.02));
    paused.value = true;
    await t.pump();
    await t.pump(const Duration(seconds: 4));
    expect(_progress(t), closeTo(mid, 0.001));
    paused.value = false;
    await t.pump();
    await t.pump(const Duration(milliseconds: 750));
    expect(_progress(t), closeTo(0.75, 0.02));
  });

  testWidgets('disposing mid-countdown fires nothing', (t) async {
    var plays = 0;
    await t.pumpWidget(_host(_card(onPlay: () => plays++)));
    await t.pump(const Duration(seconds: 1));
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
    expect(plays, 0);
  });

  testWidgets('autofocusPlay puts the ring on Play now and Right moves to Cancel',
      (t) async {
    await t.pumpWidget(_host(_card(autofocusPlay: true)));
    await enterRemoteMode(t);
    await t.pump(const Duration(milliseconds: 300));
    expect(ringShown(t, find.text('Play now')), isTrue);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await t.pump(const Duration(milliseconds: 100));
    await t.pump(const Duration(milliseconds: 600));
    expect(ringShown(t, find.text('Cancel')), isTrue);
    expect(ringShown(t, find.text('Play now')), isFalse);
  });

  testWidgets('touch mode does not autofocus', (t) async {
    await t.pumpWidget(_host(_card()));
    await t.pump();
    expect(
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<UpNextCard>(),
      isNull,
    );
  });

  testWidgets('reduced motion keeps the countdown but skips the entry animation',
      (t) async {
    var plays = 0;
    await t.pumpWidget(_host(_card(onPlay: () => plays++), reduce: true));
    final fade = t.widget<Opacity>(find.byKey(const ValueKey('up-next-entry')));
    expect(fade.opacity, 1.0);
    await t.pump(const Duration(milliseconds: 1500));
    expect(_progress(t), closeTo(0.5, 0.02));
    await t.pump(const Duration(seconds: 2));
    expect(plays, 1);
  });

  testWidgets('animated entry starts transparent', (t) async {
    await t.pumpWidget(_host(_card()));
    final fade = t.widget<Opacity>(find.byKey(const ValueKey('up-next-entry')));
    expect(fade.opacity, lessThan(1.0));
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('at 360x640 and 200 percent text the card does not overflow',
      (t) async {
    t.view.physicalSize = const Size(360, 640);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    await t.pumpWidget(_host(_card(), textScale: 2));
    await t.pump(const Duration(milliseconds: 500));
    expect(t.takeException(), isNull);
    final r = t.getRect(find.byKey(const ValueKey('up-next-card')));
    expect(r.right, lessThanOrEqualTo(360));
    expect(r.bottom, lessThanOrEqualTo(640));
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets('in RTL the trace and buttons mirror', (t) async {
    await t.pumpWidget(_host(_card(), dir: TextDirection.rtl));
    await t.pump(const Duration(milliseconds: 300));
    expect(
      t.getCenter(find.text('Play now')).dx,
      greaterThan(t.getCenter(find.text('Cancel')).dx),
    );
    final painter = t.widget<CustomPaint>(find.byKey(_trace)).painter as dynamic;
    expect(painter.textDirection, TextDirection.rtl);
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets('OS remove-animations flag does not shrink the countdown', (t) async {
    t.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
    var plays = 0;
    await t.pumpWidget(
      _host(
        _card(onPlay: () => plays++, countdown: const Duration(seconds: 5)),
        reduce: true,
      ),
    );
    await t.pump(const Duration(seconds: 1));
    expect(plays, 0);
    await t.pump(const Duration(seconds: 3));
    expect(plays, 0);
    await t.pump(const Duration(milliseconds: 1100));
    expect(plays, 1);
  });
}
