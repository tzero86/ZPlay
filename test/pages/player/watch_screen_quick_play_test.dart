/// Quick play on the sources screen: the best live source opens by itself, and
/// the list is one press away the whole time.
///
/// The screen is driven whole on the television canvas, with the sources the
/// episode carries itself, so nothing here reaches an addon. Probes go through
/// `WatchScreen.debugBestSourceProbeForTesting` and the player route through
/// `WatchScreen.debugPlayerBuilderForTesting`, which is handed the source it
/// would have played and the alternatives behind it.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zplay/models/movie/movie_detail.dart';
import 'package:zplay/models/movie/video.dart';
import 'package:zplay/models/stream/stream_model.dart';
import 'package:zplay/pages/player/watch_screen.dart';
import 'package:zplay/services/theme/glass_settings.dart';

import '../../support/tv_nav_harness.dart';

StreamSource _http(String quality, String tag) => StreamSource(
  name: 'Source $tag',
  title: 'A Film $quality $tag 4.2 Mb/s',
  url: 'https://cdn.example.test/$tag.m3u8',
  addonName: 'Torrentio',
);

/// Three direct links, best first: 2160p, 1080p, 720p.
StreamSource _torrent(String quality, String tag) => StreamSource(
  name: 'Torrent $tag',
  title: 'A Film $quality $tag 4.2 Mb/s',
  infoHash: tag * 40,
  addonName: 'Torrentio',
);

List<StreamSource> _three() => <StreamSource>[
  _http('2160p', 'a'),
  _http('1080p', 'b'),
  _http('720p', 'c'),
];

const String _finding = 'Finding the best source…';

