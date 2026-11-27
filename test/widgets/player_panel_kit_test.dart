/// The side panel's widget kit: rows, segments, stepper, toggle. Every
/// interactive piece is one focus stop at least 44 dp tall, driven here with
/// real key events through the focus tree.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zplay/widgets/player/player_panel_kit.dart';

import '../dpad/support/focus_probe.dart';

Future<void> _pump(WidgetTester tester, List<Widget> children,
    {Size size = const Size(960, 540)}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    dpadHost(
      Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 400,
            child: SingleChildScrollView(child: Column(children: children)),
          ),
        ),
      ),
    ),
  );
  await enterRemoteMode(tester);
}

Future<void> _key(WidgetTester tester, LogicalKeyboardKey k) async {
  await tester.sendKeyEvent(k);
  // the D-pad layer throttles key presses that arrive within a frame of each other
  await tester.pump(const Duration(milliseconds: 200));
}

/// Puts focus on [first]'s control; every move after it is a key press.
Future<void> _focusFirst(WidgetTester tester, Finder first) async {
  focusNodeOf(tester, first).requestFocus();
  await tester.pump();
}

void main() {
  testWidgets('PanelRow taps and shows a check when selected', (tester) async {
    var taps = 0;
    await _pump(tester, [
      PanelRow(label: 'Off', onTap: () => taps++),
      PanelRow(label: 'On', selected: true, value: '1x', onTap: () {}),
    ]);
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    expect(find.text('1x'), findsOneWidget);
    await tester.tap(find.text('Off'));
    expect(taps, 1);
    await enterRemoteMode(tester);
    await _focusFirst(tester, find.text('Off'));
    await _key(tester, LogicalKeyboardKey.enter);
    expect(taps, 2);
  });

  testWidgets('PanelSegments moves with Left and Right and commits on Enter',
      (tester) async {
    final changed = <int>[];
    await _pump(tester, [
      PanelSegments<int>(
        options: const [(1, 'One'), (2, 'Two'), (3, 'Three')],
        value: 1,
        onChanged: changed.add,
      ),
    ]);
    await _focusFirst(tester, find.text('One'));
    await _key(tester, LogicalKeyboardKey.arrowRight);
    await _key(tester, LogicalKeyboardKey.arrowRight);
    expect(changed, isEmpty, reason: 'moving the cursor commits nothing');
    await _key(tester, LogicalKeyboardKey.arrowLeft);
    await _key(tester, LogicalKeyboardKey.enter);
    expect(changed, [2]);
    await tester.tap(find.text('Three'));
    expect(changed, [2, 3]);
  });

  testWidgets('PanelStepper minus and plus call back and Up and Down leave it',
      (tester) async {
    var minus = 0, plus = 0, reset = 0;
    var above = 0, below = 0;
    await _pump(tester, [
      PanelRow(label: 'above', onTap: () => above++),
      PanelStepper(
        label: 'Delay',
        valueText: '0 ms',
        onMinus: () => minus++,
        onPlus: () => plus++,
        onReset: () => reset++,
      ),
      PanelRow(label: 'below', onTap: () => below++),
    ]);
    await _focusFirst(tester, find.text('above'));
    await _key(tester, LogicalKeyboardKey.arrowDown);
    await _key(tester, LogicalKeyboardKey.arrowLeft);
    await _key(tester, LogicalKeyboardKey.arrowRight);
    await _key(tester, LogicalKeyboardKey.arrowRight);
    expect((minus, plus), (1, 2));
    await _key(tester, LogicalKeyboardKey.enter);
    expect(reset, 1);
    await _key(tester, LogicalKeyboardKey.arrowDown);
    await _key(tester, LogicalKeyboardKey.enter);
    expect(below, 1);
    await _key(tester, LogicalKeyboardKey.arrowUp);
    await _key(tester, LogicalKeyboardKey.arrowUp);
    await _key(tester, LogicalKeyboardKey.enter);
    expect(above, 1);
    expect((minus, plus), (1, 2), reason: 'Up and Down never moved the value');
  });

  testWidgets('PanelStepper shows a tappable reset only when it can reset', (
    tester,
  ) async {
    var reset = 0;
    await _pump(tester, [
      PanelStepper(
        label: 'A',
        valueText: '1',
        onMinus: () {},
        onPlus: () {},
        onReset: () => reset++,
      ),
      PanelStepper(label: 'B', valueText: '0', onMinus: () {}, onPlus: () {}),
    ]);
    expect(find.byIcon(Icons.restart_alt_rounded), findsOneWidget);
    await tester.tap(find.byIcon(Icons.restart_alt_rounded));
    expect(reset, 1);
    await enterRemoteMode(tester);
    await _focusFirst(tester, find.text('A'));
    await _key(tester, LogicalKeyboardKey.arrowDown);
    await _key(tester, LogicalKeyboardKey.arrowUp);
    await _key(tester, LogicalKeyboardKey.enter);
    expect(reset, 2, reason: 'the reset button adds no focus stop');
  });

  testWidgets('PanelToggle flips on Enter', (tester) async {
    final seen = <bool>[];
    await _pump(tester, [
      PanelToggle(label: 'Forced', value: false, onChanged: seen.add),
    ]);
    await _focusFirst(tester, find.text('Forced'));
    await _key(tester, LogicalKeyboardKey.enter);
    expect(seen, [true]);
  });

  testWidgets('kit controls are at least 44 dp tall', (tester) async {
    await _pump(tester, [
      PanelRow(label: 'Row', onTap: () {}),
      PanelSegments<int>(
        options: const [(1, 'A'), (2, 'B')],
        value: 1,
        onChanged: (_) {},
      ),
      PanelStepper(
        label: 'Step',
        valueText: '1',
        onMinus: () {},
        onPlus: () {},
      ),
      PanelToggle(label: 'Toggle', value: true, onChanged: (_) {}),
    ]);
    for (final type in [PanelRow, PanelSegments<int>, PanelStepper, PanelToggle]) {
      final h = tester.getSize(find.byType(type)).height;
      expect(h, greaterThanOrEqualTo(44), reason: '$type is $h tall');
    }
  });

  testWidgets('kit controls are reachable by arrow keys in a column',
      (tester) async {
    final hits = <String>[];
    await _pump(tester, [
      const PanelCaption('CAPTION'),
      PanelRow(label: 'r', onTap: () => hits.add('row')),
      PanelSegments<int>(
        options: const [(1, 'A'), (2, 'B')],
        value: 1,
        onChanged: (v) => hits.add('seg$v'),
      ),
      PanelStepper(
        label: 's',
        valueText: '1',
        onMinus: () {},
        onPlus: () {},
        onReset: () => hits.add('step'),
      ),
      PanelToggle(label: 't', value: false, onChanged: (_) => hits.add('tog')),
    ]);
    await _focusFirst(tester, find.text('r'));
    for (var i = 0; i < 4; i++) {
      await _key(tester, LogicalKeyboardKey.enter);
      if (i < 3) await _key(tester, LogicalKeyboardKey.arrowDown);
    }
    expect(hits, ['row', 'seg1', 'step', 'tog']);
  });
}
