/// The hero changes slides by cross-fading in place, not by paging.
///
/// Every title here carries no artwork and an id metahub cannot address, so
/// no image request leaves the test; detail reads answer 404.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:zplay/models/movie/movie.dart';
import 'package:zplay/services/hero/hero_art_quality.dart';
import 'package:zplay/services/home/home_page_settings.dart';
import 'package:zplay/services/layout/form_factor.dart';
import 'package:zplay/services/metadata/metadata_service.dart';
import 'package:zplay/services/theme/design_tokens.dart';
import 'package:zplay/widgets/common/focusable_card.dart';
import 'package:zplay/widgets/home/hero_banner.dart';
import 'package:zplay/widgets/home/hero_stage.dart';

class _NotFound extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async =>
      http.StreamedResponse(Stream.value(const <int>[]), 404);
}

const _titles = ['Slide Alpha', 'Slide Beta', 'Slide Gamma'];

Movie _movie(int i) => Movie(
  id: 'film-$i',
  name: _titles[i],
  type: 'movie',
  addonBaseUrl: 'https://addon.invalid',
  year: '2026',
);

Future<void> _pumpBanner(
  WidgetTester tester, {
  int count = 2,
  bool reducedMotion = false,
  Future<void> Function(String url, int width)? precache,
  Movie Function(int i)? movie,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(disableAnimations: reducedMotion),
          child: Scaffold(
            body: ListView(
              children: [
                HeroBanner(
                  movies: [
                    for (var i = 0; i < count; i++) (movie ?? _movie)(i),
                  ],
                  precacheOverride: precache,
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

/// The slide titles currently in the hero, in tree order: during a fade the
/// outgoing slide comes first and the incoming one last.
List<String> _heroTitles(WidgetTester tester) => [
  for (final element in find
      .descendant(of: find.byType(HeroSlideStage), matching: find.byType(Text))
      .evaluate())
    if (_titles.contains((element.widget as Text).data))
      (element.widget as Text).data!,
];

String _current(WidgetTester tester) => _heroTitles(tester).last;

Future<void> _tapDash(WidgetTester tester, int index) async {
  // The indicator's segments: the banner's cards that are not inside a slide.
  final inSlides = find
      .descendant(
        of: find.byType(HeroSlideStage),
        matching: find.byType(FocusableCard),
      )
      .evaluate()
      .toSet();
  final segments = find
      .descendant(
        of: find.byType(HeroBanner),
        matching: find.byType(FocusableCard),
      )
      .evaluate()
      .where((e) => !inSlides.contains(e))
      .toList();
  final box = segments[index].renderObject! as RenderBox;
  await tester.tapAt(box.localToGlobal(box.size.center(Offset.zero)));
}

Future<void> _dispose(WidgetTester tester) async {
  HomePageSettings.heroAutoRotate.value = false;
  HomePageSettings.changeNotifier.value++;
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 2));
}

void main() {
  setUp(() {
    HomePageSettings.heroAutoRotate.value = false;
    HomePageSettings.heroRotateSeconds.value = 1;
    MetadataService.client = _NotFound();
    DeviceProfile.debugSetTelevision(value: false);
  });
  tearDown(() {
    HomePageSettings.heroAutoRotate.value = true;
    HomePageSettings.heroRotateSeconds.value = 6;
    DeviceProfile.debugSetTelevision(value: false);
    MetadataService.clearCache();
    MetadataService.client = http.Client();
  });

  testWidgets('auto-rotate advances index with a fade, not a scroll', (
    tester,
  ) async {
    HomePageSettings.heroAutoRotate.value = true;
    await _pumpBanner(tester);
    expect(_heroTitles(tester), [_titles[0]]);
    expect(find.byType(PageView), findsNothing);

    await tester.pump(const Duration(milliseconds: 1000));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(PageView), findsNothing);
    expect(
      _heroTitles(tester),
      [_titles[0], _titles[1]],
      reason: 'mid-fade both the outgoing and the incoming slide are drawn',
    );

    // Stop the next tick so the end of this fade is all that is left.
    HomePageSettings.heroAutoRotate.value = false;
    HomePageSettings.changeNotifier.value++;
    await tester.pump(ZplayMotion.heroFade);
    expect(_heroTitles(tester), [_titles[1]]);
    await _dispose(tester);
  });

  testWidgets('a phone swipe left selects the next slide', (tester) async {
    await _pumpBanner(tester, count: 3);
    await tester.fling(
      find.byType(HeroSlideStage),
      const Offset(-300, 0),
      1000,
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(_heroTitles(tester), [_titles[1]]);

    // Right goes back; past the first slide it clamps rather than wraps.
    for (var i = 0; i < 2; i++) {
      await tester.fling(
        find.byType(HeroSlideStage),
        const Offset(300, 0),
        1000,
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
    }
    expect(_heroTitles(tester), [_titles[0]]);
    await _dispose(tester);
  });

  testWidgets('a slow drag past a quarter of the band selects a slide', (
    tester,
  ) async {
    await _pumpBanner(tester, count: 3);
    final band = tester.getRect(find.byType(HeroSlideStage));

    // 20 dp every 200 ms is 100 dp/s: below the fling bar, so only the
    // distance can carry it. A short slow pull stays put.
    Future<void> slowDrag(double dx, int steps) async {
      final gesture = await tester.startGesture(band.center);
      for (var i = 0; i < steps; i++) {
        await gesture.moveBy(Offset(dx, 0));
        await tester.pump(const Duration(milliseconds: 200));
      }
      await gesture.up();
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
    }

    await slowDrag(-20, 4);
    expect(_heroTitles(tester), [_titles[0]], reason: '80 dp is a pull');

    final steps = (band.width * 0.3 / 20).ceil();
    await slowDrag(-20, steps);
    expect(_heroTitles(tester), [_titles[1]], reason: 'left is next');

    await slowDrag(20, steps);
    expect(_heroTitles(tester), [_titles[0]], reason: 'right is previous');
    await _dispose(tester);
  });

  testWidgets('a swipe is ignored when FormFactorService.hasRemoteInput', (
    tester,
  ) async {
    DeviceProfile.debugSetTelevision(value: true);
    await _pumpBanner(tester);
    expect(
      find.ancestor(
        of: find.byType(HeroSlideStage),
        matching: find.byWidgetPredicate(
          (w) => w is GestureDetector && w.onHorizontalDragEnd != null,
        ),
      ),
      findsNothing,
      reason: 'no drag handler at all on a remote device',
    );
    await tester.fling(
      find.byType(HeroSlideStage),
      const Offset(-300, 0),
      1000,
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(_heroTitles(tester), [_titles[0]]);
    await _dispose(tester);
  });

  testWidgets(
    'dropping the current slide via onArtworkRejected shows the next one',
    (tester) async {
      await _pumpBanner(tester, count: 3);
      await _tapDash(tester, 2);
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      expect(_heroTitles(tester), [_titles[2]]);

      // The last slide is dropped: the index clamps onto what is left.
      tester.widget<HeroSlide>(find.byType(HeroSlide)).onArtworkRejected!();
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(
        _heroTitles(tester),
        [_titles[1]],
        reason: 'the dropped slide is cut, not faded, and the index clamps',
      );

      // The first slide is dropped while it is the one on screen.
      await _tapDash(tester, 0);
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      expect(_current(tester), _titles[0]);
      tester.widget<HeroSlide>(find.byType(HeroSlide)).onArtworkRejected!();
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(_heroTitles(tester), [_titles[1]]);
      await _dispose(tester);
    },
  );

  testWidgets('reduced motion jumps with no timer', (tester) async {
    HomePageSettings.heroAutoRotate.value = true;
    await _pumpBanner(tester, reducedMotion: true);
    await tester.pump(const Duration(seconds: 3));
    expect(_heroTitles(tester), [_titles[0]], reason: 'no rotation timer');

    await _tapDash(tester, 1);
    await tester.pump();
    expect(_heroTitles(tester), [_titles[1]], reason: 'a jump, not a fade');
    await _dispose(tester);
  });

  group('warming the next slide', () {
    const sharp = 'https://img.invalid/next.jpg';
    Movie withArt(int i) => i == 1
        ? Movie(
            id: 'film-1',
            name: _titles[1],
            type: 'movie',
            addonBaseUrl: 'https://addon.invalid',
            year: '2026',
            backdrop: sharp,
          )
        : _movie(i);

    tearDown(HeroArtQuality.clear);

    Future<List<(String, int)>> run(
      WidgetTester tester, {
      required bool isSharp,
      int count = 2,
    }) async {
      final calls = <(String, int)>[];
      HeroArtQuality.debugProbe = (url) async =>
          isSharp ? const Size(1920, 1080) : const Size(300, 450);
      await HeroArtQuality.probe(sharp);
      await _pumpBanner(
        tester,
        count: count,
        movie: withArt,
        precache: (url, width) async => calls.add((url, width)),
      );
      await tester.pump(const Duration(milliseconds: 50));
      return calls;
    }

    testWidgets('requests the next slide sharp art once', (tester) async {
      final calls = await run(tester, isSharp: true);
      final width = HeroArtwork.cacheWidthFor(
        tester.element(find.byType(HeroBanner)),
      );
      expect(calls, [(sharp, width)]);

      // Selecting the slide before it, then back, does not warm it again.
      await _tapDash(tester, 0);
      await tester.pump();
      expect(calls.length, 1);
      await _dispose(tester);
    });

    testWidgets('skips a still not known sharp', (tester) async {
      final calls = await run(tester, isSharp: false);
      expect(calls, isEmpty);
      await _dispose(tester);
    });

    testWidgets('does nothing with a single slide', (tester) async {
      final calls = await run(tester, isSharp: true, count: 1);
      expect(calls, isEmpty);
      await _dispose(tester);
    });
  });
}
