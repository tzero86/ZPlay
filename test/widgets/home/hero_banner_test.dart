/// The hero's metadata line and its interaction with the slide's layout.
///
/// The line used to be a private `_HeroMetaLine` inside `hero_banner.dart`;
/// it is now the shared `HeroMetaLine` from `common/hero_meta_line.dart`, with
/// the genre cap moved to the call site. These tests pin the two things that
/// move could silently break: the terms and their interpuncts stay one `Text`
/// (so the band's height arithmetic holds), and the score stays the badge in
/// front of that line rather than a term inside it.
///
/// Every movie here carries no artwork at all - no backdrop, no poster, and an
/// id metahub cannot address - so no image request leaves the test.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:zplay/models/movie/movie.dart';
import 'package:zplay/models/movie/movie_detail.dart';
import 'package:zplay/pages/player/watch_screen.dart';
import 'package:zplay/services/home/home_page_settings.dart';
import 'package:zplay/services/layout/device_profile.dart';
import 'package:zplay/services/playback/quick_play_settings.dart';
import 'package:zplay/utils/navigation/route_transitions.dart';
import 'package:zplay/services/my_list/my_list_service.dart';
import 'package:zplay/widgets/common/hero_meta_line.dart';
import 'package:zplay/widgets/common/pill_button.dart';
import 'package:zplay/widgets/common/trailer_mute_button.dart';
import 'package:zplay/widgets/home/hero_banner.dart';
import 'package:zplay/widgets/movie/trailer_preview.dart';

/// A catalog row the slide can paint nothing from: `film-1` is not `tt` plus
/// digits, so the metahub still is skipped rather than requested.
Movie _movie({
  String name = 'The Odyssey',
  String? year = '2024',
  String? poster,
  String? trailerKey,
}) => Movie(
  id: 'film-1',
  name: name,
  year: year,
  poster: poster,
  trailerKey: trailerKey,
  type: 'movie',
  addonBaseUrl: 'https://catalog.example',
);

MovieDetail _detail({
  List<String> genres = const ['Action', 'Adventure', 'Thriller', 'Drama'],
  String? year = '2024',
  String? runtime = '1h 47m',
  String? imdbRating = '8.0',
}) => MovieDetail(
  id: 'film-1',
  type: 'movie',
  name: 'The Odyssey',
  year: year,
  runtime: runtime,
  imdbRating: imdbRating,
  genres: genres,
);

