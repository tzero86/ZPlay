/// FocusableCard is ZPlay's one control primitive: pointer + D-pad, on the root layer.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zplay/dpad/input_mode_tracker.dart';
import 'package:zplay/widgets/common/focusable_card.dart';


Widget _host(Widget child) => InputModeTracker(
  child: MaterialApp(
    home: Scaffold(body: Center(child: child)),
  ),
);

Future<void> _dpadMode(WidgetTester t) async {
  InputModeTracker.reportNonPointerInput();
  await t.pump();
}

void main() {
  testWidgets('select on a focused card activates it once', (t) async {
    final node = FocusNode();
    addTearDown(node.dispose);
    var taps = 0;
    await t.pumpWidget(
      _host(
        FocusableCard(
          focusNode: node,
          onTap: () => taps++,
          builder: (_, _) => const SizedBox(width: 120, height: 80),
        ),
      ),
    );
    await _dpadMode(t);
    node.requestFocus();
    await t.pump();

    await t.sendKeyEvent(LogicalKeyboardKey.select);
    await t.pump();

    expect(taps, 1);
  });

  testWidgets('a tap activates it', (t) async {
    var taps = 0;
    await t.pumpWidget(
      _host(
        FocusableCard(
          onTap: () => taps++,
          builder: (_, _) => const SizedBox(width: 120, height: 80),
        ),
      ),
    );
    await t.tap(find.byType(SizedBox).first);
    expect(taps, 1);
  });

  testWidgets('holding select runs onLongPress and not onTap', (t) async {
    final node = FocusNode();
    addTearDown(node.dispose);
    var taps = 0, longs = 0;
    await t.pumpWidget(
      _host(
        FocusableCard(
          focusNode: node,
          onTap: () => taps++,
          onLongPress: () => longs++,
          builder: (_, _) => const SizedBox(width: 120, height: 80),
        ),
      ),
    );
    await _dpadMode(t);
    node.requestFocus();
    await t.pump();

    await t.sendKeyDownEvent(LogicalKeyboardKey.select);
    await t.sendKeyRepeatEvent(LogicalKeyboardKey.select);
    await t.pump(const Duration(milliseconds: 600));
    await t.sendKeyUpEvent(LogicalKeyboardKey.select);
    await t.pump();

    expect((taps, longs), (0, 1));
  });

  testWidgets('the card reports focused only while a D-pad is in charge', (
    t,
  ) async {
    final node = FocusNode();
    addTearDown(node.dispose);
    var focused = false;
    await t.pumpWidget(
      _host(
        FocusableCard(
          focusNode: node,
          onTap: () {},
          builder: (_, s) {
            focused = s.focused;
            return const SizedBox(width: 120, height: 80);
          },
        ),
      ),
    );
    node.requestFocus();
    await t.pump();
    expect(focused, isFalse, reason: 'mouse or touch in charge');

    await _dpadMode(t);
    await t.pump();
    expect(focused, isTrue);
  });

  testWidgets('a disabled card cannot take focus', (t) async {
    final node = FocusNode();
    addTearDown(node.dispose);
    await t.pumpWidget(
      _host(
        FocusableCard(
          focusNode: node,
          enabled: false,
          onTap: () {},
          builder: (_, _) => const SizedBox(width: 120, height: 80),
        ),
      ),
    );
    node.requestFocus();
    await t.pump();
    expect(node.hasFocus, isFalse);
  });
}
