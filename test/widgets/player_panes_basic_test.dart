/// Speed, Audio and Picture panes hosted in the side panel: same rates, steps
/// and callbacks as the floating menus, no chrome of their own.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zplay/widgets/player/player_aspect_menu.dart';
import 'package:zplay/widgets/player/player_audio_menu.dart';
import 'package:zplay/widgets/player/player_glass.dart';
import 'package:zplay/widgets/player/player_speed_menu.dart';

import '../dpad/support/focus_probe.dart';


const _tracks = [
  PlayerAudioTrack(index: 0, title: 'English', language: 'en'),
  PlayerAudioTrack(index: 1, title: 'Arabic', language: 'ar'),
  PlayerAudioTrack(index: 2, title: 'French', language: 'fr'),
];

Future<void> _mount(
  WidgetTester tester,
  Widget pane, {
  Size size = const Size(960, 540),
  double width = 400,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    dpadHost(
      Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(width: width, height: size.height, child: pane),
        ),
      ),
    ),
  );
  await enterRemoteMode(tester);
}

Future<void> _key(WidgetTester tester, LogicalKeyboardKey k) async {
  await tester.sendKeyEvent(k);
  await tester.pump(const Duration(milliseconds: 200));
}

PlayerSpeedMenu _speed({
  double rate = 1.0,
  ValueChanged<double>? onRate,
  bool hosted = true,
}) => PlayerSpeedMenu(
  currentRate: rate,
  onRateSelected: onRate ?? (_) {},
  onClose: () {},
  hosted: hosted,
);

PlayerAudioMenu _audio({
  List<PlayerAudioTrack> tracks = _tracks,
  double delay = 0,
  ValueChanged<int>? onTrack,
  ValueChanged<double>? onDelay,
  bool hosted = true,
}) => PlayerAudioMenu(
  audioTracks: tracks,
  selectedIndex: 1,
  delaySec: delay,
  onTrackSelected: onTrack ?? (_) {},
  onDelayChanged: onDelay ?? (_) {},
  onClose: () {},
  hosted: hosted,
);

PlayerAspectMenu _aspect({
  BoxFit fit = BoxFit.contain,
  double scale = 1.0,
  ValueChanged<BoxFit>? onFit,
  ValueChanged<double>? onScale,
  bool hosted = true,
}) => PlayerAspectMenu(
  currentFit: fit,
  subtitleScale: scale,
  onFitSelected: onFit ?? (_) {},
  onSubtitleScaleChanged: onScale ?? (_) {},
  onClose: () {},
  hosted: hosted,
);

