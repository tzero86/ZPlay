/// Home's spotlight state machine (Stage 2f, adapted from VyseTV).
///
/// After 10 s idle at the top, or a scroll up at the top, a pointer Home enters
/// spotlight: the hero takes the window, the rows below it fade and stop being
/// clickable or focusable, and the list stops scrolling. A downward wheel, Down,
/// Escape or a resize into the phone band leaves it, and a 600 ms cooldown
/// keeps a trackpad's momentum from bouncing straight back in. Never on a phone
/// or a television.
///
/// Driven through the real page on a fake clock; "in spotlight" is read from the
/// flag the page hands the hero, and "rows hidden" from the guards around the
/// first rail.
library;

import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zplay/pages/home/home_page.dart';
import 'package:zplay/services/addon/addon_manager.dart';
import 'package:zplay/services/collections/collections_service.dart';
import 'package:zplay/services/home/home_page_settings.dart';
import 'package:zplay/services/layout/form_factor.dart';
import 'package:zplay/services/metadata/metadata_service.dart';
import 'package:zplay/shell/app_shell_scope.dart';
import 'package:zplay/widgets/common/focusable_card.dart';
import 'package:zplay/widgets/home/continue_watching_slider.dart';
import 'package:zplay/widgets/home/hero_banner.dart';
import 'package:zplay/widgets/home/hero_stage.dart';
import 'package:zplay/widgets/movie/movie_slider_section.dart';

const Size _desktop = Size(1280, 720);
const Size _phone = Size(400, 800);

String _catalogJson(String catalogId) => jsonEncode({
  'metas': [
    for (var i = 0; i < 4; i++)
      {
        'id': 'tt-$catalogId-$i',
        'name': 'Spot $catalogId $i',
        'type': 'movie',
        'releaseInfo': '2026',
        'poster': 'https://example.invalid/$catalogId-$i.jpg',
      },
  ],
});

class _RouteCatalogs extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final segments = request.url.pathSegments;
    final isCatalog = segments.length == 3 && segments.first == 'catalog';
    final body = isCatalog
        ? _catalogJson(segments[2].replaceAll('.json', ''))
        : null;
    return http.StreamedResponse(
      body == null
          ? const Stream<List<int>>.empty()
          : Stream.value(utf8.encode(body)),
      body == null ? 503 : 200,
      request: request,
    );
  }
}

final String _probeAddon = jsonEncode([
  {
    'id': 'com.probe.stremio',
    'baseUrl': 'https://v3-cinemeta.strem.io',
    'enabled': true,
    'enableCatalogs': true,
    'name': 'Probe',
    'manifest': {
      'id': 'com.probe.stremio',
      'name': 'Probe',
      'version': 'v1.0.0',
      'description': 'test',
      'catalogs': [
        {'type': 'movie', 'id': 'spot-a', 'name': 'Spot A'},
        {'type': 'movie', 'id': 'spot-b', 'name': 'Spot B'},
        {'type': 'movie', 'id': 'spot-c', 'name': 'Spot C'},
      ],
    },
  },
]);

AppShellController _shell() {
  final slot = ValueNotifier(ShellSlot.home);
  return AppShellController(
    current: slot,
    onSelect: (next) {
      slot.value = next;
      return true;
    },
    formFactor: () => FormFactor.expanded,
  );
}

void _setCanvas(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
}

Future<void> _mountHome(
  WidgetTester tester, {
  Size canvas = _desktop,
  FocusOnKeyEventCallback? outerKeys,
  double railInset = 0,
}) async {
  _setCanvas(tester, canvas);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      home: AppShellScope(
        controller: _shell(),
        railInset: railInset,
        child: Scaffold(
          body: outerKeys == null
              ? const HomePage()
              : Focus(
                  canRequestFocus: false,
                  skipTraversal: true,
                  onKeyEvent: outerKeys,
                  child: const HomePage(),
                ),
        ),
      ),
    ),
  );
  // Past the intro splash and the home stream.
  await tester.pump();
  await tester.pump(const Duration(seconds: 2));
  await tester.pump(const Duration(milliseconds: 500));
  await tester.pump(const Duration(milliseconds: 600));
  await tester.pump(const Duration(milliseconds: 600));
  await tester.pump(const Duration(milliseconds: 400));
}

/// Lets the hero morph and the row fade finish.
Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 250));
  }
}

bool _inSpotlight(WidgetTester tester) =>
    tester.widget<HeroBanner>(find.byType(HeroBanner)).spotlight;

Finder get _firstRail => find.byType(MovieSliderSection).first;

