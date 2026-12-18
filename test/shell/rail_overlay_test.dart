/// On a pointer desktop the rail is an overlay: the page area is full width from x = 0, Home's hero
/// runs underneath the rail edge to edge, every other page keeps its content clear of the rail, and
/// the rail itself paints no panel.
library;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zplay/dpad/dpad_host.dart';
import 'package:zplay/dpad/input_mode_tracker.dart';
import 'package:zplay/pages/home/home_page.dart';
import 'package:zplay/pages/library/library_page.dart';
import 'package:zplay/services/layout/device_profile.dart';
import 'package:zplay/shell/app_shell.dart';
import 'package:zplay/shell/side_rail.dart';
import 'package:zplay/widgets/common/zplay_logo.dart';
import 'package:zplay/widgets/home/hero_stage.dart';

import '../dpad/support/tv_shell_harness.dart';

Future<void> _pump(WidgetTester t, {Size logical = const Size(1280, 720), bool tv = false}) async {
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

Finder _railIcon(IconData icon) => find.descendant(of: find.byType(SideRail), matching: find.byIcon(icon));

void main() {
  setUp(tvShellSetUp);
  tearDown(tvShellTearDown);

  testWidgets('Home starts at x = 0 under the rail and the framed hero clears it', (t) async {
    await _pump(t);
    expect(t.getRect(find.byType(HomePage)).left, 0);
    final stage = find.byType(HeroSlideStage);
    expect(stage, findsWidgets, reason: 'precondition: the hero is built');
    // The 2.0 hero is a framed picture (VyseTV's new look): it starts 10 dp past the rail.
    expect(
      t.getRect(stage.first).left,
      SideRail.collapsedWidth + 10,
      reason: 'the framed hero sits just right of the collapsed rail',
    );
  });

  testWidgets("Home's hero text and rows still clear the rail", (t) async {
    await _pump(t);
    final play = find.descendant(of: find.byType(HeroSlideStage).first, matching: find.text('Play'));
    expect(play, findsOneWidget);
    expect(t.getRect(play).left, greaterThanOrEqualTo(SideRail.collapsedWidth));
    final rows = find.descendant(of: find.byType(HomePage), matching: find.byType(ListView));
    // Every horizontal row list (the vertical page list is the one at x = 0).
    for (final e in rows.evaluate()) {
      final list = e.widget as ListView;
      if (list.scrollDirection != Axis.horizontal) continue;
      final box = e.renderObject! as RenderBox;
      expect(box.localToGlobal(Offset.zero).dx, greaterThanOrEqualTo(SideRail.collapsedWidth));
    }
  });

  testWidgets('rail icons sit in the collapsed width and win the hit test over the hero', (t) async {
    await _pump(t);
    final home = _railIcon(Icons.home_rounded);
    final rect = t.getRect(home);
    expect(rect.right, lessThanOrEqualTo(SideRail.collapsedWidth));
    final railObjects = find
        .descendant(of: find.byType(SideRail), matching: find.byWidgetPredicate((_) => true))
        .evaluate()
        .map((e) => e.renderObject)
        .toSet();
    final result = HitTestResult();
    t.binding.hitTestInView(result, rect.center, t.view.viewId);
    final first = result.path.map((e) => e.target).whereType<RenderObject>().first;
    expect(railObjects.contains(first), isTrue, reason: 'the rail is above the page, so it is hit first');

    await t.tap(_railIcon(Icons.bookmark_rounded));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    expect(t.widget<IndexedStack>(find.byType(IndexedStack).first).index, ShellSlot.library.index);
  });

  testWidgets('a non-Home page keeps its content after the rail', (t) async {
    await _pump(t);
    await t.tap(_railIcon(Icons.bookmark_rounded));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    expect(t.getRect(find.byType(LibraryPage)).left, greaterThanOrEqualTo(SideRail.collapsedWidth));
  });

  testWidgets('the collapsed rail paints no opaque colour', (t) async {
    await _pump(t);
    final rail = find.byType(SideRail);
    expect(find.descendant(of: rail, matching: find.byType(ColoredBox)), findsNothing);

    // The selected row's mark is the one solid paint: a 4x24 accent slit at the leading edge,
    // vertically centred on the selected row's box.
    final slitPosition = find.descendant(of: rail, matching: find.byType(AnimatedPositionedDirectional));
    expect(slitPosition, findsOneWidget);
    final slitFinder = find.descendant(of: slitPosition, matching: find.byType(DecoratedBox));
    expect(slitFinder, findsOneWidget);
    final slitElement = slitFinder.evaluate().single;
    final slitDecoration = (slitElement.widget as DecoratedBox).decoration as BoxDecoration;
    expect(slitDecoration.color, isNotNull);
    expect(slitDecoration.color!.a, 1);
    expect(slitDecoration.borderRadius, const BorderRadiusDirectional.horizontal(end: Radius.circular(4)));
    final slitRect = t.getRect(slitFinder);
    expect(slitRect.width, 4);
    expect(slitRect.height, 24);
    expect(slitRect.left, t.getRect(rail).left);
    expect(slitRect.center.dy, closeTo(t.getRect(_railIcon(Icons.home_rounded)).center.dy, 0.5));

    for (final e in find.descendant(of: rail, matching: find.byType(Material)).evaluate()) {
      final c = (e.widget as Material).color;
      expect(c == null || c.a < 0.5, isTrue);
    }
    // The brand mark is a filled tile by design and the slit is the mark above; everything else
    // must be see-through.
    final logo = find.descendant(of: rail, matching: find.byType(ZplayLogo)).evaluate().single;
    for (final e in find.descendant(of: rail, matching: find.byType(DecoratedBox)).evaluate()) {
      var inLogo = false;
      e.visitAncestorElements((a) => !(inLogo = identical(a, logo)));
      if (inLogo) continue;
      if (identical(e, slitElement)) continue;
      final d = (e.widget as DecoratedBox).decoration;
      if (d is BoxDecoration && d.color != null) expect(d.color!.a, lessThan(0.5));
    }
    // The only panel-like paint, the expanded scrim, is invisible while collapsed.
    for (final e in find.descendant(of: rail, matching: find.byType(AnimatedOpacity)).evaluate()) {
      expect((e.widget as AnimatedOpacity).opacity, 0);
    }
  });

  testWidgets('rail glyphs carry a soft shadow for legibility over art', (t) async {
    await _pump(t);
    final icon = t.widget<Icon>(_railIcon(Icons.home_rounded));
    expect(icon.shadows, isNotEmpty);
  });

  testWidgets('the brand mark shares its centre with the rail icons', (t) async {
    await _pump(t);
    final logo = t.getCenter(find.descendant(of: find.byType(SideRail), matching: find.byType(ZplayLogo)));
    final home = t.getCenter(_railIcon(Icons.home_rounded));
    expect(logo.dx, closeTo(home.dx, 0.5));
  });

  testWidgets('a television keeps the reserved rail column', (t) async {
    await _pump(t, logical: const Size(1920, 1080), tv: true);
    expect(t.getRect(find.byType(HomePage)).left, greaterThanOrEqualTo(SideRail.collapsedWidth));
  });
}
