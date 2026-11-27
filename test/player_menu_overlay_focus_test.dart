/// Pins the player-overlay half of the 1.6.11 television fix, on the side panel
/// that replaced the floating menus.
///
/// Reported on a Chromecast with Google TV: "you open the subtitle menu and the
/// remote still controls the bar". Opening Subtitles, Audio or Speed left the
/// ring on the transport behind the menu, so arrows and the centre key kept
/// driving Play/Pause while the menu answered nothing. Three contracts follow
/// from that, and this file pins all three for each of those three tabs:
///
/// 1. **Opening a tab moves the ring into the panel**, onto the selected tab of
///    its strip - not onto the dock tool it was opened from.
/// 2. **The HUD leaves the traversal order while the panel is open.** The
///    transport stays mounted and painted under the panel, so `IgnorePointer`
///    alone would leave it traversable; the screen wraps it in
///    `ExcludeFocus(excluding: _overlayIsOpen)`. The assertion is the focus
///    system's own `canRequestFocus`, which folds in an ancestor's
///    `descendantsAreFocusable`, plus a key sweep that must never land on the
///    bar.
/// 3. **Back closes only the panel.** BACK inside it must not leave the player.
///    The screen's `PopScope` reports `canPop: !_overlayIsOpen`, closes the
///    panel from `onPopInvokedWithResult`, and hands the ring back to the dock
///    tool the panel was opened from.
///
/// `PlayerScreen` cannot be pumped - it owns a `media_kit` `Player` - so the
/// real widgets are mounted whole ([PlayerTransport], [PlayerPanel] and its
/// panes) and only the page skeleton around them is mirrored: the `Stack`, the
/// `ExcludeFocus` gate, the `PopScope`, and `_togglePanel` / `_closePanel`.
/// `test/widgets/player_panel_wiring_test.dart` drives the rest of the wiring.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zplay/dpad/dpad_traversal.dart';
import 'package:zplay/l10n/generated/app_localizations.dart';
import 'package:zplay/models/subtitle/subtitle_model.dart';
import 'package:zplay/services/layout/form_factor.dart';
import 'package:zplay/widgets/player/player_audio_menu.dart';
import 'package:zplay/widgets/player/player_panel.dart';
import 'package:zplay/widgets/player/player_panel_controller.dart';
import 'package:zplay/widgets/player/player_remote_keys.dart';
import 'package:zplay/widgets/player/player_speed_menu.dart';
import 'package:zplay/widgets/player/player_subtitle_menu.dart';
import 'package:zplay/widgets/player/player_transport.dart';

/// The television's logical canvas: 1920x1080 physical at DPR 2.
const Size _tvCanvas = Size(960, 540);
const double _tvDpr = 2.0;

/// The three tabs the report names, with the dock tool each opens from.
const Map<PlayerPanelTab, String> _tabs = {
  PlayerPanelTab.subtitles: 'Subtitles',
  PlayerPanelTab.audio: 'Audio Tracks',
  PlayerPanelTab.speed: 'Playback Speed',
};

final GlobalKey<_HarnessState> _harness = GlobalKey<_HarnessState>(
  debugLabel: 'PlayerMenuHarness',
);

class _Harness extends StatefulWidget {
  const _Harness({super.key});

  @override
  State<_Harness> createState() => _HarnessState();
}

class _HarnessState extends State<_Harness> {
  final FocusNode page = FocusNode(debugLabel: 'PlayerPage');
  final FocusNode entry = FocusNode(debugLabel: 'PlayerHudEntry');
  final Map<PlayerPanelTab, FocusNode> tools = {
    for (final t in _tabs.keys) t: FocusNode(debugLabel: 'Tool.${t.name}'),
  };
  final GlobalKey transportKey = GlobalKey(debugLabel: 'PlayerTransportAnchor');
  final GlobalKey panelKey = GlobalKey(debugLabel: 'PlayerPanelAnchor');
  final PlayerPanelController panel = PlayerPanelController();
  final ValueNotifier<Duration> position = ValueNotifier(Duration.zero);
  final ValueNotifier<Duration?> buffered = ValueNotifier(null);

  @override
  void initState() {
    super.initState();
    panel.addListener(_onPanel);
    if (FormFactorService.hasRemoteInput) {
      page.skipTraversal = true;
      entry.requestFocus();
    }
  }

  void _onPanel() => setState(() {});

  @override
  void dispose() {
    panel.removeListener(_onPanel);
    panel.dispose();
    page.dispose();
    entry.dispose();
    for (final n in tools.values) {
      n.dispose();
    }
    position.dispose();
    buffered.dispose();
    super.dispose();
  }