/// The first row below the hero. Rails further down are past the cache
/// extent once the hero fills the window, so they are not even built.
Finder get _firstRow => find.byType(ContinueWatchingSlider);

bool _rowsIgnored(WidgetTester tester) => _guarded(
  tester,
  (w) => w is IgnorePointer && w.ignoring,
);

bool _rowsUnfocusable(WidgetTester tester) => _guarded(
  tester,
  (w) => w is ExcludeFocus && w.excluding,
);

bool _guarded(WidgetTester tester, bool Function(Widget) guard) {
  expect(_firstRow, findsOneWidget, reason: 'precondition: the row is built');
  return find
      .ancestor(of: _firstRow, matching: find.byWidgetPredicate(guard))
      .evaluate()
      .isNotEmpty;
}

double _pageOffset(WidgetTester tester) {
  final pageScroll = find.ancestor(
    of: find.byType(HeroSlideStage),
    matching: find.byWidgetPredicate(
      (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
    ),
  );
  return tester.state<ScrollableState>(pageScroll.first).position.pixels;
}

ScrollPosition _pagePosition(WidgetTester tester) {
  final pageScroll = find.ancestor(
    of: find.byType(HeroSlideStage),
    matching: find.byWidgetPredicate(
      (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
    ),
  );
  return tester.state<ScrollableState>(pageScroll.first).position;
}

const Offset _heroPoint = Offset(640, 300);

Future<void> _wheel(WidgetTester tester, double dy) async {
  final pointer = TestPointer(7, PointerDeviceKind.mouse);
  pointer.hover(_heroPoint);
  await tester.sendEventToBinding(pointer.scroll(Offset(0, dy)));
  await tester.pump();
}

Future<TestGesture> _mouse(WidgetTester tester) async {
  final g = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await g.addPointer(location: _heroPoint);
  return g;
}

Finder get _heroPlay =>
    find.ancestor(of: find.text('Play'), matching: find.byType(FocusableCard));

FocusNode _nodeOf(WidgetTester tester, Finder card) => tester
    .widget<Focus>(find.descendant(of: card, matching: find.byType(Focus)).first)
    .focusNode!;

/// Drives Home into spotlight by sitting idle at the top.
Future<void> _enterByIdle(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 11));
  await _settle(tester);
  expect(_inSpotlight(tester), isTrue, reason: 'precondition: in spotlight');
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'zplay_p2p_warning_never_show': true,
      'home_intro_seen': true,
    });
    AddonManager.readStoredForTesting = () async => _probeAddon;
    await AddonManager.instance.reload();
    DeviceProfile.debugSetTelevision(value: false);
    MetadataService.client = _RouteCatalogs();
    HomePageSettings.heroAutoRotate.value = false;
    CollectionsService.showOnHome.value = false;
  });

  tearDown(() {
    AddonManager.readStoredForTesting = null;
    DeviceProfile.debugSetTelevision(value: false);
    HomePageSettings.heroAutoRotate.value = true;
    CollectionsService.showOnHome.value = true;
    MetadataService.clearCache();
    MetadataService.client = http.Client();
  });

  testWidgets('idle for 10 s at the top enters spotlight', (tester) async {
    await _mountHome(tester);
    final mouse = await _mouse(tester);
    await mouse.moveTo(_heroPoint + const Offset(4, 0));
    await tester.pump(const Duration(milliseconds: 9800));
    expect(_inSpotlight(tester), isFalse);
    await tester.pump(const Duration(milliseconds: 400));
    await _settle(tester);
    expect(_inSpotlight(tester), isTrue);
    await mouse.removePointer();
  });

  testWidgets('moving the pointer re-arms the idle timer', (tester) async {
    await _mountHome(tester);
    final mouse = await _mouse(tester);
    await mouse.moveTo(_heroPoint + const Offset(4, 0));
    await tester.pump(const Duration(seconds: 6));
    await mouse.moveTo(_heroPoint + const Offset(8, 0));
    await tester.pump(const Duration(seconds: 6));
    expect(
      _inSpotlight(tester),
      isFalse,
      reason: '12 s since the first move, but only 6 s since the last',
    );
    await tester.pump(const Duration(milliseconds: 4200));
    await _settle(tester);
    expect(_inSpotlight(tester), isTrue);
    await mouse.removePointer();
  });

  testWidgets(
    'scrolling down with the wheel leaves spotlight and the rows are '
    'interactive again',
    (tester) async {
      await _mountHome(tester);
      await _enterByIdle(tester);
      await _wheel(tester, 120);
      await _settle(tester);
      expect(_inSpotlight(tester), isFalse);
      expect(_rowsIgnored(tester), isFalse);
      expect(_rowsUnfocusable(tester), isFalse);
    },
  );

  testWidgets('rows are ignored and unfocusable in spotlight', (tester) async {
    await _mountHome(tester);
    expect(_rowsIgnored(tester), isFalse);
    expect(_rowsUnfocusable(tester), isFalse);

    // Focus on a row card, page back at the top: entering must not leave it
    // on a row nobody can see.
    final card = find
        .descendant(of: _firstRail, matching: find.byType(FocusableCard))
        .first;
    _nodeOf(tester, card).requestFocus();
    await tester.pump();
    _pagePosition(tester).jumpTo(0);
    await tester.pump();

    // Read early in the morph, while the rows are still on screen (once the
    // hero fills the window they are past the cache extent and not built).
    await tester.pump(const Duration(seconds: 11));
    await tester.pump(const Duration(milliseconds: 50));
    expect(_inSpotlight(tester), isTrue);
    expect(_rowsIgnored(tester), isTrue);
    expect(_rowsUnfocusable(tester), isTrue);
    await _settle(tester);
    expect(
      _nodeOf(tester, _heroPlay).hasPrimaryFocus,
      isTrue,
      reason: 'focus on a hidden row moves to the hero Play',
    );
    final physics = tester
        .widget<Scrollable>(
          find
              .ancestor(
                of: find.byType(HeroSlideStage),
                matching: find.byWidgetPredicate(
                  (w) =>
                      w is Scrollable && w.axisDirection == AxisDirection.down,
                ),
              )
              .first,
        )
        .physics;
    expect(physics, isA<NeverScrollableScrollPhysics>());
  });

  testWidgets('leaving then a scroll-up within 600 ms does not re-enter', (
    tester,
  ) async {
    await _mountHome(tester);
    await _enterByIdle(tester);
    await _wheel(tester, 120);
    await tester.pump(const Duration(milliseconds: 200));
    expect(_inSpotlight(tester), isFalse);
    await _wheel(tester, -120);
    await tester.pump(const Duration(milliseconds: 100));
    expect(_inSpotlight(tester), isFalse, reason: 'still cooling down');
    await _settle(tester);
  });

  testWidgets('scroll-up at the top after the cooldown enters', (tester) async {
    await _mountHome(tester);
    await _wheel(tester, -120);
    await _settle(tester);
    expect(_inSpotlight(tester), isTrue, reason: 'never left, so cooled');

    await _wheel(tester, 120);
    await tester.pump(const Duration(milliseconds: 700));
    expect(_inSpotlight(tester), isFalse);
    await _wheel(tester, -120);
    await _settle(tester);
    expect(_inSpotlight(tester), isTrue);
  });

  testWidgets('never enters on phone width or with remote input', (
    tester,
  ) async {
    await _mountHome(tester, canvas: _phone);
    await _wheel(tester, -120);
    await tester.pump(const Duration(seconds: 11));
    await _settle(tester);
    expect(_inSpotlight(tester), isFalse);
    expect(_rowsIgnored(tester), isFalse);

    // A television: Home is inert.
    DeviceProfile.debugSetTelevision(value: true);
    await tester.pumpWidget(const SizedBox());
    await _mountHome(tester, canvas: const Size(1920, 1080));
    await tester.pump(const Duration(seconds: 11));
    await _settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await _settle(tester);
    expect(_inSpotlight(tester), isFalse);
    expect(_rowsIgnored(tester), isFalse);
    expect(_rowsUnfocusable(tester), isFalse);
  });

  group('under the shell rail (railInset 64)', () {
    testWidgets('the framed hero clears the rail and its text clears it too', (
      tester,
    ) async {
      await _mountHome(tester, railInset: 64);
      // The hero is a framed picture now: its frame starts 10 dp inside the
      // rail inset, so the art clears the rail instead of running under it.
      expect(tester.getRect(find.byType(HeroSlideStage).first).left, 74);
      expect(find.byKey(const Key('hero-rail-scrim')), findsWidgets);
      expect(tester.getRect(_heroPlay.first).left, greaterThanOrEqualTo(64));
      expect(tester.getRect(_firstRow).left, 64);
    });

    testWidgets('the spotlight block stays centred on the window', (
      tester,
    ) async {
      await _mountHome(tester, railInset: 64);
      await _enterByIdle(tester);
      final play = tester.getRect(_heroPlay.first);
      final row = find.ancestor(of: _heroPlay.first, matching: find.byType(Row));
      // The action row is the block's widest line; its centre is the block's.
      final block = tester.getRect(row.first);
      expect(play.left, greaterThan(64));
      expect((block.center.dx - _desktop.width / 2).abs(), lessThan(1.0));
    });
  });

  testWidgets('resizing to phone width while in spotlight leaves it', (
    tester,
  ) async {
    await _mountHome(tester);
    await _enterByIdle(tester);
    _setCanvas(tester, const Size(500, 720));
    await _settle(tester);
    expect(_inSpotlight(tester), isFalse);
    expect(_rowsIgnored(tester), isFalse);
    _setCanvas(tester, _desktop);
    await _settle(tester);
    expect(_inSpotlight(tester), isFalse, reason: 'a resize back is not idle');
  });

  testWidgets('Down key and Escape leave spotlight', (tester) async {
    await _mountHome(tester);
    _nodeOf(tester, _heroPlay).requestFocus();
    await tester.pump();
    await _enterByIdle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await _settle(tester);
    expect(_inSpotlight(tester), isFalse);

    // Up from the hero opens it again.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await _settle(tester);
    expect(_inSpotlight(tester), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await _settle(tester);
    expect(_inSpotlight(tester), isFalse);
  });

  testWidgets('scroll offset is 0 on leaving', (tester) async {
    await _mountHome(tester);
    await _enterByIdle(tester);
    // The tick that leaves is spent leaving, not scrolling the list.
    await _wheel(tester, 240);
    await _settle(tester);
    expect(_inSpotlight(tester), isFalse);
    expect(_pageOffset(tester), 0);
  });

  testWidgets(
    'a touch pull-down at the top refreshes and does not enter spotlight',
    (tester) async {
      await _mountHome(tester);
      final gesture = await tester.startGesture(
        _heroPoint,
        kind: PointerDeviceKind.touch,
      );
      var entered = false;
      var refreshed = false;
      for (var i = 0; i < 20; i++) {
        await gesture.moveBy(const Offset(0, 15));
        await tester.pump(const Duration(milliseconds: 16));
        if (find.byType(HeroBanner).evaluate().isNotEmpty) {
          entered |= _inSpotlight(tester);
        }
      }
      await gesture.up();
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        refreshed |=
            find.byType(RefreshProgressIndicator).evaluate().isNotEmpty;
        if (find.byType(HeroBanner).evaluate().isNotEmpty) {
          entered |= _inSpotlight(tester);
        }
      }
      expect(entered, isFalse, reason: 'a pull-down belongs to refresh');
      expect(refreshed, isTrue, reason: 'the RefreshIndicator fired');
      await tester.pump(const Duration(seconds: 3));
    },
  );

  testWidgets(
    'Left/Right browse slides in spotlight but fall through at the ends',
    (tester) async {
      final reachedOuter = <LogicalKeyboardKey>[];
      await _mountHome(
        tester,
        outerKeys: (node, event) {
          if (event is KeyDownEvent) reachedOuter.add(event.logicalKey);
          return KeyEventResult.ignored;
        },
      );
      _nodeOf(tester, _heroPlay).requestFocus();
      await tester.pump();
      await _enterByIdle(tester);

      // First slide: Left cannot move, so it reaches traversal.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await _settle(tester);
      expect(reachedOuter, [LogicalKeyboardKey.arrowLeft]);

      // Right moves a slide and is spent there.
      reachedOuter.clear();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await _settle(tester);
      expect(reachedOuter, isEmpty);
      expect(_inSpotlight(tester), isTrue);
    },
  );

  testWidgets('a slow touch swipe up leaves spotlight; a short one does not', (
    tester,
  ) async {
    await _mountHome(tester);
    await _enterByIdle(tester);

    // About 35 dp in 5 dp steps, most of it eaten by the touch slop.
    var gesture = await tester.startGesture(
      _heroPoint,
      kind: PointerDeviceKind.touch,
    );
    for (var i = 0; i < 7; i++) {
      await gesture.moveBy(const Offset(0, -5));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await _settle(tester);
    expect(_inSpotlight(tester), isTrue, reason: 'too short to count');

    // 5 dp per update never passes a per-update threshold; the total does.
    gesture = await tester.startGesture(
      _heroPoint,
      kind: PointerDeviceKind.touch,
    );
    for (var i = 0; i < 14; i++) {
      await gesture.moveBy(const Offset(0, -5));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await _settle(tester);
    expect(_inSpotlight(tester), isFalse);
  });
}
