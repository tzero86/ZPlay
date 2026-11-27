/// The tabbed side panel shell: right-edge box, tab strip, slide between panes,
/// and the focus rules around it, all driven with real key events.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zplay/dpad/dpad_host.dart';
import 'package:zplay/dpad/input_mode_tracker.dart';
import 'package:zplay/l10n/generated/app_localizations.dart';
import 'package:zplay/widgets/common/focusable_card.dart';
import 'package:zplay/widgets/player/player_panel.dart';
import 'package:zplay/widgets/player/player_panel_controller.dart';
import 'package:zplay/widgets/player/player_panel_kit.dart';

import '../dpad/support/focus_probe.dart';

const _all = {
  PlayerPanelTab.speed,
  PlayerPanelTab.audio,
  PlayerPanelTab.subtitles,
  PlayerPanelTab.sources,
  PlayerPanelTab.episodes,
  PlayerPanelTab.picture,
};

class _Rig {
  _Rig({Set<PlayerPanelTab> tabs = _all, this.rows = 3, this.listPane = false})
    : tabsNotifier = ValueNotifier(tabs);

  final ValueNotifier<Set<PlayerPanelTab>> tabsNotifier;

  final bool listPane;
  Set<PlayerPanelTab> get tabs => tabsNotifier.value;
  final int rows;
  final controller = PlayerPanelController();
  final opener = FocusNode(debugLabel: 'opener');
  final pageKey = GlobalKey();
  int closes = 0;

  void dispose() {
    controller.dispose();
    opener.dispose();
  }

  Widget pane(BuildContext context, PlayerPanelTab tab) => listPane
      ? ListView(
          children: [
            for (var i = 0; i < rows; i++)
              PanelRow(label: '${tab.name}-row-$i', onTap: () {}),
          ],
        )
      : SingleChildScrollView(
        child: Column(
          children: [
            for (var i = 0; i < rows; i++)
              PanelRow(label: '${tab.name}-row-$i', onTap: () {}),
          ],
        ),
      );

  Widget get home => Scaffold(
    body: Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(
          child: SizedBox.expand(
            key: pageKey,
            child: Align(
              alignment: Alignment.topLeft,
              child: FocusableOpener(node: opener),
            ),
          ),
        ),
        ValueListenableBuilder<Set<PlayerPanelTab>>(
          valueListenable: tabsNotifier,
          builder: (_, tabs, __) => PlayerPanel(
          controller: controller,
          tabs: tabs,
          heading: 'A heading',
          subheading: 'A subheading',
          paneBuilder: pane,
          onClose: () {
            closes++;
            controller.close();
          },
        ),
        ),
      ],
    ),
  );
}

/// A dock tool: a real D-pad control the panel opens from.
class FocusableOpener extends StatelessWidget {
  const FocusableOpener({super.key, required this.node});
  final FocusNode node;

  @override
  Widget build(BuildContext context) => FocusableCard(
    focusNode: node,
    onTap: () {},
    builder: (_, __) => const SizedBox(width: 40, height: 40),
  );
}

Future<void> _pump(
  WidgetTester tester,
  _Rig rig, {
  Size size = const Size(960, 540),
  TextDirection? direction,
  double textScale = 1,
  bool reduceMotion = false,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final key = GlobalKey<NavigatorState>();
  await tester.pumpWidget(
    InputModeTracker(
      child: MaterialApp(
        navigatorKey: key,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(textScale),
            disableAnimations: reduceMotion,
          ),
          child: dpadBuilder(key)(context, child),
        ),
        locale: direction == TextDirection.rtl ? const Locale('ar') : null,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: rig.home,
      ),
    ),
  );
  await enterRemoteMode(tester);
  // The D-pad layer treats the first focus nobody chose as provisional and
  // re-places it as controls arrive; a person opening a panel has pressed keys.
  await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
  await tester.pump(const Duration(milliseconds: 400));
}

Future<void> _open(WidgetTester tester, _Rig rig, PlayerPanelTab tab) async {
  rig.opener.requestFocus();
  await tester.pump();
  rig.controller.open(tab);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 400));
}

Future<void> _key(WidgetTester tester, LogicalKeyboardKey k) async {
  await tester.sendKeyEvent(k);
  // the D-pad layer throttles key presses that arrive within a frame of each other
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 400));
}