  /// `_PlayerScreenState._togglePanel`, for a dock tool.
  void togglePanel(PlayerPanelTab tab) {
    if (panel.tab == tab) {
      closePanel();
    } else if (panel.isOpen) {
      panel.select(tab);
    } else {
      panel.open(tab, opener: tools[tab]);
    }
  }

  /// `_PlayerScreenState._closePanel`: claim the opener, close, and hand the
  /// ring back once the frame that re-includes the HUD is done.
  void closePanel() {
    final tab = panel.tab;
    if (tab == null) return;
    final opener = panel.takeOpener();
    panel.close();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || panel.isOpen || !FormFactorService.hasRemoteInput) {
        return;
      }
      Dpad.giveFocus(firstFocusable([opener, tools[tab]]) ?? entry);
    });
  }

  Widget _pane(BuildContext context, PlayerPanelTab tab) => switch (tab) {
    PlayerPanelTab.subtitles => PlayerSubtitleMenu(
      groups: <SubtitleLanguageGroup>[
        SubtitleLanguageGroup(
          language: 'English',
          variants: <SubtitleVariant>[
            SubtitleVariant(
              providerName: 'OpenSubtitles',
              language: 'English',
              title: 'English',
              downloadUrl: 'https://example.invalid/en.srt',
              format: 'srt',
            ),
          ],
        ),
      ],
      isSubtitleEnabled: true,
      movieTitle: 'A title',
      delaySec: 0,
      onSelectVariant: (_) {},
      onSelectEmbedded: (_) {},
      onToggleOff: () {},
      onOpenSyncBar: () {},
      onOpenStyleBar: () {},
      onOpenTextSync: () {},
      onClose: closePanel,
    ),
    PlayerPanelTab.audio => PlayerAudioMenu(
      audioTracks: const <PlayerAudioTrack>[
        PlayerAudioTrack(index: 0, title: 'English', language: 'en'),
        PlayerAudioTrack(index: 1, title: 'Arabic', language: 'ar'),
      ],
      selectedIndex: 0,
      delaySec: 0,
      onTrackSelected: (_) {},
      onDelayChanged: (_) {},
      onClose: closePanel,
    ),
    _ => PlayerSpeedMenu(
      currentRate: 1.0,
      onRateSelected: (_) {},
      onClose: closePanel,
    ),
  };

  @override
  Widget build(BuildContext context) {
    return PopScope(
      // `_PlayerScreenState`'s gate: BACK inside an overlay belongs to it.
      canPop: !panel.isOpen,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && panel.isOpen) closePanel();
      },
      child: Focus(
        focusNode: page,
        autofocus: true,
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            const ColoredBox(color: Colors.black),
            Positioned(
              bottom: 0,
              left: 0,
              right: 0,
              child: ExcludeFocus(
                excluding: panel.isOpen,
                child: PlayerTransport(
                  key: transportKey,
                  isPlaying: true,
                  positionListenable: position,
                  duration: const Duration(minutes: 2),
                  bufferedListenable: buffered,
                  volume: 1.0,
                  isMuted: false,
                  playbackRate: 1.0,
                  isSubtitlesActive: false,
                  isSubSyncActive: false,
                  isAudioActive: false,
                  isFullscreen: false,
                  entryFocusNode: entry,
                  speedFocusNode: tools[PlayerPanelTab.speed],
                  audioFocusNode: tools[PlayerPanelTab.audio],
                  subtitlesFocusNode: tools[PlayerPanelTab.subtitles],
                  onPlayPause: () {},
                  onSeek: (_) {},
                  onSeekBack10: () {},
                  onSeekForward10: () {},
                  onVolumeChanged: (_) {},
                  onToggleMute: () {},
                  onToggleAspectMenu: () {},
                  onToggleSpeedMenu: () => togglePanel(PlayerPanelTab.speed),
                  onToggleAudioMenu: () => togglePanel(PlayerPanelTab.audio),
                  onToggleSubtitleMenu: () =>
                      togglePanel(PlayerPanelTab.subtitles),
                  onToggleSubSync: () {},
                  onToggleFullscreen: () {},
                ),
              ),
            ),
            Positioned.fill(
              child: KeyedSubtree(
                key: panelKey,
                child: PlayerPanel(
                  controller: panel,
                  tabs: _tabs.keys.toSet(),
                  heading: 'A title',
                  paneBuilder: _pane,
                  onClose: closePanel,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Pumps the harness on the television's own canvas at DPR 2.
Future<void> _pump(WidgetTester tester) async {
  DeviceProfile.debugSetTelevision(value: true);
  tester.view.devicePixelRatio = _tvDpr;
  tester.view.physicalSize = _tvCanvas * _tvDpr;
  FocusManager.instance.highlightStrategy =
      FocusHighlightStrategy.alwaysTraditional;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(() {
    DeviceProfile.debugSetTelevision(value: false);
    FocusManager.instance.highlightStrategy = FocusHighlightStrategy.automatic;
  });

  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: _Harness(key: _harness)),
    ),
  );
  await tester.pump();
}

_HarnessState _state() => _harness.currentState!;

/// Opens [tab] through its real dock tool, then settles the panel's entry and
/// its post-frame hand-off.
Future<void> _open(WidgetTester tester, PlayerPanelTab tab) async {
  await tester.tap(find.byTooltip(_tabs[tab]!));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

/// The tab chip holding focus, if a tab chip does.
String? _focusedTab() {
  String? found;
  FocusManager.instance.primaryFocus?.context?.visitAncestorElements((e) {
    final k = e.widget.key;
    if (k is ValueKey<String> && k.value.startsWith('panel-tab-')) {
      found = k.value.substring('panel-tab-'.length);
      return false;
    }
    return true;
  });
  return found;
}

bool _focusIsUnder(GlobalKey anchor) => focusedElementIsUnder(
  focused: FocusManager.instance.primaryFocus?.context,
  ancestor: anchor.currentContext,
);

/// The number of controls in the bar a remote could stand on right now.
int _focusableTransportNodes() {
  final anchor = _state().transportKey.currentContext;
  return FocusManager.instance.rootScope.descendants.where((node) {
    if (!node.canRequestFocus) return false;
    var inside = false;
    node.context?.visitAncestorElements((ancestor) {
      inside = identical(ancestor, anchor);
      return !inside;
    });
    return inside;
  }).length;
}

/// Android delivers BACK as `popRoute` on `flutter/navigation`, decoded by the
/// binding and walked through the route's `PopScope`.
Future<void> _pressPlatformBack(WidgetTester tester) async {
  final ByteData message = const JSONMethodCodec().encodeMethodCall(
    const MethodCall('popRoute'),
  );
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    'flutter/navigation',
    message,
    (_) {},
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  for (final tab in _tabs.keys) {
    group('the ${tab.name} tab', () {
      testWidgets('opening it puts the remote on the selected tab', (
        tester,
      ) async {
        await _pump(tester);
        expect(
          FocusManager.instance.primaryFocus,
          same(_state().entry),
          reason: 'precondition: the open HUD starts on the transport',
        );

        await _open(tester, tab);

        expect(_state().panel.tab, tab);
        expect(
          _focusIsUnder(_state().panelKey),
          isTrue,
          reason:
              'the ring must move into the panel that just opened; '
              'leaving it on the bar is the reported defect',
        );
        expect(_focusedTab(), tab.name);
        expect(_focusIsUnder(_state().transportKey), isFalse);
      });

      testWidgets('the HUD behind it leaves the traversal order', (
        tester,
      ) async {
        await _pump(tester);
        expect(
          _focusableTransportNodes(),
          greaterThan(0),
          reason:
              'control case: the bar is traversable while nothing is '
              'open, so the assertion below is not vacuous',
        );

        await _open(tester, tab);

        expect(_focusableTransportNodes(), 0);
        expect(_focusIsUnder(_state().transportKey), isFalse);

        for (final key in <LogicalKeyboardKey>[
          LogicalKeyboardKey.arrowDown,
          LogicalKeyboardKey.arrowDown,
          LogicalKeyboardKey.arrowUp,
          LogicalKeyboardKey.arrowRight,
          LogicalKeyboardKey.arrowLeft,
          LogicalKeyboardKey.arrowDown,
        ]) {
          await tester.sendKeyEvent(key);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          expect(
            _focusIsUnder(_state().panelKey),
            isTrue,
            reason: 'every arrow press stays inside the open panel',
          );
          expect(
            _focusIsUnder(_state().transportKey),
            isFalse,
            reason: 'the HUD behind the panel must not be traversable',
          );
        }
      });

      testWidgets('Back closes only the panel and returns the ring to its '
          'tool', (tester) async {
        await _pump(tester);
        await _open(tester, tab);
        expect(_state().panel.tab, tab);
        expect(_focusIsUnder(_state().panelKey), isTrue);

        await _pressPlatformBack(tester);

        expect(_state().panel.isOpen, isFalse);
        expect(
          find.byTooltip(_tabs[tab]!),
          findsOneWidget,
          reason: 'the player route survives: BACK closed the panel only',
        );
        expect(
          FocusManager.instance.primaryFocus,
          same(_state().tools[tab]),
          reason: 'the ring goes back to the dock tool that opened the panel',
        );
        expect(_state().page.skipTraversal, isTrue);
      });
    });
  }
}