void main() {
  late bool glassWasEnabled;
  late List<StreamSource> probed;
  StreamSource? opened;
  List<StreamSource>? openedAlternatives;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    glassWasEnabled = GlassSettings.enabled.value;
    GlassSettings.enabled.value = false;
    probed = <StreamSource>[];
    opened = null;
    openedAlternatives = null;
    // No addon scrape: the episode's own streams are the whole list.
    WatchScreen.debugStreamsForTesting = () => const Stream<StreamSource>.empty();
    WatchScreen.debugPlayerBuilderForTesting = (source, alternatives) {
      opened = source;
      openedAlternatives = alternatives;
      return Scaffold(body: Center(child: Text('player:${source.title}')));
    };
  });

  tearDown(() {
    GlassSettings.enabled.value = glassWasEnabled;
    WatchScreen.debugPlayerBuilderForTesting = null;
    WatchScreen.debugBestSourceProbeForTesting = null;
    WatchScreen.debugStreamsForTesting = null;
  });

  /// Probes answer from [alive]; every call is recorded in [probed].
  void probeWith(bool Function(StreamSource s) alive) {
    WatchScreen.debugBestSourceProbeForTesting = (s) async {
      probed.add(s);
      return alive(s);
    };
  }

  /// Pumps a home page and pushes the sources screen over it, so Back has a
  /// page to pop to and a test can tell "stayed" from "popped".
  Future<void> pumpQuickPlay(
    WidgetTester tester, {
    required List<StreamSource> sources,
    bool quickPlay = true,
    String type = 'movie',
    String name = 'A Film',
    int? season,
    int? episode,
  }) async {
    final bool series = type == 'series';
    await pumpTelevision(tester, const Center(child: Text('home page')));
    final NavigatorState navigator = Navigator.of(
      tester.element(find.text('home page')),
    );
    unawaited(
      navigator.push(
        MaterialPageRoute<void>(
          builder: (_) => WatchScreen(
            detail: MovieDetail(
              id: 'tt0000002',
              type: type,
              name: name,
              year: '2026',
            ),
            selectedEpisode: Video(
              id: series ? 'tt0000002:1:1' : 'tt0000002',
              title: name,
              season: season,
              episode: episode,
              streams: sources,
            ),
            type: type,
            quickPlay: quickPlay,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  /// Long enough for the search to start whichever way loading ends, and for
  /// the player route to settle.
  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 500));
    }
  }

  testWidgets('quick play opens the first live source in rank order', (
    tester,
  ) async {
    final List<StreamSource> sources = _three();
    probeWith((s) => !identical(s, sources[0]));
    await pumpQuickPlay(tester, sources: sources);
    await settle(tester);

    expect(opened, same(sources[1]), reason: 'the first one that answered');
    expect(find.text('player:${sources[1].title}'), findsOneWidget);
    expect(
      openedAlternatives,
      contains(same(sources[2])),
      reason: 'the ranked remainder travels with it',
    );
    expect(openedAlternatives, isNot(contains(same(sources[1]))));
  });

  testWidgets('no live source dismisses the overlay and leaves the list', (
    tester,
  ) async {
    final List<StreamSource> sources = _three();
    probeWith((_) => false);
    await pumpQuickPlay(tester, sources: sources);
    await settle(tester);

    expect(opened, isNull, reason: 'nothing answered, so nothing opens');
    expect(find.text(_finding), findsNothing, reason: 'no spinner forever');
    expect(find.text('Source a'), findsOneWidget, reason: 'the list is there');
    expect(
      find.text("Couldn't find a working source automatically"),
      findsOneWidget,
      reason: 'the viewer is told nothing passed, without a snackbar',
    );
    expect(probed, isNotEmpty, reason: 'precondition: a search ran');
  });

  testWidgets('series quick play opens the first live episode source', (
    tester,
  ) async {
    final List<StreamSource> sources = _three();
    probeWith((_) => true);
    await pumpQuickPlay(
      tester,
      sources: sources,
      type: 'series',
      name: 'A Show',
      season: 1,
      episode: 1,
    );
    await settle(tester);

    expect(opened, same(sources[0]), reason: 'the first live episode source');
    expect(find.text('player:${sources[0].title}'), findsOneWidget);
    expect(
      find.text("Couldn't find a working source automatically"),
      findsNothing,
    );
  });

  testWidgets('Choose source cancels the search and a late probe result '
      'opens nothing', (tester) async {
    final List<StreamSource> sources = _three();
    final Completer<bool> gate = Completer<bool>();
    WatchScreen.debugBestSourceProbeForTesting = (s) {
      probed.add(s);
      return gate.future;
    };
    await pumpQuickPlay(tester, sources: sources);
    await settle(tester);
    expect(find.text(_finding), findsOneWidget, reason: 'searching');

    // The remote starts on Choose source, so the centre button runs it.
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text(_finding), findsNothing);
    expect(find.text('Source a'), findsOneWidget);

    gate.complete(true);
    await settle(tester);
    expect(opened, isNull, reason: 'the late answer is discarded');
  });

  testWidgets('Back during the search shows the list and does not pop the '
      'page', (tester) async {
    final List<StreamSource> sources = _three();
    final Completer<bool> gate = Completer<bool>();
    WatchScreen.debugBestSourceProbeForTesting = (s) {
      probed.add(s);
      return gate.future;
    };
    await pumpQuickPlay(tester, sources: sources);
    await settle(tester);
    expect(find.text(_finding), findsOneWidget, reason: 'searching');

    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(WatchScreen), findsOneWidget, reason: 'not popped');
    expect(find.text(_finding), findsNothing);
    expect(find.text('Source a'), findsOneWidget);

    gate.complete(true);
    await settle(tester);
    expect(opened, isNull, reason: 'the late answer is discarded');

    // The search is over, so Back is the page's again.
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(find.byType(WatchScreen), findsNothing);
  });

  testWidgets('externalUrl sources are never auto-opened', (tester) async {
    final List<StreamSource> sources = <StreamSource>[
      StreamSource(
        name: 'Elsewhere',
        title: 'A Film 2160p elsewhere 4.2 Mb/s',
        externalUrl: 'https://example.test/watch',
        addonName: 'Torrentio',
      ),
      StreamSource(
        name: 'Stremio link',
        title: 'A Film 2160p stremio 4.2 Mb/s',
        externalUrl: 'stremio:///detail/movie/tt0000002',
        addonName: 'Torrentio',
      ),
      _http('720p', 'c'),
    ];
    probeWith((_) => true);
    await pumpQuickPlay(tester, sources: sources);
    await settle(tester);

    expect(probed.where((s) => s.externalUrl != null), isEmpty);
    expect(opened, same(sources[2]));
  });

  testWidgets('returning from the player shows the list and does not search '
      'again', (tester) async {
    final List<StreamSource> sources = _three();
    probeWith((_) => true);
    await pumpQuickPlay(tester, sources: sources);
    await settle(tester);
    expect(opened, same(sources[0]));
    final int probesBefore = probed.length;

    await tester.binding.handlePopRoute();
    opened = null;
    await settle(tester);
    await settle(tester);

    expect(find.byType(WatchScreen), findsOneWidget);
    expect(find.text('Source a'), findsOneWidget);
    expect(find.text(_finding), findsNothing);
    expect(probed.length, probesBefore, reason: 'no second search');
    expect(opened, isNull, reason: 'and no second player');
  });

  testWidgets('quickPlay false never searches', (tester) async {
    final List<StreamSource> sources = _three();
    probeWith((_) => true);
    await pumpQuickPlay(tester, sources: sources, quickPlay: false);
    await settle(tester);

    expect(probed, isEmpty);
    expect(opened, isNull);
    expect(find.text(_finding), findsNothing);
    expect(find.text('Source a'), findsOneWidget);
  });

  testWidgets('a stremio: url is never auto-opened', (tester) async {
    final List<StreamSource> sources = <StreamSource>[
      StreamSource(
        name: 'Stremio url',
        title: 'A Film 2160p stremiourl 4.2 Mb/s',
        url: 'stremio:///detail/movie/tt0000002',
        addonName: 'Torrentio',
      ),
      _http('720p', 'c'),
    ];
    probeWith((_) => true);
    await pumpQuickPlay(tester, sources: sources);
    await settle(tester);

    expect(probed, everyElement(same(sources[1])));
    expect(opened, same(sources[1]));
  });

  testWidgets('a scrape that ends with no sources closes the overlay on the '
      'empty list', (tester) async {
    probeWith((_) => true);
    await pumpQuickPlay(tester, sources: const <StreamSource>[]);
    await settle(tester);

    expect(find.text(_finding), findsNothing, reason: 'no spinner forever');
    expect(find.text('0 sources found'), findsOneWidget);
    expect(probed, isEmpty);
    expect(opened, isNull);
  });

  testWidgets('torrents first and HTTP after the grace: the HTTP source opens, '
      'not the torrent', (tester) async {
    final StreamSource torrent = _torrent('2160p', 'a');
    final StreamSource http = _http('1080p', 'b');
    final StreamController<StreamSource> scrape =
        StreamController<StreamSource>();
    WatchScreen.debugStreamsForTesting = () => scrape.stream;
    probeWith((_) => true);
    await pumpQuickPlay(tester, sources: <StreamSource>[torrent]);

    // Well past the grace, and only the torrent is listed.
    for (int i = 0; i < 11; i++) {
      await tester.pump(const Duration(milliseconds: 500));
    }
    expect(opened, isNull, reason: 'an HTTP source may still be coming');
    expect(find.text(_finding), findsOneWidget);

    scrape.add(http);
    await settle(tester);
    expect(probed, <StreamSource>[http]);
    expect(opened, same(http));
    await scrape.close();
  });

  testWidgets('torrent-only once loading is done falls back to the torrent', (
    tester,
  ) async {
    final StreamSource torrent = _torrent('2160p', 'a');
    probeWith((_) => true);
    await pumpQuickPlay(tester, sources: <StreamSource>[torrent]);
    await settle(tester);

    expect(probed, isEmpty, reason: 'torrents are never probed');
    expect(opened, same(torrent));
  });
}
