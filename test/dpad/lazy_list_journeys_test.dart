/// A long lazily-built list: every Down press moves exactly one row, even when the next row has not
/// been built yet (it is built as the list scrolls).
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zplay/widgets/common/focusable_card.dart';

import 'support/focus_probe.dart';

void main() {
  Future<void> pumpList(WidgetTester t, {Axis axis = Axis.vertical}) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(960, 540);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(dpadHost(Scaffold(
      body: ListView.builder(
        scrollDirection: axis,
        cacheExtent: 0,
        itemCount: 40,
        itemBuilder: (context, i) => FocusableCard(
          autofocus: i == 0,
          onTap: () {},
          builder: (_, _) => SizedBox(
            width: axis == Axis.horizontal ? 200 : null,
            height: axis == Axis.vertical ? 120 : null,
            child: Center(child: Text('Row $i')),
          ),
        ),
      ),
    )));
    await enterRemoteMode(t);
    await t.pump(const Duration(milliseconds: 400));
  }

  int focusedRow() {
    int? row;
    void v(Element e) {
      if (row != null) return;
      final w = e.widget;
      if (w is Text && (w.data ?? '').startsWith('Row ')) row = int.parse(w.data!.substring(4));
      e.visitChildElements(v);
    }

    FocusManager.instance.primaryFocus!.context!.visitChildElements(v);
    return row!;
  }

  testWidgets('down walks a lazy list one row per press, never losing a press at the fold', (t) async {
    await pumpList(t);
    expect(focusedRow(), 0);
    final seen = <int>[];
    for (var i = 0; i < 20; i++) {
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await t.pump(const Duration(milliseconds: 300));
      seen.add(focusedRow());
    }
    expect(seen, [for (var i = 1; i <= 20; i++) i], reason: 'one row per press');
  });

  testWidgets('right walks a lazy horizontal list one card per press', (t) async {
    await pumpList(t, axis: Axis.horizontal);
    expect(focusedRow(), 0);
    final seen = <int>[];
    for (var i = 0; i < 15; i++) {
      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await t.pump(const Duration(milliseconds: 300));
      seen.add(focusedRow());
    }
    expect(seen, [for (var i = 1; i <= 15; i++) i], reason: 'one card per press');
  });

  testWidgets('up walks back the same way', (t) async {
    await pumpList(t);
    for (var i = 0; i < 12; i++) {
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await t.pump(const Duration(milliseconds: 300));
    }
    expect(focusedRow(), 12);
    final seen = <int>[];
    for (var i = 0; i < 12; i++) {
      await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await t.pump(const Duration(milliseconds: 300));
      seen.add(focusedRow());
    }
    expect(seen, [for (var i = 11; i >= 0; i--) i]);
  });

  testWidgets('a pinned carousel (PageView with no user scrolling) is never scrolled by a press with nowhere to go', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(960, 540);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final controller = PageController();
    addTearDown(controller.dispose);
    final last = FocusNode();
    addTearDown(last.dispose);
    await t.pumpWidget(dpadHost(Scaffold(
      body: PageView(
        controller: controller,
        physics: const NeverScrollableScrollPhysics(),
        children: [
          Center(child: FocusableCard(focusNode: last, onTap: () {}, builder: (_, _) => const SizedBox(width: 120, height: 60, child: Text('Row 0')))),
          Center(child: FocusableCard(onTap: () {}, builder: (_, _) => const SizedBox(width: 120, height: 60, child: Text('Row 1')))),
        ],
      ),
    )));
    await enterRemoteMode(t);
    last.requestFocus();
    await t.pump(const Duration(milliseconds: 300));

    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await t.pump(const Duration(milliseconds: 400));

    expect(controller.page, 0.0, reason: 'a carousel that is pinned is not ours to scroll');
  });

  testWidgets('a press never scrolls the focused control out of view', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(960, 540);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final top = FocusNode();
    addTearDown(top.dispose);
    await t.pumpWidget(dpadHost(Scaffold(
      body: ListView(
        children: [
          FocusableCard(focusNode: top, autofocus: true, onTap: () {}, builder: (_, _) => const SizedBox(height: 80, child: Text('Row 0'))),
          const SizedBox(height: 2000, child: Text('a long block of text that nothing can focus')),
        ],
      ),
    )));
    await enterRemoteMode(t);
    top.requestFocus();
    await t.pump(const Duration(milliseconds: 300));

    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.pump(const Duration(milliseconds: 400));

    expect(top.context, isNotNull, reason: 'the control is still on screen');
    final r = top.rect;
    expect(r.bottom, greaterThan(0), reason: 'the focused control is not scrolled off the top: $r');
    expect(r.top, lessThan(540));
  });
}