void main() {
  testWidgets('speed pane lists every rate the old menu did and selecting '
      'one calls onRateSelected', (tester) async {
    final picked = <double>[];
    await _mount(tester, _speed(onRate: picked.add));
    for (final l in [
      '0.50×',
      '0.75×',
      'Normal (1.0×)',
      '1.25×',
      '1.50×',
      '1.75×',
      '2×',
    ]) {
      expect(find.text(l), findsOneWidget, reason: l);
    }
    await tester.tap(find.text('1.50×'));
    expect(picked, [1.5]);
  });

  testWidgets('speed pane marks the current rate', (tester) async {
    await _mount(tester, _speed(rate: 1.25));
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    final row = find.ancestor(
      of: find.text('1.25×'),
      matching: find.byType(Row),
    );
    expect(
      find.descendant(
        of: row.first,
        matching: find.byIcon(Icons.check_rounded),
      ),
      findsOneWidget,
    );
  });

  testWidgets('audio pane lists tracks and selecting calls onTrackSelected '
      'with the track index', (tester) async {
    final picked = <int>[];
    await _mount(tester, _audio(onTrack: picked.add));
    expect(find.text('English'), findsOneWidget);
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    await tester.tap(find.text('French'));
    expect(picked, [2]);
  });

  testWidgets('audio pane delay stepper calls onDelayChanged with the same '
      'step the old menu used', (tester) async {
    final got = <double>[];
    await _mount(tester, _audio(delay: 0.3, onDelay: got.add));
    // three track rows, then the fine stepper
    for (var i = 0; i < 3; i++) {
      await _key(tester, LogicalKeyboardKey.arrowDown);
    }
    await _key(tester, LogicalKeyboardKey.arrowRight);
    await _key(tester, LogicalKeyboardKey.arrowLeft);
    await _key(tester, LogicalKeyboardKey.enter);
    expect(got, [0.4, 0.2, 0.0]);
    // the coarse stepper steps 0.5
    await _key(tester, LogicalKeyboardKey.arrowDown);
    await _key(tester, LogicalKeyboardKey.arrowRight);
    await _key(tester, LogicalKeyboardKey.arrowLeft);
    expect(got.sublist(3), [0.8, -0.2]);
  });

  testWidgets('audio pane with no tracks shows the existing empty state', (
    tester,
  ) async {
    await _mount(tester, _audio(tracks: const []));
    expect(find.text('Default audio stream playing.'), findsOneWidget);
  });

  testWidgets('picture pane fit options call onFitSelected for each fit the '
      'old menu had', (tester) async {
    final got = <BoxFit>[];
    await _mount(tester, _aspect(onFit: got.add));
    for (final o in aspectOptions) {
      await tester.tap(find.text(o.label));
    }
    expect(got, aspectOptions.map((o) => o.fit).toList());
  });

  testWidgets('picture pane subtitle size steps call onSubtitleScaleChanged', (
    tester,
  ) async {
    final got = <double>[];
    await _mount(tester, _aspect(scale: 1.0, onScale: got.add));
    for (var i = 0; i < 3; i++) {
      await _key(tester, LogicalKeyboardKey.arrowDown);
    }
    await _key(tester, LogicalKeyboardKey.arrowRight);
    await _key(tester, LogicalKeyboardKey.arrowLeft);
    expect(got, [1.1, 0.9]);
  });

  testWidgets('hosted panes have no Close button and no fixed width', (
    tester,
  ) async {
    for (final pane in [_speed(), _audio(), _aspect()]) {
      await _mount(tester, pane, width: 500);
      expect(find.byType(PlayerGlassCard), findsNothing);
      expect(find.byIcon(Icons.close_rounded), findsNothing);
      expect(tester.getSize(find.byType(ListView)).width, 500);
    }
  });

  testWidgets('unhosted panes still render as before', (tester) async {
    for (final pane in [
      _speed(hosted: false),
      _audio(hosted: false),
      _aspect(hosted: false),
    ]) {
      await _mount(tester, Center(child: pane), width: 960);
      tester.takeException();
      expect(find.byType(PlayerGlassCard), findsOneWidget);
      expect(find.byIcon(Icons.close_rounded), findsOneWidget);
    }
  });

  for (final size in [const Size(960, 540), const Size(360, 640)]) {
    testWidgets('each pane is walkable top to bottom by Down at '
        '${size.width.toInt()}x${size.height.toInt()}', (tester) async {
      final cases = <(Widget, int)>[
        (_speed(), 7),
        (_audio(delay: 0.3), 5),
        (_aspect(scale: 1.4), 4),
      ];
      for (final (pane, stops) in cases) {
        await _mount(tester, pane, size: size, width: size.width);
        final seen = <FocusNode>{?FocusManager.instance.primaryFocus};
        for (var i = 0; i < stops + 2; i++) {
          await _key(tester, LogicalKeyboardKey.arrowDown);
          final n = FocusManager.instance.primaryFocus;
          if (n != null) seen.add(n);
        }
        expect(seen.length, stops);
        final r = FocusManager.instance.primaryFocus!.rect;
        expect(r.bottom, lessThanOrEqualTo(size.height + 0.5));
        expect(r.top, greaterThanOrEqualTo(-0.5));
      }
    });
  }
}
