/// The player screen's side-panel wiring, driven with real key events.
///
/// `PlayerScreen` cannot be pumped (it owns a media_kit `Player`), so the real
/// [PlayerTransport], [PlayerTopBar], [PlayerPanel] and panes are mounted in a
/// mirrored page skeleton: the `ExcludeFocus` gate on the HUD, the `PopScope`
/// that owns Back, the scrim, and `_togglePanel` / `_closePanel` /
/// `_closeOverlaysAndRefocus` copied from the screen. The return-focus choice
/// itself is the shared [firstFocusable].
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zplay/dpad/dpad_host.dart';
import 'package:zplay/dpad/dpad_traversal.dart';
import 'package:zplay/dpad/input_mode_tracker.dart';
import 'package:zplay/l10n/generated/app_localizations.dart';
import 'package:zplay/models/movie/movie_detail.dart';
import 'package:zplay/models/movie/video.dart';
import 'package:zplay/models/stream/stream_model.dart';
import 'package:zplay/models/subtitle/subtitle_model.dart';
import 'package:zplay/services/layout/form_factor.dart';
import 'package:zplay/widgets/common/focusable_card.dart';
import 'package:zplay/widgets/player/player_aspect_menu.dart';
import 'package:zplay/widgets/player/player_audio_menu.dart';
import 'package:zplay/widgets/player/player_episodes_panel.dart';
import 'package:zplay/widgets/player/player_panel.dart';
import 'package:zplay/widgets/player/player_panel_controller.dart';
import 'package:zplay/widgets/player/player_remote_keys.dart';
import 'package:zplay/widgets/player/player_sources_panel.dart';
import 'package:zplay/widgets/player/player_speed_menu.dart';
import 'package:zplay/widgets/player/player_sub_style_modal.dart';
import 'package:zplay/widgets/player/player_subtitle_menu.dart';
import 'package:zplay/widgets/player/player_top_bar.dart';
import 'package:zplay/widgets/player/player_transport.dart';
import 'package:zplay/widgets/player/sub_sync_bar.dart';

import '../dpad/support/focus_probe.dart';

final _screen = GlobalKey<_ScreenState>(debugLabel: 'Screen');

List<Video> _videos() => [
  for (var e = 1; e <= 4; e++)
    Video(id: 'tt1:1:$e', title: 'S1E$e title', season: 1, episode: e),
];

StreamSource _src(int i) => StreamSource(
  name: 'Provider $i',
  title: 'Source $i 1080p 8.5 Mb/s',
  url: 'https://cdn.example.test/$i.m3u8',
  addonName: 'Addon',
);

final _variant = SubtitleVariant(
  providerName: 'OpenSubtitles',
  language: 'English',
  title: 'English',
  downloadUrl: 'https://example.invalid/en.srt',
  format: 'srt',
);

/// The dock tools a remote opens the panel from, by tab.
const _dockTools = <PlayerPanelTab, String>{
  PlayerPanelTab.speed: 'Playback Speed',
  PlayerPanelTab.audio: 'Audio Tracks',
  PlayerPanelTab.subtitles: 'Subtitles',
  PlayerPanelTab.episodes: 'Episodes',
  PlayerPanelTab.picture: 'Aspect Ratio',
};

class _Screen extends StatefulWidget {
  const _Screen({super.key, this.loading = false, this.wireSpeedNode = true});

  final bool loading;
  final bool wireSpeedNode;

  @override
  State<_Screen> createState() => _ScreenState();
}

class _ScreenState extends State<_Screen> {
  final page = FocusNode(debugLabel: 'PlayerPage');
  final entry = FocusNode(debugLabel: 'PlayerHudEntry');
  final styleRow = FocusNode(debugLabel: 'StyleRow');
  final stallAction = FocusNode(debugLabel: 'StallAction');
  final tools = <PlayerPanelTab, FocusNode>{
    for (final t in _dockTools.keys) t: FocusNode(debugLabel: 'Tool.${t.name}'),
  };
  final panel = PlayerPanelController();
  final topBarKey = GlobalKey(debugLabel: 'TopBar');
  final transportKey = GlobalKey(debugLabel: 'Transport');
  final panelKey = GlobalKey(debugLabel: 'Panel');
  final styleKey = GlobalKey(debugLabel: 'Style');
  final syncKey = GlobalKey(debugLabel: 'Sync');
  final position = ValueNotifier(Duration.zero);
  final buffered = ValueNotifier<Duration?>(null);
  final videos = _videos();
  final cache = [for (var i = 0; i < 3; i++) _src(i)];