/// Pumps one slide on a bounded surface.
///
/// Reduced motion is forced on: the slide's Ken Burns drift then never starts
/// (see `_HeroSlideState._onShellSlotChanged`), so there is no ticking
/// animation between the test's frames and no state left over at teardown.
Future<void> _pumpSlide(
  WidgetTester tester, {
  required Movie movie,
  MovieDetail? detail,
  double width = 800,
  double height = 400,
  bool actionsYielded = false,
  bool spotlight = false,
  bool reducedMotion = true,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(disableAnimations: reducedMotion),
          child: Scaffold(
            body: Center(
              child: SizedBox(
                width: width,
                height: height,
                child: HeroSlide(
                  movie: movie,
                  detail: detail,
                  screenWidth: width,
                  bandHeight: height,
                  actionsYielded: actionsYielded,
                  spotlight: spotlight,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

/// Answers every poster request with a pending stream, or with an error.
class _PosterCache extends BaseCacheManager with ImageCacheManager {
  _PosterCache({this.fail = false});
  final bool fail;

  Stream<FileResponse> _stream() => fail
      ? Stream<FileResponse>.error(Exception('404'))
      : StreamController<FileResponse>.broadcast().stream;

  @override
  Stream<FileResponse> getFileStream(
    String url, {
    String? key,
    Map<String, String>? headers,
    bool withProgress = false,
  }) => _stream();

  @override
  Stream<FileResponse> getImageFile(
    String url, {
    String? key,
    Map<String, String>? headers,
    bool withProgress = false,
    int? maxHeight,
    int? maxWidth,
  }) => _stream();

  @override
  Future<FileInfo?> getFileFromCache(
    String key, {
    bool ignoreMemCache = false,
  }) async => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _posterUrl = 'https://images.metahub.space/poster/medium/tt1/img';
const _card = Key('hero-poster-card');

Future<void> _pumpWide(
  WidgetTester tester, {
  required Movie movie,
  double width = 1280,
  double bandHeight = 400,
  double viewHeight = 1100,
  bool fail = false,
  bool spotlight = false,
  bool reducedMotion = true,
  MovieDetail? detail,
}) async {
  tester.view.physicalSize = Size(width, viewHeight);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  HeroSlide.posterCacheManagerForTesting = _PosterCache(fail: fail);
  addTearDown(() => HeroSlide.posterCacheManagerForTesting = null);
  await _pumpSlide(
    tester,
    movie: movie,
    detail: detail ?? _detail(),
    width: width,
    height: bandHeight,
    spotlight: spotlight,
    reducedMotion: reducedMotion,
  );
}

void main() {
  tearDown(() => QuickPlaySettings.enabled.value = false);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    MyListService.items.value = [];
    HomePageSettings.heroStyle.value = HeroStyle.immersive;
    QuickPlaySettings.enabled.value = true;
    imageCache.clear();
    imageCache.clearLiveImages();
  });

  testWidgets('expanded form factor draws the poster card beside the title', (
    tester,
  ) async {
    await _pumpWide(tester, movie: _movie(poster: _posterUrl));

    // The key sits on the box that carries the 32 dp gap.
    final card = tester.getRect(find.byKey(_card));
    expect(card.width - 32, closeTo(1280 * .148, 0.5));
    expect(card.height, closeTo((card.width - 32) * 1.5, 0.5));
    final title = tester.getTopLeft(find.text('The Odyssey'));
    expect(title.dx, closeTo(card.right, 0.5));
    expect(tester.takeException(), isNull);
  });

  testWidgets('phone and compact bands draw no poster card', (tester) async {
    await _pumpWide(tester, movie: _movie(poster: _posterUrl), width: 390);
    expect(find.byKey(_card), findsNothing);

    await _pumpWide(tester, movie: _movie(poster: _posterUrl), bandHeight: 280);
    expect(find.byKey(_card), findsNothing);
  });

  testWidgets('a title with no poster draws no card and no gap', (
    tester,
  ) async {
    await _pumpWide(tester, movie: _movie());
    expect(find.byKey(_card), findsNothing);
    expect(tester.getTopLeft(find.text('The Odyssey')).dx, 48);

    await _pumpWide(tester, movie: _movie(poster: '  '));
    expect(find.byKey(_card), findsNothing);
    expect(tester.getTopLeft(find.text('The Odyssey')).dx, 48);
  });

  testWidgets('poster card folds away while the trailer preview is up', (
    tester,
  ) async {
    await _pumpWide(tester, movie: _movie(poster: _posterUrl));
    final before = tester.getSize(find.byKey(_card)).width;
    expect(before, greaterThan(0));

    tester
        .widget<TrailerPreviewGate>(find.byType(TrailerPreviewGate))
        .onPreviewUp!(true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    // MediaQuery here disables animations, so the fold lands at once.
    expect(tester.getSize(find.byKey(_card)).width, 0);
    expect(tester.getTopLeft(find.text('The Odyssey')).dx, 48);
    expect(tester.takeException(), isNull);
  });

  testWidgets('poster 404 collapses the card without overflow', (
    tester,
  ) async {
    await _pumpWide(tester, movie: _movie(poster: _posterUrl), fail: true);
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(tester.getSize(find.byKey(_card)).width, 0);
    expect(tester.getTopLeft(find.text('The Odyssey')).dx, 48);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a collapsed poster gives its width back to the text column', (
    tester,
  ) async {
    double wrapMax() =>
        tester.renderObject<RenderBox>(find.byType(Wrap)).constraints.maxWidth;

    await _pumpWide(
      tester,
      movie: _movie(poster: _posterUrl),
      width: 900,
      fail: true,
    );
    final beside = wrapMax();
    expect(beside, lessThan(900 - 96), reason: 'precondition: poster shown');
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(tester.getSize(find.byKey(_card)).width, 0);
    expect(wrapMax(), greaterThan(beside), reason: 'the 404 returns the width');
    expect(tester.takeException(), isNull);
  });

  group('the action row stays one row beside the poster', () {
    for (final (width, band) in const [(1280.0, 400.0), (1920.0, 600.0)]) {
      testWidgets('at ${width.toInt()} wide', (tester) async {
        await _pumpWide(
          tester,
          movie: _movie(poster: _posterUrl, trailerKey: 'abc123'),
          width: width,
          bandHeight: band,
        );
        expect(
          tester.getSize(find.byKey(_card)).width,
          greaterThan(0),
          reason: 'precondition: the poster is showing',
        );

        List<double> rowTops() => [
          for (final e in find.byType(PillButton).evaluate())
            tester.getTopLeft(find.byElementPredicate((x) => x == e)).dy,
          for (final e in find.byType(TrailerMuteButton).evaluate())
            tester.getTopLeft(find.byElementPredicate((x) => x == e)).dy,
        ];

        expect(find.text('Trailer'), findsOneWidget);
        expect(find.byTooltip('Add to My List'), findsOneWidget);
        final tops = rowTops();
        expect(tops.length, 4, reason: 'Play, More Info, Trailer, Add');
        expect(tops.toSet().length, 1, reason: 'one row, not two');
        expect(tester.takeException(), isNull);

        final titleTop = tester.getTopLeft(find.text('The Odyssey')).dy;
        tester
            .widget<TrailerPreviewGate>(find.byType(TrailerPreviewGate))
            .onPreviewUp!(true);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 700));

        expect(find.byType(TrailerMuteButton), findsOneWidget);
        final withMute = rowTops();
        expect(withMute.length, 5);
        expect(withMute.toSet().length, 1, reason: 'Mute joins the same row');
        expect(
          tester.getTopLeft(find.text('The Odyssey')).dy,
          titleTop,
          reason: 'Mute appearing must not push the block up',
        );
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('spotlight', () {
    tearDown(() => DeviceProfile.debugSetTelevision(value: false));

    testWidgets(
      'spotlight centres the title and the action row and folds the poster',
      (tester) async {
        await _pumpWide(
          tester,
          movie: _movie(poster: _posterUrl, trailerKey: 'abc123'),
          bandHeight: 712,
          viewHeight: 720,
          spotlight: true,
        );

        expect(tester.getSize(find.byKey(_card)).width, 0);
        expect(
          tester.getCenter(find.text('The Odyssey')).dx,
          closeTo(640, 1),
          reason: 'the title sits on the band centre line',
        );
        expect(tester.getCenter(find.byType(Wrap)).dx, closeTo(640, 1));
        expect(
          tester.getCenter(find.byType(HeroMetaLine)).dx,
          closeTo(640, 1),
          reason: 'the metadata line is centred with the block',
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('leaving spotlight returns the poster and left alignment', (
      tester,
    ) async {
      await _pumpWide(
        tester,
        movie: _movie(poster: _posterUrl),
        bandHeight: 712,
        viewHeight: 720,
        spotlight: true,
      );
      expect(tester.getSize(find.byKey(_card)).width, 0);

      await _pumpWide(
        tester,
        movie: _movie(poster: _posterUrl),
        bandHeight: 648,
        viewHeight: 720,
      );
      final card = tester.getRect(find.byKey(_card));
      expect(card.width, greaterThan(32));
      expect(tester.getTopLeft(find.text('The Odyssey')).dx, closeTo(card.right, 0.5));
      expect(tester.getTopLeft(find.byType(Wrap)).dx, closeTo(card.right, 0.5));
      expect(tester.takeException(), isNull);
    });

    testWidgets('the block glides to the centre over the hero morph', (
      tester,
    ) async {
      await _pumpWide(
        tester,
        movie: _movie(),
        bandHeight: 648,
        viewHeight: 720,
        reducedMotion: false,
      );
      expect(tester.getTopLeft(find.text('The Odyssey')).dx, 48);

      await _pumpWide(
        tester,
        movie: _movie(),
        bandHeight: 712,
        viewHeight: 720,
        spotlight: true,
        reducedMotion: false,
      );
      await tester.pump(const Duration(milliseconds: 300));
      final mid = tester.getCenter(find.text('The Odyssey')).dx;
      final leftCentre = 48 + tester.getSize(find.text('The Odyssey')).width / 2;
      expect(mid, greaterThan(leftCentre + 1), reason: 'moving, not parked');
      expect(mid, lessThan(639), reason: 'gliding, not jumped');

      await tester.pump(const Duration(milliseconds: 600));
      expect(tester.getCenter(find.text('The Odyssey')).dx, closeTo(640, 1));
      expect(tester.takeException(), isNull);
    });

    for (final spot in [false, true]) {
      testWidgets(
        'no overflow at 1280x720 ${spot ? 'in spotlight' : 'beside the poster'}',
        (tester) async {
          await _pumpWide(
            tester,
            movie: _movie(
              name: 'The Extraordinarily Long and Winding Title of a Film '
                  'Nobody Can Fit On One Line',
              poster: _posterUrl,
              trailerKey: 'abc123',
            ),
            detail: MovieDetail(
              id: 'film-1',
              type: 'movie',
              name: 'x',
              year: '2024',
              runtime: '2h 47m',
              imdbRating: '8.0',
              genres: const ['Science Fiction', 'Adventure', 'Thriller'],
              description: 'A very long synopsis. ' * 20,
            ),
            bandHeight: spot ? 712 : 648,
            viewHeight: 720,
            spotlight: spot,
          );
          tester
              .widget<TrailerPreviewGate>(find.byType(TrailerPreviewGate))
              .onPreviewUp!(true);
          await tester.pump();
          expect(tester.takeException(), isNull);
          final rows = {
            for (final e in find.byType(PillButton).evaluate())
              tester.getTopLeft(find.byElementPredicate((x) => x == e)).dy,
          };
          expect(rows.length, 1, reason: 'the action row stays one row');
        },
      );
    }

    testWidgets('television and phone ignore spotlight true', (tester) async {
      Future<(Offset, double)> layout({
        required bool spotlight,
        required double width,
        required double height,
        required double band,
      }) async {
        await _pumpWide(
          tester,
          movie: _movie(poster: _posterUrl),
          width: width,
          viewHeight: height,
          bandHeight: band,
          spotlight: spotlight,
        );
        final card = find.byKey(_card);
        return (
          tester.getTopLeft(find.text('The Odyssey')),
          card.evaluate().isEmpty ? -1.0 : tester.getSize(card).width,
        );
      }

      DeviceProfile.debugSetTelevision(value: true);
      final tvOff = await layout(
        spotlight: false,
        width: 960,
        height: 540,
        band: 400,
      );
      final tvOn = await layout(
        spotlight: true,
        width: 960,
        height: 540,
        band: 400,
      );
      expect(tvOn, tvOff, reason: 'a television keeps its Stage 1 layout');
      expect(tvOn.$1.dx, greaterThan(48), reason: 'poster still beside it');

      DeviceProfile.debugSetTelevision(value: false);
      final phoneOff = await layout(
        spotlight: false,
        width: 390,
        height: 844,
        band: 520,
      );
      final phoneOn = await layout(
        spotlight: true,
        width: 390,
        height: 844,
        band: 520,
      );
      expect(phoneOn, phoneOff, reason: 'a phone keeps its normal hero');
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('the metadata renders as one line', (tester) async {
    await _pumpSlide(tester, movie: _movie(), detail: _detail());

    final meta = tester.widget<Text>(find.textContaining('Action'));
    expect(
      meta.data,
      'Action · Adventure · Thriller · 2024 · 1h 47m',
      reason:
          'the four genres are capped at three at the call site, then the '
          'year and the runtime join the same string',
    );
    expect(
      tester.widget<Text>(find.textContaining('2024')),
      same(meta),
      reason:
          'the year is a term inside the genre Text, not a widget beside it',
    );
    expect(
      find.text('2024'),
      findsNothing,
      reason:
          'a bare year Text would be a second line, which the band cannot '
          'afford',
    );
  });

  testWidgets('the rating is drawn as the leading badge', (tester) async {
    await _pumpSlide(tester, movie: _movie(), detail: _detail());

    expect(find.text('8.0'), findsOneWidget);
    expect(find.byIcon(Icons.star_rounded), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('8.0')).dx,
      lessThan(tester.getTopLeft(find.textContaining('Action')).dx),
      reason: 'the score leads the line; inside it, `8.0` would read as a year',
    );
  });

  testWidgets('without a rating the line carries no badge', (tester) async {
    await _pumpSlide(
      tester,
      movie: _movie(),
      detail: _detail(imdbRating: null),
    );

    expect(find.byIcon(Icons.star_rounded), findsNothing);
    expect(find.text('8.0'), findsNothing);
    expect(find.textContaining('Action'), findsOneWidget);
  });

  testWidgets('blank terms are dropped rather than doubling interpuncts', (
    tester,
  ) async {
    await _pumpSlide(
      tester,
      movie: _movie(year: '   '),
      detail: _detail(
        genres: const ['', 'Action', '   ', 'Adventure'],
        year: '   ',
        runtime: null,
        imdbRating: null,
      ),
    );

    expect(find.text('Action · Adventure'), findsOneWidget);
    expect(find.textContaining(' ·  · '), findsNothing);
  });

  testWidgets('a title with no metadata at all draws no blank line', (
    tester,
  ) async {
    await _pumpSlide(
      tester,
      movie: _movie(year: null),
      detail: _detail(
        genres: const [],
        year: null,
        runtime: null,
        imdbRating: null,
      ),
    );

    expect(find.textContaining(' · '), findsNothing);
    expect(find.byIcon(Icons.star_rounded), findsNothing);
  });

  testWidgets('a long title does not overflow a narrow band', (tester) async {
    const title =
        'The Extraordinarily Long and Winding Title of a Film Nobody Can Fit';
    await _pumpSlide(
      tester,
      movie: _movie(name: title),
      detail: _detail(),
      width: 320,
      height: 236,
    );

    expect(tester.takeException(), isNull);
    expect(find.text(title), findsOneWidget);
  });

  testWidgets('a movie with no wide artwork and no poster still builds', (
    tester,
  ) async {
    await _pumpSlide(tester, movie: _movie());

    expect(tester.takeException(), isNull);
    expect(
      find.byType(Image),
      findsNothing,
      reason: 'there is no image to build, and none is invented',
    );
    expect(find.text('The Odyssey'), findsOneWidget);
    expect(find.text('Film'), findsOneWidget);
  });

  group('add to My List', () {
    tearDown(() => MyListService.items.value = []);

    testWidgets(
      'the add button toggles the title in My List and flips its icon',
      (tester) async {
        await _pumpSlide(tester, movie: _movie());

        expect(find.byTooltip('Add to My List'), findsOneWidget);
        expect(find.byIcon(Icons.add_rounded), findsOneWidget);
        expect(MyListService.items.value, isEmpty);

        await tester.tap(find.byTooltip('Add to My List'));
        await tester.pump();

        expect(MyListService.items.value.single.title, 'The Odyssey');
        expect(find.byTooltip('Remove from My List'), findsOneWidget);
        expect(find.byIcon(Icons.check_rounded), findsOneWidget);
        expect(find.byIcon(Icons.add_rounded), findsNothing);

        await tester.tap(find.byTooltip('Remove from My List'));
        await tester.pump();

        expect(MyListService.items.value, isEmpty);
        expect(find.byIcon(Icons.add_rounded), findsOneWidget);
      },
    );

    testWidgets('the icon-only pill is announced once, by its label', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await _pumpSlide(tester, movie: _movie());

      final add = find.bySemanticsLabel('Add to My List');
      expect(add, findsOneWidget);
      expect(
        tester.getSemantics(add).tooltip,
        isEmpty,
        reason: 'the tooltip would repeat the label to a screen reader',
      );
      handle.dispose();
    });

    testWidgets('it is hidden with the rest of the row while actionsYielded', (
      tester,
    ) async {
      await _pumpSlide(tester, movie: _movie(), actionsYielded: true);

      final fades = tester
          .widgetList<AnimatedOpacity>(
            find.ancestor(
              of: find.byTooltip('Add to My List'),
              matching: find.byType(AnimatedOpacity),
            ),
          )
          .where((f) => f.child is Wrap);
      expect(fades.single.opacity, 0.0);
      expect(
        find.byTooltip('Add to My List'),
        findsOneWidget,
        reason: 'faded, not removed: it stays in the traversal graph',
      );
    });
  });

  group('Play', () {
    Future<List<Route<dynamic>>> pressAndPush(
      WidgetTester tester,
      String label, {
      required Movie movie,
      MovieDetail? detail,
    }) async {
      final pushed = <Route<dynamic>>[];
      await tester.pumpWidget(
        MaterialApp(
          navigatorObservers: [_PushLog(pushed)],
          home: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: Scaffold(
                body: SizedBox(
                  width: 800,
                  height: 400,
                  child: HeroSlide(
                    movie: movie,
                    detail: detail,
                    screenWidth: 800,
                    bandHeight: 400,
                    actionsYielded: false,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      pushed.clear();
      await tester.tap(find.text(label));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      return pushed;
    }

    testWidgets('with quick play on pushes WatchScreen(quickPlay) for a movie', (
      tester,
    ) async {
      final pushed = await pressAndPush(
        tester,
        'Play',
        movie: _movie(),
        detail: _detail(),
      );
      expect(pushed.single, isA<CinematicSlideRoute>());
      final watch = tester.widget<WatchScreen>(find.byType(WatchScreen));
      expect(watch.quickPlay, isTrue);
      expect(watch.type, 'movie');
    });

    testWidgets('for a series opens DetailsPage', (tester) async {
      final series = Movie(
        id: 'tt1',
        name: 'Show',
        type: 'series',
        addonBaseUrl: 'https://catalog.example',
      );
      final pushed = await pressAndPush(
        tester,
        'Play',
        movie: series,
        detail: MovieDetail(id: 'tt1', type: 'series', name: 'Show'),
      );
      expect(pushed.single, isNot(isA<CinematicSlideRoute>()));
      expect(find.byType(WatchScreen), findsNothing);
    });

    testWidgets('before the detail has loaded opens DetailsPage', (
      tester,
    ) async {
      final pushed = await pressAndPush(tester, 'Play', movie: _movie());
      expect(pushed.single, isNot(isA<CinematicSlideRoute>()));
      expect(find.byType(WatchScreen), findsNothing);
    });

    testWidgets('with quick play off keeps the details path', (tester) async {
      QuickPlaySettings.enabled.value = false;
      final pushed = await pressAndPush(
        tester,
        'Play',
        movie: _movie(),
        detail: _detail(),
      );
      expect(pushed.single, isNot(isA<CinematicSlideRoute>()));
      expect(find.byType(WatchScreen), findsNothing);
    });

    testWidgets('More Info always opens details', (tester) async {
      final pushed = await pressAndPush(
        tester,
        'More Info',
        movie: _movie(),
        detail: _detail(),
      );
      expect(pushed.single, isNot(isA<CinematicSlideRoute>()));
      expect(find.byType(WatchScreen), findsNothing);
    });
  });
}

class _PushLog extends NavigatorObserver {
  _PushLog(this.pushed);
  final List<Route<dynamic>> pushed;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      pushed.add(route);
}