/// The text of the row or button the ring is on, read off the focus tree.
String? _focusedLabel() {
  final ctx = FocusManager.instance.primaryFocus?.context;
  if (ctx == null) return null;
  String? found;
  void visit(Element e) {
    if (found != null) return;
    final w = e.widget;
    if (w is Text && w.data != null) {
      found = w.data;
      return;
    }
    e.visitChildElements(visit);
  }

  (ctx as Element).visitChildElements(visit);
  return found;
}

Finder _tab(PlayerPanelTab t) => find.byKey(ValueKey('panel-tab-${t.name}'));

FocusNode _tabNode(WidgetTester tester, PlayerPanelTab t) =>
    tester.widget<FocusableCard>(_tab(t)).focusNode!;

void main() {
  for (final size in const [Size(960, 540), Size(360, 640)]) {
    testWidgets(
      'opening puts the ring on the selected tab (${size.width.toInt()}x${size.height.toInt()})',
      (tester) async {
        final rig = _Rig();
        addTearDown(rig.dispose);
        await _pump(tester, rig, size: size);
        await _open(tester, rig, PlayerPanelTab.audio);
        expect(tester.takeException(), isNull);
        expect(
          FocusManager.instance.primaryFocus,
          _tabNode(tester, PlayerPanelTab.audio),
        );
        final focused = FocusManager.instance.primaryFocus!.context!;
        expect(
          ringShown(
            tester,
            find.byElementPredicate((e) => identical(e, focused)),
          ),
          isTrue,
        );
        expect(find.text('audio-row-0'), findsOneWidget);
      },
    );
  }

  testWidgets('Right on the strip selects the next tab and the pane follows', (
    tester,
  ) async {
    final rig = _Rig();
    addTearDown(rig.dispose);
    await _pump(tester, rig);
    await _open(tester, rig, PlayerPanelTab.speed);
    await _key(tester, LogicalKeyboardKey.arrowRight);
    expect(rig.controller.tab, PlayerPanelTab.audio);
    expect(find.text('audio-row-0'), findsOneWidget);
    expect(find.text('speed-row-0'), findsNothing);
    expect(
      FocusManager.instance.primaryFocus,
      _tabNode(tester, PlayerPanelTab.audio),
    );
    await _key(tester, LogicalKeyboardKey.arrowLeft);
    expect(rig.controller.tab, PlayerPanelTab.speed);
  });

  testWidgets('Down from the strip enters the pane and Up returns', (
    tester,
  ) async {
    final rig = _Rig();
    addTearDown(rig.dispose);
    await _pump(tester, rig);
    await _open(tester, rig, PlayerPanelTab.subtitles);
    await _key(tester, LogicalKeyboardKey.arrowDown);
    expect(_focusedLabel(), 'subtitles-row-0');
    await _key(tester, LogicalKeyboardKey.arrowDown);
    expect(_focusedLabel(), 'subtitles-row-1');
    await _key(tester, LogicalKeyboardKey.arrowUp);
    await _key(tester, LogicalKeyboardKey.arrowUp);
    expect(
      FocusManager.instance.primaryFocus,
      _tabNode(tester, PlayerPanelTab.subtitles),
    );
    expect(rig.controller.tab, PlayerPanelTab.subtitles);
  });

  testWidgets('the tab strip omits tabs not in the set', (tester) async {
    final rig = _Rig(
      tabs: {
        PlayerPanelTab.speed,
        PlayerPanelTab.sources,
        PlayerPanelTab.picture,
      },
    );
    addTearDown(rig.dispose);
    await _pump(tester, rig);
    await _open(tester, rig, PlayerPanelTab.speed);
    expect(_tab(PlayerPanelTab.speed), findsOneWidget);
    expect(_tab(PlayerPanelTab.sources), findsOneWidget);
    expect(_tab(PlayerPanelTab.picture), findsOneWidget);
    expect(_tab(PlayerPanelTab.audio), findsNothing);
    expect(_tab(PlayerPanelTab.episodes), findsNothing);
    await _key(tester, LogicalKeyboardKey.arrowRight);
    expect(rig.controller.tab, PlayerPanelTab.sources);
    await _key(tester, LogicalKeyboardKey.arrowRight);
    await _key(tester, LogicalKeyboardKey.arrowRight);
    expect(rig.controller.tab, PlayerPanelTab.picture, reason: 'the end holds');
  });

  testWidgets('a slide direction follows the tab index', (tester) async {
    final index = ValueNotifier(1);
    addTearDown(index.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 400,
            height: 100,
            child: ValueListenableBuilder<int>(
              valueListenable: index,
              builder: (_, i, __) => PanelSlide(
                index: i,
                child: SizedBox(key: ValueKey('pane$i'), height: 50),
              ),
            ),
          ),
        ),
      ),
    );
    final home = tester.getTopLeft(find.byKey(const ValueKey('pane1'))).dx;
    index.value = 2;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('pane2'))).dx,
      greaterThan(home),
      reason: 'a later tab arrives from the end side',
    );
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const ValueKey('pane1')), findsNothing);
    index.value = 0;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('pane0'))).dx,
      lessThan(home),
      reason: 'an earlier tab arrives from the start side',
    );
    await tester.pumpAndSettle();
  });

  testWidgets('reduced motion switches panes with no transition frames', (
    tester,
  ) async {
    final rig = _Rig();
    addTearDown(rig.dispose);
    await _pump(tester, rig, reduceMotion: true);
    await _open(tester, rig, PlayerPanelTab.speed);
    rig.controller.select(PlayerPanelTab.audio);
    await tester.pump();
    expect(find.text('audio-row-0'), findsOneWidget);
    expect(find.text('speed-row-0'), findsNothing);
    expect(
      find.descendant(
        of: find.byType(PanelSlide),
        matching: find.byType(FadeTransition),
      ),
      findsNothing,
    );
  });

  testWidgets('closing returns focus to the opener', (tester) async {
    final rig = _Rig();
    addTearDown(rig.dispose);
    await _pump(tester, rig);
    await _open(tester, rig, PlayerPanelTab.speed);
    expect(rig.opener.hasPrimaryFocus, isFalse);
    await tester.tap(find.byTooltip('Close'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(rig.closes, 1);
    expect(rig.controller.isOpen, isFalse);
    expect(rig.opener.hasPrimaryFocus, isTrue);
    expect(find.text('speed-row-0'), findsNothing);
  });

  for (final size in const [Size(960, 540), Size(360, 640)]) {
    testWidgets(
      'the panel is a right-edge box of panelWidthFor and never resizes the page (${size.width.toInt()}x${size.height.toInt()})',
      (tester) async {
        final rig = _Rig();
        addTearDown(rig.dispose);
        await _pump(tester, rig, size: size);
        await tester.pump();
        final before = tester.getSize(find.byKey(rig.pageKey));
        expect(before, size);
        await _open(tester, rig, PlayerPanelTab.speed);
        final box = tester.getRect(find.byKey(const ValueKey('player-panel')));
        expect(box.width, closeTo(panelWidthFor(size), 0.5));
        expect(box.right, greaterThan(size.width - 11));
        expect(tester.getSize(find.byKey(rig.pageKey)), before);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('a ListView pane switches tabs mid-animation without an exception', (
    tester,
  ) async {
    final rig = _Rig(listPane: true, rows: 20);
    addTearDown(rig.dispose);
    await _pump(tester, rig);
    await _open(tester, rig, PlayerPanelTab.speed);
    rig.controller.select(PlayerPanelTab.audio);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('speed-row-0'), findsOneWidget, reason: 'still leaving');
    expect(find.text('audio-row-0'), findsOneWidget);
    rig.controller.select(PlayerPanelTab.subtitles);
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.takeException(), isNull);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  test('panelWidthFor follows the side menu rule', () {
    expect(panelWidthFor(const Size(960, 540)), closeTo(393.6, 0.01));
    expect(panelWidthFor(const Size(1920, 1080)), 460);
    expect(panelWidthFor(const Size(700, 500)), 360);
    expect(panelWidthFor(const Size(360, 640)), 340);
  });

  for (final size in const [Size(960, 540), Size(360, 640)]) {
    testWidgets(
      'at 200 percent text the last row is reachable by Down (${size.width.toInt()}x${size.height.toInt()})',
      (tester) async {
        final rig = _Rig(rows: 10);
        addTearDown(rig.dispose);
        await _pump(tester, rig, size: size, textScale: 2);
        await _open(tester, rig, PlayerPanelTab.speed);
        for (var i = 0; i < 10; i++) {
          await _key(tester, LogicalKeyboardKey.arrowDown);
        }
        expect(tester.takeException(), isNull);
        expect(_focusedLabel(), 'speed-row-9');
        final panel = tester.getRect(find.byKey(const ValueKey('player-panel')));
        final row = tester.getRect(find.text('speed-row-9'));
        expect(panel.contains(row.center), isTrue);
      },
    );
  }

  for (final c in const [
    (Size(1920, 1080), 1.0),
    (Size(360, 640), 1.0),
    (Size(360, 640), 2.0),
    (Size(1280, 720), 2.0),
  ]) {
    testWidgets(
      'every tab fits the panel and Right reaches the last (${c.$1.width.toInt()} text ${c.$2})',
      (tester) async {
        final rig = _Rig();
        addTearDown(rig.dispose);
        await _pump(tester, rig, size: c.$1, textScale: c.$2);
        await _open(tester, rig, PlayerPanelTab.speed);
        final panel = tester.getRect(find.byKey(const ValueKey('player-panel')));
        for (final t in PlayerPanelTab.values) {
          final r = tester.getRect(_tab(t));
          expect(panel.contains(r.topLeft) && panel.contains(r.bottomRight),
              isTrue, reason: '${t.name} $r outside $panel');
          expect(r.height, greaterThanOrEqualTo(44));
          expect(r.width, greaterThanOrEqualTo(44));
        }
        for (var i = 0; i < PlayerPanelTab.values.length - 1; i++) {
          await _key(tester, LogicalKeyboardKey.arrowRight);
        }
        expect(tester.takeException(), isNull);
        expect(FocusManager.instance.primaryFocus,
            _tabNode(tester, PlayerPanelTab.values.last));
        final r = tester.getRect(_tab(PlayerPanelTab.values.last));
        expect(panel.contains(r.topLeft) && panel.contains(r.bottomRight),
            isTrue);
      },
    );
  }

  testWidgets('a pointer-style select while the ring is in a pane row ends on the new tab', (
    tester,
  ) async {
    final rig = _Rig();
    addTearDown(rig.dispose);
    await _pump(tester, rig);
    await _open(tester, rig, PlayerPanelTab.speed);
    await _key(tester, LogicalKeyboardKey.arrowDown);
    expect(_focusedLabel(), 'speed-row-0');
    rig.controller.select(PlayerPanelTab.audio);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.takeException(), isNull);
    expect(rig.controller.tab, PlayerPanelTab.audio);
    expect(find.text('audio-row-0'), findsOneWidget);
    expect(find.text('speed-row-0'), findsNothing);
  });

  testWidgets('the tab set shrinking under the open tab stays coherent', (
    tester,
  ) async {
    final rig = _Rig();
    addTearDown(rig.dispose);
    await _pump(tester, rig);
    await _open(tester, rig, PlayerPanelTab.speed);
    rig.tabsNotifier.value = const {PlayerPanelTab.sources};
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.takeException(), isNull);
    expect(find.text('sources-row-0'), findsOneWidget);
    expect(find.text('speed-row-0'), findsNothing);
    rig.tabsNotifier.value = _all;
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.takeException(), isNull);
  });

  testWidgets('in RTL the close button is on the left and the tab order mirrors', (
    tester,
  ) async {
    final rig = _Rig();
    addTearDown(rig.dispose);
    await _pump(tester, rig, direction: TextDirection.rtl);
    await _open(tester, rig, PlayerPanelTab.speed);
    final close = tester.getCenter(find.byIcon(Icons.close_rounded));
    final panel = tester.getRect(find.byKey(const ValueKey('player-panel')));
    expect(close.dx, lessThan(panel.center.dx));
    expect(
      tester.getCenter(_tab(PlayerPanelTab.speed)).dx,
      greaterThan(tester.getCenter(_tab(PlayerPanelTab.audio)).dx),
    );
    await _key(tester, LogicalKeyboardKey.arrowLeft);
    expect(rig.controller.tab, PlayerPanelTab.audio, reason: 'Left is onward');
  });
}