  late bool loading = widget.loading;
  bool showStyle = false;
  bool showSync = false;
  bool subtitlesOn = true;
  Video? sourcesEpisode;
  String? sourcesError;
  final played = <StreamSource>[];

  @override
  void initState() {
    super.initState();
    panel.addListener(_onPanel);
    page.skipTraversal = true;
    if (!loading) _focusHudEntry();
  }

  void _onPanel() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    panel.removeListener(_onPanel);
    panel.dispose();
    for (final n in [page, entry, styleRow, stallAction, ...tools.values]) {
      n.dispose();
    }
    position.dispose();
    buffered.dispose();
    super.dispose();
  }

  bool get overlayIsOpen => panel.isOpen || showStyle || showSync;

  void _focusHudEntry() {
    if (!FormFactorService.hasRemoteInput) return;
    Dpad.giveFocus(entry);
  }

  // `_PlayerScreenState._togglePanel`.
  void togglePanel(PlayerPanelTab tab, {FocusNode? opener}) {
    if (panel.tab == tab) {
      closePanel();
      return;
    }
    if (panel.isOpen) {
      panel.select(tab);
      return;
    }
    setState(() {
      showStyle = false;
      showSync = false;
    });
    panel.open(tab, opener: opener);
  }

  // `_PlayerScreenState._closePanel`.
  void closePanel() {
    final tab = panel.tab;
    if (tab == null) return;
    final opener = panel.takeOpener();
    panel.close();
    _restoreFocusAfterPanel(opener, tab);
  }

  void _restoreFocusAfterPanel(FocusNode? opener, PlayerPanelTab? tab) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || overlayIsOpen || !FormFactorService.hasRemoteInput) {
        return;
      }
      final target = firstFocusable([
        if (!identical(opener, page)) opener,
        tools[tab],
      ]);
      target == null ? _focusHudEntry() : Dpad.giveFocus(target);
    });
  }

  // `_PlayerScreenState._closeOverlaysAndRefocus`: one level per press.
  void closeOverlaysAndRefocus() {
    if (showStyle) {
      setState(() => showStyle = false);
      return;
    }
    if (showSync) {
      setState(() => showSync = false);
      _restoreFocusAfterPanel(null, PlayerPanelTab.subtitles);
      return;
    }
    closePanel();
  }

  // The stall overlay's "Find another source".
  void openSourcesFromStall() {
    setState(() {
      loading = false;
      sourcesEpisode = videos.first;
      sourcesError = 'This stream is not responding';
    });
    panel.open(PlayerPanelTab.sources, opener: entry);
  }

  Set<PlayerPanelTab> get tabs => loading
      ? const {PlayerPanelTab.sources}
      : {
          PlayerPanelTab.speed,
          PlayerPanelTab.audio,
          PlayerPanelTab.subtitles,
          PlayerPanelTab.sources,
          PlayerPanelTab.episodes,
          PlayerPanelTab.picture,
        };

  Widget pane(BuildContext context, PlayerPanelTab tab) {
    final ep = sourcesEpisode ?? videos.first;
    return switch (tab) {
      PlayerPanelTab.speed => PlayerSpeedMenu(
        currentRate: 1,
        onRateSelected: (_) {},
        onClose: closePanel,
      ),
      PlayerPanelTab.audio => PlayerAudioMenu(
        audioTracks: const [
          PlayerAudioTrack(index: 0, title: 'English', language: 'en'),
          PlayerAudioTrack(index: 1, title: 'Arabic', language: 'ar'),
        ],
        selectedIndex: 0,
        delaySec: 0,
        onTrackSelected: (_) {},
        onDelayChanged: (_) {},
        onClose: closePanel,
      ),
      PlayerPanelTab.subtitles => PlayerSubtitleMenu(
        groups: [
          SubtitleLanguageGroup(language: 'English', variants: [_variant]),
        ],
        selectedVariant: subtitlesOn ? _variant : null,
        isSubtitleEnabled: subtitlesOn,
        movieTitle: 'Show',
        delaySec: 0,
        onSelectVariant: (_) => setState(() => subtitlesOn = true),
        onSelectEmbedded: (_) {},
        onToggleOff: () => setState(() => subtitlesOn = false),
        onOpenSyncBar: () => setState(() => showSync = true),
        onOpenStyleBar: () {},
        onOpenStyleInPlace: () => setState(() => showStyle = true),
        styleRowFocusNode: styleRow,
        onOpenTextSync: () {},
        onClose: closePanel,
      ),
      PlayerPanelTab.sources => PlayerSourcesPanel(
        episode: ep,
        detail: MovieDetail(id: 'tt1', type: 'tv', name: 'Show', year: '2008'),
        currentAddonName: 'Addon',
        errorMessage: sourcesError,
        cachedSources: cache,
        onSourcesLoaded: (_) {},
        onPlaySource: (s, _) {
          played.add(s);
          panel.takeOpener();
          panel.close();
        },
        showBackToEpisodes: true,
        onBackToEpisodes: () => panel.select(PlayerPanelTab.episodes),
        onClose: closePanel,
      ),
      PlayerPanelTab.episodes => PlayerEpisodesPanel(
        videos: videos,
        currentEpisode: videos.first,
        initialSeason: panel.episodesSeason,
        onSeasonChanged: (s) => panel.episodesSeason = s,
        onEpisodeSelected: (v) {
          setState(() => sourcesEpisode = v);
          panel.select(PlayerPanelTab.sources);
        },
        onClose: closePanel,
      ),
      PlayerPanelTab.picture => PlayerAspectMenu(
        hosted: true,
        currentFit: BoxFit.contain,
        subtitleScale: 1,
        onFitSelected: (_) {},
        onSubtitleScaleChanged: (_) {},
        onClose: closePanel,
      ),
    };
  }

  void _noop() {}

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !overlayIsOpen,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && overlayIsOpen) closeOverlaysAndRefocus();
      },
      child: Focus(
        focusNode: page,
        autofocus: true,
        child: Stack(
          fit: StackFit.expand,
          children: [
            const ColoredBox(color: Colors.black),
            if (panel.isOpen)
              Positioned.fill(
                child: GestureDetector(
                  key: const ValueKey('panel-scrim'),
                  behavior: HitTestBehavior.opaque,
                  onTap: closePanel,
                ),
              ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: ExcludeFocus(
                excluding: overlayIsOpen,
                child: PlayerTopBar(
                  key: topBarKey,
                  title: 'Show',
                  onBack: _noop,
                  onToggleEpisodes: () => togglePanel(PlayerPanelTab.episodes),
                  isEpisodesActive: panel.tab == PlayerPanelTab.episodes,
                  onShowSources: () => togglePanel(PlayerPanelTab.sources),
                  isSourcesActive: panel.tab == PlayerPanelTab.sources,
                  onCopyStreamUrl: _noop,
                  onScreenshot: _noop,
                  onDownload: _noop,
                  onLock: _noop,
                  onCast: _noop,
                ),
              ),
            ),
            if (!loading)
              Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                child: ExcludeFocus(
                  excluding: overlayIsOpen,
                  child: PlayerTransport(
                    key: transportKey,
                    isPlaying: true,
                    positionListenable: position,
                    duration: const Duration(minutes: 2),
                    bufferedListenable: buffered,
                    volume: 1,
                    isMuted: false,
                    playbackRate: 1,
                    isSubtitlesActive: subtitlesOn,
                    isSubSyncActive: showSync,
                    isAudioActive: false,
                    isFullscreen: false,
                    entryFocusNode: entry,
                    episodesFocusNode: tools[PlayerPanelTab.episodes],
                    aspectFocusNode: tools[PlayerPanelTab.picture],
                    speedFocusNode: widget.wireSpeedNode
                        ? tools[PlayerPanelTab.speed]
                        : null,
                    audioFocusNode: tools[PlayerPanelTab.audio],
                    subtitlesFocusNode: tools[PlayerPanelTab.subtitles],
                    onPlayPause: _noop,
                    onSeek: (_) {},
                    onSeekBack10: _noop,
                    onSeekForward10: _noop,
                    onVolumeChanged: (_) {},
                    onToggleMute: _noop,
                    onToggleEpisodes: () => togglePanel(
                      PlayerPanelTab.episodes,
                      opener: tools[PlayerPanelTab.episodes],
                    ),
                    onToggleAspectMenu: () => togglePanel(
                      PlayerPanelTab.picture,
                      opener: tools[PlayerPanelTab.picture],
                    ),
                    onToggleSpeedMenu: () => togglePanel(
                      PlayerPanelTab.speed,
                      opener: tools[PlayerPanelTab.speed],
                    ),
                    onToggleAudioMenu: () => togglePanel(
                      PlayerPanelTab.audio,
                      opener: tools[PlayerPanelTab.audio],
                    ),
                    onToggleSubtitleMenu: () => togglePanel(
                      PlayerPanelTab.subtitles,
                      opener: tools[PlayerPanelTab.subtitles],
                    ),
                    onToggleSubSync: _noop,
                    onToggleFullscreen: _noop,
                  ),
                ),
              ),
            if (loading)
              Center(
                child: FocusableCard(
                  focusNode: stallAction,
                  onTap: openSourcesFromStall,
                  builder: (_, _) => const Padding(
                    padding: EdgeInsets.all(12),
                    child: Text('Find another source'),
                  ),
                ),
              ),
            Positioned.fill(
              child: KeyedSubtree(
                key: panelKey,
                child: ExcludeFocus(
                  excluding: showStyle,
                  child: PlayerPanel(
                    controller: panel,
                    tabs: tabs,
                    heading: 'Show',
                    paneBuilder: pane,
                    onClose: closePanel,
                  ),
                ),
              ),
            ),
            if (showStyle)
              Positioned.fill(
                child: Center(
                  child: KeyedSubtree(
                    key: styleKey,
                    child: PlayerSubStyleModal(
                      returnFocus: styleRow,
                      onClose: () => setState(() => showStyle = false),
                    ),
                  ),
                ),
              ),
            if (showSync)
              Positioned(
                top: 16,
                left: 0,
                right: 0,
                child: KeyedSubtree(
                  key: syncKey,
                  child: SubSyncBar(
                    delaySec: 0,
                    onDelayChanged: (_) {},
                    onClose: () {
                      setState(() => showSync = false);
                      _restoreFocusAfterPanel(null, PlayerPanelTab.subtitles);
                    },
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

_ScreenState get _s => _screen.currentState!;

Future<void> _pump(
  WidgetTester tester, {
  Size size = const Size(960, 540),
  bool loading = false,
  bool reduceMotion = false,
  bool wireSpeedNode = true,
}) async {
  DeviceProfile.debugSetTelevision(value: true);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  addTearDown(() => DeviceProfile.debugSetTelevision(value: false));
  // The style modal's own header overflows by a few px under the test font;
  // that is not what this file pins.
  final onError = FlutterError.onError;
  FlutterError.onError = (d) {
    if (!d.exceptionAsString().contains('overflowed')) onError?.call(d);
  };
  addTearDown(() => FlutterError.onError = onError);
  final key = GlobalKey<NavigatorState>();
  await tester.pumpWidget(
    InputModeTracker(
      child: MaterialApp(
        navigatorKey: key,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(disableAnimations: reduceMotion),
          child: dpadBuilder(key)(context, child),
        ),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(body: Center(child: Text('Home'))),
      ),
    ),
  );
  key.currentState!.push(
    MaterialPageRoute<void>(
      builder: (_) => Scaffold(
        body: _Screen(
          key: _screen,
          loading: loading,
          wireSpeedNode: wireSpeedNode,
        ),
      ),
    ),
  );
  await _settle(tester);
  await enterRemoteMode(tester);
  // The D-pad layer's first focus is provisional until a key is pressed.
  await _key(tester, LogicalKeyboardKey.arrowRight);
  await _key(tester, LogicalKeyboardKey.arrowLeft);
  if (!loading) {
    Dpad.giveFocus(_s.entry);
    await tester.pump();
  }
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 400));
}

Future<void> _key(WidgetTester tester, LogicalKeyboardKey k) async {
  await tester.sendKeyEvent(k);
  await tester.pump(const Duration(milliseconds: 250));
  await tester.pump(const Duration(milliseconds: 250));
}

Future<void> _back(WidgetTester tester) async {
  final message = const JSONMethodCodec().encodeMethodCall(
    const MethodCall('popRoute'),
  );
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    'flutter/navigation',
    message,
    (_) {},
  );
  await _settle(tester);
}

/// Puts the ring on [tab]'s dock tool and presses OK, as a remote does.
Future<void> _openFromTool(WidgetTester tester, PlayerPanelTab tab) async {
  Dpad.giveFocus(_s.tools[tab]!);
  await tester.pump();
  await _key(tester, LogicalKeyboardKey.select);
  await _settle(tester);
}

bool _focusUnder(GlobalKey key) => focusedElementIsUnder(
  focused: FocusManager.instance.primaryFocus?.context,
  ancestor: key.currentContext,
);

/// The label of the tab chip holding focus, if a tab chip does.
String? _focusedTab() {
  final ctx = FocusManager.instance.primaryFocus?.context;
  String? found;
  ctx?.visitAncestorElements((e) {
    final k = e.widget.key;
    if (k is ValueKey<String> && k.value.startsWith('panel-tab-')) {
      found = k.value.substring('panel-tab-'.length);
      return false;
    }
    return true;
  });
  return found;
}

FocusNode? get _primary => FocusManager.instance.primaryFocus;

int _focusableUnder(GlobalKey key) =>
    FocusManager.instance.rootScope.descendants.where((n) {
      if (!n.canRequestFocus) return false;
      var inside = false;
      n.context?.visitAncestorElements((a) {
        inside = identical(a, key.currentContext);
        return !inside;
      });
      return inside;
    }).length;

void main() {
  testWidgets('each dock tool opens the panel on its own tab', (tester) async {
    await _pump(tester);
    for (final tab in _dockTools.keys) {
      await _openFromTool(tester, tab);
      expect(_s.panel.tab, tab, reason: '${_dockTools[tab]} opens $tab');
      await _back(tester);
      expect(_s.panel.isOpen, isFalse);
    }
  });

  testWidgets('the Episodes and Sources pills open their tabs', (tester) async {
    await _pump(tester);
    await tester.tap(find.descendant(
      of: find.byKey(_s.topBarKey),
      matching: find.text('Episodes'),
    ));
    await _settle(tester);
    expect(_s.panel.tab, PlayerPanelTab.episodes);
    _s.closePanel();
    await _settle(tester);
    await tester.tap(find.descendant(
      of: find.byKey(_s.topBarKey),
      matching: find.text('Sources'),
    ));
    await _settle(tester);
    expect(_s.panel.tab, PlayerPanelTab.sources);
  });

  testWidgets('the top strip More items open their tabs', (tester) async {
    await _pump(tester, size: const Size(360, 640));
    await tester.tap(find.byTooltip('More'));
    await _settle(tester);
    await tester.tap(find.text('Episodes').last);
    await _settle(tester);
    expect(_s.panel.tab, PlayerPanelTab.episodes);
  });

  testWidgets('pressing an open tool\'s key again closes the panel', (
    tester,
  ) async {
    await _pump(tester);
    await _openFromTool(tester, PlayerPanelTab.speed);
    expect(_s.panel.tab, PlayerPanelTab.speed);
    // The tool sits behind the panel and outside the traversal; a pointer
    // (or the same entry from code) reaches it.
    tester.widget<PlayerTransport>(find.byType(PlayerTransport))
        .onToggleSpeedMenu();
    await _settle(tester);
    expect(_s.panel.isOpen, isFalse);
    expect(_primary, same(_s.tools[PlayerPanelTab.speed]));
  });

  testWidgets('pressing another tool while open switches tab and keeps the '
      'first opener', (tester) async {
    await _pump(tester);
    await _openFromTool(tester, PlayerPanelTab.speed);
    tester.widget<PlayerTransport>(find.byType(PlayerTransport))
        .onToggleAudioMenu();
    await _settle(tester);
    expect(_s.panel.tab, PlayerPanelTab.audio);
    expect(_s.panel.opener, same(_s.tools[PlayerPanelTab.speed]));
    expect(_focusedTab(), 'audio', reason: 'the ring follows the tab');
    await _back(tester);
    expect(_primary, same(_s.tools[PlayerPanelTab.speed]));
  });

  testWidgets('opening puts the ring on the selected tab', (tester) async {
    await _pump(tester);
    for (final tab in [
      PlayerPanelTab.speed,
      PlayerPanelTab.audio,
      PlayerPanelTab.subtitles,
      PlayerPanelTab.picture,
    ]) {
      await _openFromTool(tester, tab);
      expect(_focusedTab(), tab.name);
      await _back(tester);
    }
  });

  testWidgets('the HUD is outside the focus traversal while open', (
    tester,
  ) async {
    await _pump(tester);
    expect(_focusableUnder(_s.transportKey), greaterThan(0));
    await _openFromTool(tester, PlayerPanelTab.audio);
    expect(_focusableUnder(_s.transportKey), 0);
    expect(_focusableUnder(_s.topBarKey), 0);
    for (final k in [
      LogicalKeyboardKey.arrowDown,
      LogicalKeyboardKey.arrowDown,
      LogicalKeyboardKey.arrowDown,
      LogicalKeyboardKey.arrowDown,
      LogicalKeyboardKey.arrowDown,
      LogicalKeyboardKey.arrowUp,
      LogicalKeyboardKey.arrowLeft,
    ]) {
      await _key(tester, k);
      expect(_focusUnder(_s.panelKey), isTrue);
    }
  });

  testWidgets('closing each dock tool\'s tab lands on that tool', (
    tester,
  ) async {
    await _pump(tester);
    for (final tab in _dockTools.keys) {
      await _openFromTool(tester, tab);
      await _key(tester, LogicalKeyboardKey.arrowDown);
      await _back(tester);
      expect(_s.panel.isOpen, isFalse);
      expect(_primary, same(_s.tools[tab]), reason: 'closing $tab');
    }
  });

  testWidgets('a closed tool that is gone falls back to the play key', (
    tester,
  ) async {
    await _pump(tester, wireSpeedNode: false);
    // The tool's own node is not the one the screen holds, so neither the
    // opener nor the tab's tool can take focus back.
    await tester.tap(find.byTooltip('Playback Speed'));
    await _settle(tester);
    expect(_s.panel.tab, PlayerPanelTab.speed);
    await _back(tester);
    expect(_primary, same(_s.entry));
  });

  testWidgets('closing never lands on the top strip', (tester) async {
    await _pump(tester);
    Future<void> check(String how) async {
      expect(_s.panel.isOpen, isFalse, reason: how);
      expect(_focusUnder(_s.topBarKey), isFalse, reason: how);
      expect(_primary, isNotNull, reason: how);
      await _key(tester, LogicalKeyboardKey.arrowRight);
      expect(_focusUnder(_s.topBarKey), isFalse, reason: '$how, then Right');
      expect(_focusUnder(_s.transportKey), isTrue, reason: '$how, then Right');
    }

    // Back from deep in a pane.
    await _openFromTool(tester, PlayerPanelTab.audio);
    for (var i = 0; i < 3; i++) {
      await _key(tester, LogicalKeyboardKey.arrowDown);
    }
    await _back(tester);
    await check('Back');

    // A pick that closes: the subtitle toggle turned off.
    await _openFromTool(tester, PlayerPanelTab.subtitles);
    await _key(tester, LogicalKeyboardKey.arrowDown);
    await _key(tester, LogicalKeyboardKey.arrowDown);
    expect(find.text('Subtitles'), findsWidgets);
    await _key(tester, LogicalKeyboardKey.select);
    await _settle(tester);
    expect(_s.subtitlesOn, isFalse, reason: 'the toggle was the row');
    expect(_primary, same(_s.tools[PlayerPanelTab.subtitles]));
    await check('toggle off');

    // The panel's own Close button.
    await _openFromTool(tester, PlayerPanelTab.picture);
    await tester.tap(find.byTooltip('Close'));
    await _settle(tester);
    await check('Close');
  });

  testWidgets('Back walks modal, panel, chrome in order', (tester) async {
    await _pump(tester);
    await _openFromTool(tester, PlayerPanelTab.subtitles);
    Dpad.giveFocus(_s.styleRow);
    await tester.pump();
    await _key(tester, LogicalKeyboardKey.select);
    await _settle(tester);
    expect(_s.showStyle, isTrue);
    expect(_focusUnder(_s.panelKey), isFalse,
        reason: 'the panel is out of focus under the modal');

    await _back(tester);
    expect(_s.showStyle, isFalse);
    expect(_s.panel.tab, PlayerPanelTab.subtitles);
    expect(_primary, same(_s.styleRow));

    await _back(tester);
    expect(_s.panel.isOpen, isFalse);
    expect(_primary, same(_s.tools[PlayerPanelTab.subtitles]));
    expect(find.text('Home'), findsNothing);

    await _back(tester);
    expect(find.text('Home'), findsOneWidget, reason: 'then the player goes');
  });

  testWidgets('Back in Sources opened from a stall closes the panel only', (
    tester,
  ) async {
    await _pump(tester, loading: true);
    Dpad.giveFocus(_s.stallAction);
    await tester.pump();
    await _key(tester, LogicalKeyboardKey.select);
    await _settle(tester);
    expect(_s.panel.tab, PlayerPanelTab.sources);
    await _back(tester);
    expect(_s.panel.isOpen, isFalse);
    expect(find.text('Home'), findsNothing);
    expect(_primary, same(_s.entry));
  });

  testWidgets('the stall action opens the Sources tab while loading', (
    tester,
  ) async {
    await _pump(tester, loading: true);
    expect(find.byType(PlayerTransport), findsNothing);
    Dpad.giveFocus(_s.stallAction);
    await tester.pump();
    await _key(tester, LogicalKeyboardKey.select);
    await tester.pump();
    expect(_s.panel.tab, PlayerPanelTab.sources,
        reason: 'opens at once, not after the chrome');
    await _settle(tester);
    expect(find.text('This stream is not responding'), findsOneWidget);
    expect(find.textContaining('Source 0'), findsWidgets);
    expect(_focusUnder(_s.panelKey), isTrue);
  });

  testWidgets('Style opens over the panel and closing it focuses the Style '
      'row', (tester) async {
    await _pump(tester);
    await _openFromTool(tester, PlayerPanelTab.subtitles);
    Dpad.giveFocus(_s.styleRow);
    await tester.pump();
    await _key(tester, LogicalKeyboardKey.select);
    await _settle(tester);
    expect(_s.showStyle, isTrue);
    expect(_s.panel.isOpen, isTrue, reason: 'the panel stays mounted');
    expect(_focusUnder(_s.styleKey), isTrue);
    await tester.tap(find.descendant(
      of: find.byKey(_s.styleKey),
      matching: find.byIcon(Icons.close_rounded),
    ));
    await _settle(tester);
    expect(_s.showStyle, isFalse);
    expect(_primary, same(_s.styleRow));
  });

  testWidgets('Sync closes the panel and returns focus to the Subtitles tool', (
    tester,
  ) async {
    await _pump(tester);
    await _openFromTool(tester, PlayerPanelTab.subtitles);
    await tester.tap(find.text('Subtitle sync'));
    await _settle(tester);
    expect(_s.panel.isOpen, isFalse);
    expect(_s.showSync, isTrue);
    await _back(tester);
    expect(_s.showSync, isFalse);
    expect(_primary, same(_s.tools[PlayerPanelTab.subtitles]));
  });

  testWidgets('a tap on the scrim closes the panel', (tester) async {
    await _pump(tester);
    await _openFromTool(tester, PlayerPanelTab.speed);
    await tester.tapAt(const Offset(100, 270));
    await _settle(tester);
    expect(_s.panel.isOpen, isFalse);
  });

  testWidgets('reduced motion opens with no transition frames', (
    tester,
  ) async {
    await _pump(tester, reduceMotion: true);
    _s.togglePanel(PlayerPanelTab.speed, opener: _s.tools[PlayerPanelTab.speed]);
    await tester.pump();
    final opacity = tester.widget<Opacity>(find.ancestor(
      of: find.byKey(const ValueKey('player-panel')),
      matching: find.byType(Opacity),
    ).first);
    expect(opacity.opacity, 1.0);
    _s.panel.select(PlayerPanelTab.audio);
    await tester.pump();
    expect(find.descendant(
      of: find.byKey(_s.panelKey),
      matching: find.byType(AnimatedSwitcher),
    ), findsNothing);
    expect(find.text('English'), findsOneWidget, reason: 'audio pane is in');
  });
}
