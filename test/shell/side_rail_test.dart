/// The left icon rail: collapsed icons or expanded labels, selection, taps, page actions, RTL.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zplay/shell/app_shell.dart';
import 'package:zplay/shell/app_shell_scope.dart';
import 'package:zplay/shell/side_rail.dart';

import '../dpad/support/focus_probe.dart';

Widget _rail({
  ShellSlot current = ShellSlot.home,
  bool liveTv = false,
  bool expanded = false,
  ValueNotifier<bool>? expandedListenable,
  List<ShellSlot>? taps,
  VoidCallback? onLiveTv,
  ValueNotifier<List<ShellPageAction>>? actions,
  TextDirection direction = TextDirection.ltr,
}) {
  return dpadHost(
    Directionality(
      textDirection: direction,
      child: Scaffold(
        body: SizedBox.expand(
          child: Align(
            alignment: AlignmentDirectional.topStart,
            child: ValueListenableBuilder<bool>(
              valueListenable: expandedListenable ?? ValueNotifier(expanded),
              builder: (_, open, _) => SideRail(
                current: current,
                liveTvSelected: liveTv,
                onSelect: (s) => taps?.add(s),
                onLiveTv: onLiveTv ?? () {},
                pageActions: actions ?? ValueNotifier(const <ShellPageAction>[]),
                expanded: open,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  void size(WidgetTester t) {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1280, 720);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
  }

  testWidgets('collapsed rail is 72 wide and shows icons only', (t) async {
    size(t);
    await t.pumpWidget(_rail());
    await t.pumpAndSettle();
    expect(t.getSize(find.byType(SideRail)).width, SideRail.collapsedWidth);
    expect(find.text('Home'), findsNothing);
    expect(find.byIcon(Icons.home_rounded), findsOneWidget);
  });

  testWidgets('expanded rail is 280 wide and shows labels', (t) async {
    size(t);
    await t.pumpWidget(_rail(expanded: true));
    await t.pumpAndSettle();
    expect(t.getSize(find.byType(SideRail)).width, SideRail.expandedWidth);
    expect(find.text('Home'), findsOneWidget);
    expect(find.text('Browse'), findsOneWidget);
  });

  testWidgets('the selected slot is marked, and Live TV takes the mark from Browse', (t) async {
    size(t);
    await t.pumpWidget(_rail(current: ShellSlot.browse));
    await t.pumpAndSettle();
    expect(t.getSemantics(find.bySemanticsLabel('Browse')).flagsCollection.isSelected.toBoolOrNull(), isTrue);
    await t.pumpWidget(_rail(current: ShellSlot.browse, liveTv: true));
    await t.pumpAndSettle();
    expect(t.getSemantics(find.bySemanticsLabel('Browse')).flagsCollection.isSelected.toBoolOrNull(), isFalse);
    expect(t.getSemantics(find.bySemanticsLabel('Live TV')).flagsCollection.isSelected.toBoolOrNull(), isTrue);
  });

  testWidgets('tapping an item reports its slot; Live TV reports onLiveTv', (t) async {
    size(t);
    final taps = <ShellSlot>[];
    var live = 0;
    await t.pumpWidget(_rail(taps: taps, onLiveTv: () => live++));
    await t.pumpAndSettle();
    await t.tap(find.byIcon(Icons.grid_view_rounded));
    await t.tap(find.byIcon(Icons.settings_rounded));
    await t.tap(find.bySemanticsLabel('Live TV'));
    expect(taps, [ShellSlot.browse, ShellSlot.settings]);
    expect(live, 1);
  });

  testWidgets('page actions render and fire', (t) async {
    size(t);
    var fired = 0;
    final actions = ValueNotifier<List<ShellPageAction>>([
      ShellPageAction(icon: Icons.auto_awesome_rounded, tooltip: 'AI Taste Quiz', onTap: () => fired++, accent: true),
      ShellPageAction(icon: Icons.calendar_month_rounded, tooltip: 'TV Airing Calendar', onTap: () {}),
    ]);
    addTearDown(actions.dispose);
    await t.pumpWidget(_rail(actions: actions));
    await t.pumpAndSettle();
    expect(find.byIcon(Icons.calendar_month_rounded), findsOneWidget);
    await t.tap(find.byIcon(Icons.auto_awesome_rounded));
    expect(fired, 1);
  });

  testWidgets('RTL puts the rail on the right', (t) async {
    size(t);
    await t.pumpWidget(_rail(direction: TextDirection.rtl));
    await t.pumpAndSettle();
    expect(t.getRect(find.byType(SideRail)).right, 1280);
  });

  group('motion', () {
    Future<double> widthAfterExpand(WidgetTester t, {required bool reduced, Duration after = Duration.zero}) async {
      size(t);
      t.platformDispatcher.accessibilityFeaturesTestValue = FakeAccessibilityFeatures(disableAnimations: reduced);
      addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
      final open = ValueNotifier(false);
      addTearDown(open.dispose);
      await t.pumpWidget(_rail(expandedListenable: open));
      await t.pumpAndSettle();
      open.value = true;
      await t.pump();
      if (after > Duration.zero) await t.pump(after);
      return t.getSize(find.byType(SideRail)).width;
    }

    testWidgets('rail expands to its full width in one frame under disableAnimations', (t) async {
      expect(await widthAfterExpand(t, reduced: true), SideRail.expandedWidth);
    });

    testWidgets('rail animates over ~200 ms normally', (t) async {
      final mid = await widthAfterExpand(t, reduced: false, after: const Duration(milliseconds: 60));
      expect(mid, greaterThan(SideRail.collapsedWidth));
      expect(mid, lessThan(SideRail.expandedWidth));
      await t.pump(const Duration(milliseconds: 300));
      expect(t.getSize(find.byType(SideRail)).width, SideRail.expandedWidth);
    });
  });
}
