/// The Sources and Episodes panes hosted in the side panel: the real panel,
/// the real panes, real key events. Sources are handed a cached list so no
/// scrape runs; titles state a bitrate so no badge probes the network.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zplay/dpad/dpad_host.dart';
import 'package:zplay/dpad/input_mode_tracker.dart';
import 'package:zplay/l10n/generated/app_localizations.dart';
import 'package:zplay/models/movie/movie_detail.dart';
import 'package:zplay/models/movie/video.dart';
import 'package:zplay/models/stream/stream_model.dart';
import 'package:zplay/widgets/player/player_episodes_panel.dart';
import 'package:zplay/widgets/player/player_panel.dart';
import 'package:zplay/widgets/player/player_panel_controller.dart';
import 'package:zplay/widgets/player/player_panel_kit.dart';
import 'package:zplay/widgets/player/player_sources_panel.dart';

import '../dpad/support/focus_probe.dart';

StreamSource _src(int i) => StreamSource(
  name: 'Provider $i',
  title: 'Source $i 1080p 8.5 Mb/s',
  url: 'https://cdn.example.test/$i.m3u8',
  addonName: 'Addon',
);

List<Video> _videos({int seasons = 1, int perSeason = 6}) => [
  for (var s = 1; s <= seasons; s++)
    for (var e = 1; e <= perSeason; e++)
      Video(id: 'tt1:$s:$e', title: 'S${s}E$e title', season: s, episode: e),
];

class _Rig {
  _Rig({
    List<Video>? videos,
    Video? current,
    this.sourceCount = 4,
    this.errorMessage,
    this.showBack = true,
  }) : videos = videos ?? _videos(),
       current = current ?? (videos ?? _videos()).first;

  final List<Video> videos;
  final Video current;
  final int sourceCount;
  final String? errorMessage;
  final bool showBack;
  final controller = PlayerPanelController();
  final opener = FocusNode(debugLabel: 'opener');
  final played = <(StreamSource, Video)>[];
  final chosen = <Video>[];
  int loaded = 0;
  int backs = 0;

  late final List<StreamSource> cache = [
    for (var i = 0; i < sourceCount; i++) _src(i),
  ];

  void dispose() {
    controller.dispose();
    opener.dispose();
  }

  Widget pane(BuildContext context, PlayerPanelTab tab) => switch (tab) {
    PlayerPanelTab.sources => PlayerSourcesPanel(
      hosted: true,
      episode: current,
      detail: MovieDetail(id: 'tt1', type: 'tv', name: 'Show', year: '2008'),
      currentAddonName: 'Addon',
      errorMessage: errorMessage,
      cachedSources: cache,
      onSourcesLoaded: (_) => loaded++,
      onPlaySource: (s, v) => played.add((s, v)),
      onBackToEpisodes: () => backs++,
      showBackToEpisodes: showBack,
      onClose: () {},
    ),
    PlayerPanelTab.episodes => PlayerEpisodesPanel(
      hosted: true,
      videos: videos,
      currentEpisode: current,
      initialSeason: controller.episodesSeason,
      onSeasonChanged: (s) => controller.episodesSeason = s,
      onEpisodeSelected: chosen.add,
      onClose: () {},
    ),
    _ => ListView(
      children: [PanelRow(label: '${tab.name}-row', onTap: () {})],
    ),
  };

  Widget get home => Scaffold(
    body: Stack(
      fit: StackFit.expand,
      children: [
        Align(
          alignment: Alignment.topLeft,
          child: _Opener(node: opener),
        ),
        PlayerPanel(
          controller: controller,
          tabs: const {
            PlayerPanelTab.speed,
            PlayerPanelTab.sources,
            PlayerPanelTab.episodes,
          },
          heading: 'Show',
          paneBuilder: pane,
          onClose: controller.close,
        ),
      ],
    ),
  );
}

class _Opener extends StatelessWidget {
  const _Opener({required this.node});
  final FocusNode node;

  @override
  Widget build(BuildContext context) => Focus(
    focusNode: node,
    child: const SizedBox(width: 40, height: 40),
  );
}

Future<void> _pump(
  WidgetTester tester,
  _Rig rig, {
  Size size = const Size(960, 540),
  double textScale = 1,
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
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: dpadBuilder(key)(context, child),
        ),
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
  await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
  await tester.pump(const Duration(milliseconds: 400));
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 400));
}

Future<void> _open(WidgetTester tester, _Rig rig, PlayerPanelTab tab) async {
  rig.opener.requestFocus();
  await tester.pump();
  rig.controller.open(tab);
  await _settle(tester);
}

Future<void> _select(WidgetTester tester, _Rig rig, PlayerPanelTab tab) async {
  rig.controller.select(tab);
  await _settle(tester);
}

