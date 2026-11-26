/// The shell lays out the left rail: over a full-width page area on a pointer desktop, after it on
/// a television; expanding it never reflows a page, and a
/// phone keeps the bottom bar.
library;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zplay/dpad/dpad_host.dart';
import 'package:zplay/dpad/input_mode_tracker.dart';
import 'package:zplay/services/layout/device_profile.dart';
import 'package:zplay/shell/app_shell.dart';
import 'package:zplay/shell/shell_rail.dart';
import 'package:zplay/shell/side_rail.dart';

import '../dpad/support/tv_shell_harness.dart';

Future<void> _pump(WidgetTester t, {required Size logical, bool tv = false}) async {
  DeviceProfile.debugSetTelevision(value: tv);
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = logical;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  final key = GlobalKey<NavigatorState>();
  await t.pumpWidget(InputModeTracker(child: MaterialApp(navigatorKey: key, builder: dpadBuilder(key), home: const AppShell())));
  await t.pump(const Duration(seconds: 3));
  await t.pump(const Duration(seconds: 3));
}

Rect _stack(WidgetTester t) => t.getRect(find.byType(IndexedStack).first);

void main() {
  setUp(tvShellSetUp);
  tearDown(tvShellTearDown);

  // The page area is the whole window on a pointer desktop now and the rail is painted over it
  // (`rail_overlay_test.dart` covers which pages are padded clear of it); a television still
  // reserves the column.
  testWidgets('the rail is on the left over a full-width page area', (t) async {
    await _pump(t, logical: const Size(1440, 900));
    expect(find.byType(SideRail), findsOneWidget);
    expect(t.getRect(find.byType(SideRail)).left, 0);
    expect(t.getSize(find.byType(SideRail)).width, SideRail.collapsedWidth);
    expect(_stack(t).left, 0);
  });

  testWidgets('on a television pages start after the rail', (t) async {
    await _pump(t, logical: const Size(1920, 1080), tv: true);
    expect(_stack(t).left, greaterThanOrEqualTo(SideRail.collapsedWidth));
  });

  testWidgets('expanding the rail with the pointer does not move or resize the page', (t) async {
    await _pump(t, logical: const Size(1440, 900));
    final before = _stack(t);
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(900, 400));
    await t.pump();
    await mouse.moveTo(const Offset(30, 300));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    expect(t.getSize(find.byType(SideRail)).width, SideRail.expandedWidth);
    expect(_stack(t), before, reason: 'the expanded rail floats over the page');
    await mouse.moveTo(const Offset(900, 400));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    expect(t.getSize(find.byType(SideRail)).width, SideRail.collapsedWidth);
  });

  testWidgets('pages no longer reserve a top bar', (t) async {
    await _pump(t, logical: const Size(1440, 900));
    expect(MediaQuery.paddingOf(t.element(find.byType(IndexedStack).first)).top, 0);
  });

  testWidgets('a phone keeps the bottom bar and has no side rail', (t) async {
    await _pump(t, logical: const Size(360, 800));
    expect(find.byType(SideRail), findsNothing);
    expect(find.byType(ShellRail), findsOneWidget);
  });
}
