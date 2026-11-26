/// The left rail and the page are two regions of the root D-pad layer; Left/Right cross between them
/// (the other way round in a right-to-left language), and the rail is expanded only while focus is in it.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zplay/dpad/dpad_host.dart';
import 'package:zplay/dpad/input_mode_tracker.dart';
import 'package:zplay/services/layout/device_profile.dart';
import 'package:zplay/shell/app_shell.dart';
import 'package:zplay/shell/app_shell_scope.dart';
import 'package:zplay/shell/side_rail.dart';

import 'support/tv_shell_harness.dart';

bool _inRail(FocusNode? n) => n?.context?.findAncestorWidgetOfExactType<SideRail>() != null;

AppShellController _shell(WidgetTester t) => t.widget<AppShellScope>(find.byType(AppShellScope)).controller;

Future<void> _pumpRtl(WidgetTester t) async {
  DeviceProfile.debugSetTelevision(value: true);
  t.view.devicePixelRatio = 2;
  t.view.physicalSize = const Size(960, 540) * 2;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  final key = GlobalKey<NavigatorState>();
  await t.pumpWidget(InputModeTracker(
    child: MaterialApp(
      navigatorKey: key,
      builder: (c, child) => Directionality(textDirection: TextDirection.rtl, child: dpadBuilder(key)(c, child)),
      home: const AppShell(),
    ),
  ));
  await t.pump(const Duration(seconds: 3));
  await t.pump(const Duration(seconds: 3));
  InputModeTracker.reportNonPointerInput();
  await t.pump();
}

/// The left-most control that is on the page (not in the rail).
FocusNode _leftmostOnPage() {
  final stops = FocusManager.instance.rootScope.descendants.where((n) => n.canRequestFocus && !n.skipTraversal && n.context != null && !_inRail(n) && !n.rect.isEmpty && n is! FocusScopeNode).toList()
    ..sort((a, b) => a.rect.left.compareTo(b.rect.left));
  return stops.first;
}

double _railWidth(WidgetTester t) => t.getSize(find.byType(SideRail)).width;

void main() {
  setUp(tvShellSetUp);
  tearDown(tvShellTearDown);

  testWidgets('a television starts in the page, not in the rail, and the rail is collapsed', (t) async {
    await pumpTvShell(t);
    await t.pump(const Duration(seconds: 1));
    expect(_inRail(FocusManager.instance.primaryFocus), isFalse, reason: describeFocus());
    expect(_railWidth(t), SideRail.collapsedWidth);
  });

  testWidgets('left from the page enters the rail on the current section, and the rail expands', (t) async {
    await pumpTvShell(t);
    _leftmostOnPage().requestFocus();
    await t.pump(const Duration(milliseconds: 300));
    await press(t, LogicalKeyboardKey.arrowLeft);
    final f = FocusManager.instance.primaryFocus;
    expect(_inRail(f), isTrue, reason: 'in the rail: ${describeFocus()}');
    expect(find.descendant(of: find.byType(SideRail), matching: find.text('Home')), findsOneWidget, reason: 'expanded: labels show');
    expect(_railWidth(t), SideRail.expandedWidth);
    // on Home's item
    final label = find.descendant(of: find.byType(SideRail), matching: find.text('Home'));
    expect(f!.rect.overlaps(t.getRect(label)) || f.rect.contains(t.getRect(label).center), isTrue, reason: 'on the Home item: ${describeFocus()}');
  });

  testWidgets('left from Browse enters the rail on Browse', (t) async {
    await pumpTvShell(t);
    _shell(t).go(ShellSlot.browse);
    await t.pump(const Duration(seconds: 2));
    _leftmostOnPage().requestFocus();
    await t.pump(const Duration(milliseconds: 300));
    await press(t, LogicalKeyboardKey.arrowLeft);
    final label = find.descendant(of: find.byType(SideRail), matching: find.text('Browse'));
    expect(_inRail(FocusManager.instance.primaryFocus), isTrue);
    expect(FocusManager.instance.primaryFocus!.rect.contains(t.getRect(label).center), isTrue, reason: describeFocus());
  });

  testWidgets('right from the rail returns to the page and the rail collapses', (t) async {
    await pumpTvShell(t);
    _leftmostOnPage().requestFocus();
    await t.pump(const Duration(milliseconds: 300));
    await press(t, LogicalKeyboardKey.arrowLeft);
    expect(_inRail(FocusManager.instance.primaryFocus), isTrue);
    await press(t, LogicalKeyboardKey.arrowRight);
    expect(_inRail(FocusManager.instance.primaryFocus), isFalse, reason: describeFocus());
    expect(_railWidth(t), SideRail.collapsedWidth);
  });

  testWidgets('moving over rail items does not switch the page; select does, and focus stays in the rail', (t) async {
    await pumpTvShell(t);
    final shell = _shell(t);
    _leftmostOnPage().requestFocus();
    await t.pump(const Duration(milliseconds: 300));
    await press(t, LogicalKeyboardKey.arrowLeft);
    await press(t, LogicalKeyboardKey.arrowDown);
    await press(t, LogicalKeyboardKey.arrowDown);
    expect(shell.current.value, ShellSlot.home, reason: 'passing over items must not switch');
    await press(t, LogicalKeyboardKey.select);
    expect(shell.current.value, isNot(ShellSlot.home));
    expect(_inRail(FocusManager.instance.primaryFocus), isTrue, reason: describeFocus());
  });

  testWidgets('in a right-to-left language the rail is on the right and Right enters it', (t) async {
    await _pumpRtl(t);
    expect(t.getRect(find.byType(SideRail)).right, 960);
    // in RTL the page's "first column" is its right-most control
    final stops = FocusManager.instance.rootScope.descendants.where((n) => n.canRequestFocus && !n.skipTraversal && n.context != null && !_inRail(n) && !n.rect.isEmpty && n is! FocusScopeNode).toList()
      ..sort((a, b) => b.rect.right.compareTo(a.rect.right));
    stops.first.requestFocus();
    await t.pump(const Duration(milliseconds: 300));
    await press(t, LogicalKeyboardKey.arrowRight);
    expect(_inRail(FocusManager.instance.primaryFocus), isTrue, reason: describeFocus());
  });
}