Future<void> _key(WidgetTester tester, LogicalKeyboardKey k) async {
  await tester.sendKeyEvent(k);
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 400));
}

/// Every Text inside whatever holds primary focus.
String _focusedText() {
  final out = <String>[];
  void visit(Element e) {
    final w = e.widget;
    if (w is Text && w.data != null) out.add(w.data!);
    e.visitChildElements(visit);
  }

  FocusManager.instance.primaryFocus?.context?.visitChildElements(visit);
  return out.join('|');
}

Rect _panelRect(WidgetTester tester) =>
    tester.getRect(find.byKey(const ValueKey('player-panel')));

void _expectInside(WidgetTester tester, Finder f) {
  final panel = _panelRect(tester);
  final r = tester.getRect(f);
  expect(r.top, greaterThanOrEqualTo(panel.top - 0.5));
  expect(r.bottom, lessThanOrEqualTo(panel.bottom + 0.5));
}

void main() {
  testWidgets('a stalled open shows the error message and the cached sources', (
    tester,
  ) async {
    final rig = _Rig(errorMessage: 'The stream stalled');
    addTearDown(rig.dispose);
    await _pump(tester, rig);
    await _open(tester, rig, PlayerPanelTab.sources);
    expect(find.text('The stream stalled'), findsOneWidget);
    expect(find.text('Source 0 1080p 8.5 Mb/s'), findsOneWidget);
    expect(find.text('Source 1 1080p 8.5 Mb/s'), findsOneWidget);
    expect(find.text('Searching every provider…'), findsNothing);
    expect(rig.loaded, 0);
  });

  testWidgets('picking a source calls onPlaySource with the source and the '
      'episode', (tester) async {
    final rig = _Rig();
    addTearDown(rig.dispose);
    await _pump(tester, rig);
    await _open(tester, rig, PlayerPanelTab.sources);
    await tester.tap(find.text('Source 2 1080p 8.5 Mb/s'));
    await tester.pump();
    expect(rig.played.single.$1, same(rig.cache[2]));
    expect(rig.played.single.$2, same(rig.current));
  });

  testWidgets('leaving and returning to Sources does not refetch when '
      'cachedSources is set', (tester) async {
    final rig = _Rig();
    addTearDown(rig.dispose);
    await _pump(tester, rig);
    await _open(tester, rig, PlayerPanelTab.sources);
    // Walk away along the strip, as a remote does, and come back.
    for (var i = 0; i < 4 && _focusedText() != 'Sources'; i++) {
      await _key(tester, LogicalKeyboardKey.arrowUp);
    }
    await _key(tester, LogicalKeyboardKey.arrowLeft);
    expect(rig.controller.tab, PlayerPanelTab.speed);
    expect(find.text('speed-row'), findsOneWidget);
    expect(find.text('Source 0 1080p 8.5 Mb/s'), findsNothing);
    await _key(tester, LogicalKeyboardKey.arrowRight);
    expect(rig.controller.tab, PlayerPanelTab.sources);
    expect(find.text('Source 0 1080p 8.5 Mb/s'), findsOneWidget);
    expect(find.text('Searching every provider…'), findsNothing);
    expect(find.text('Scraping additional sources...'), findsNothing);
    expect(rig.loaded, 0);
  });

  testWidgets('Back to episodes is shown only when showBackToEpisodes and '
      'calls onBackToEpisodes', (tester) async {
    final movie = _Rig(showBack: false);
    addTearDown(movie.dispose);
    await _pump(tester, movie);
    await _open(tester, movie, PlayerPanelTab.sources);
    expect(find.text('Back to episodes'), findsNothing);

    final series = _Rig();
    addTearDown(series.dispose);
    await _pump(tester, series);
    await _open(tester, series, PlayerPanelTab.sources);
    expect(find.text('Back to episodes'), findsOneWidget);
    await tester.tap(find.text('Back to episodes'));
    await tester.pump();
    expect(series.backs, 1);
  });

  testWidgets('Episodes keeps its season when revisited', (tester) async {
    final rig = _Rig(videos: _videos(seasons: 3, perSeason: 3));
    addTearDown(rig.dispose);
    await _pump(tester, rig);
    await _open(tester, rig, PlayerPanelTab.episodes);
    expect(find.text('S1E1 title'), findsOneWidget);
    await tester.tap(find.text('Season 2'));
    await _settle(tester);
    expect(rig.controller.episodesSeason, 2);
    expect(find.text('S2E1 title'), findsOneWidget);
    await _select(tester, rig, PlayerPanelTab.sources);
    await _select(tester, rig, PlayerPanelTab.episodes);
    expect(find.text('S2E1 title'), findsOneWidget);
    expect(find.text('S1E1 title'), findsNothing);
  });

  testWidgets('choosing an episode calls onEpisodeSelected', (tester) async {
    final rig = _Rig();
    addTearDown(rig.dispose);
    await _pump(tester, rig);
    await _open(tester, rig, PlayerPanelTab.episodes);
    // First press selects and expands the card, the second chooses it.
    await tester.tap(find.text('S1E3 title'));
    await tester.pump();
    expect(rig.chosen, isEmpty);
    await tester.tap(find.text('S1E3 title'));
    await tester.pump();
    expect(rig.chosen.single.id, 'tt1:1:3');
  });

  testWidgets('the current episode is focused and scrolled into view on open', (
    tester,
  ) async {
    final videos = _videos(perSeason: 30);
    final rig = _Rig(videos: videos, current: videos[24]);
    addTearDown(rig.dispose);
    await _pump(tester, rig);
    await _open(tester, rig, PlayerPanelTab.episodes);
    expect(_focusedText(), contains('S1E25 title'));
    _expectInside(tester, find.text('S1E25 title'));
  });

  for (final size in const [Size(960, 540), Size(360, 640)]) {
    final tag = '${size.width.toInt()}x${size.height.toInt()}';
    testWidgets('walking Down from the tab strip reaches the last source and '
        'the last episode at $tag', (tester) async {
      final rig = _Rig(
        videos: _videos(seasons: 2, perSeason: 12),
        sourceCount: 14,
      );
      addTearDown(rig.dispose);
      await _pump(tester, rig, size: size);
      await _open(tester, rig, PlayerPanelTab.sources);
      // Arriving lands on the first source; Up climbs to the strip.
      expect(_focusedText(), contains('Source 0 1080p'));
      for (var i = 0; i < 4; i++) {
        await _key(tester, LogicalKeyboardKey.arrowUp);
        if (_focusedText() == 'Sources') break;
      }
      expect(_focusedText(), 'Sources');
      for (var i = 0; i < 30; i++) {
        await _key(tester, LogicalKeyboardKey.arrowDown);
        if (_focusedText().contains('Source 13 ')) break;
      }
      expect(_focusedText(), contains('Source 13 1080p'));
      _expectInside(tester, find.text('Source 13 1080p 8.5 Mb/s'));

      // Back up to the strip, then across to Episodes; the ring stays on the strip.
      for (var i = 0; i < 30; i++) {
        await _key(tester, LogicalKeyboardKey.arrowUp);
        if (_focusedText() == 'Sources') break;
      }
      expect(_focusedText(), 'Sources');
      await _key(tester, LogicalKeyboardKey.arrowRight);
      expect(rig.controller.tab, PlayerPanelTab.episodes);
      expect(_focusedText(), 'Episodes');
      for (var i = 0; i < 40; i++) {
        await _key(tester, LogicalKeyboardKey.arrowDown);
        if (_focusedText().contains('S1E12 title')) break;
      }
      expect(_focusedText(), contains('S1E12 title'));
      _expectInside(tester, find.text('S1E12 title'));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a hosted pane has no scrim and no Close button', (tester) async {
    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final rig = _Rig(videos: _videos(seasons: 2));
    addTearDown(rig.dispose);
    for (final tab in [PlayerPanelTab.sources, PlayerPanelTab.episodes]) {
      await tester.pumpWidget(
        dpadHost(
          Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 400,
                height: 500,
                child: Builder(builder: (c) => rig.pane(c, tab)),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byTooltip('Close'), findsNothing, reason: tab.name);
      expect(find.byType(BackdropFilter), findsNothing, reason: tab.name);
      expect(
        tester.getSize(
          find.byType(
            tab == PlayerPanelTab.sources
                ? PlayerSourcesPanel
                : PlayerEpisodesPanel,
          ),
        ),
        const Size(400, 500),
        reason: '${tab.name} fills the box it is given, no wider',
      );
    }
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('no overflow at 200 percent text', (tester) async {
    final rig = _Rig(
      videos: [
        for (final v in _videos(seasons: 3, perSeason: 4))
          Video(
            id: v.id,
            title: v.title,
            season: v.season,
            episode: v.episode,
            released: '2008-01-20',
            overview: 'A long overview of what happens in this episode.',
          ),
      ],
      errorMessage: 'The stream stalled and a long message explains why',
    );
    addTearDown(rig.dispose);
    for (final size in const [Size(360, 640), Size(960, 540)]) {
      await _pump(tester, rig, size: size, textScale: 2);
      await _open(tester, rig, PlayerPanelTab.sources);
      expect(tester.takeException(), isNull);
      await _select(tester, rig, PlayerPanelTab.episodes);
      expect(tester.takeException(), isNull);
      rig.controller.close();
      await _settle(tester);
    }
  });
}
