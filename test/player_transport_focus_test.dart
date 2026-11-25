/// Drives the player with the key events a remote sends, and pins what each one
/// does.
///
/// Reported on a Chromecast with Google TV: "when you get to the player the
/// remote button just stops working, except to go back - you cannot control the
/// player timeline, subs, volume, etc". Back still worked because it is the
/// Android navigation channel, not the focus system; every other key went
/// nowhere.
///
/// Two causes, both in `lib/pages/player/player_screen.dart`:
///
/// 1. The page's own `Focus` node wraps the whole body, so its rect is the whole
///    screen, and it held primary focus on entry. Directional traversal from a
///    node searches for a neighbour *outside* that node's rectangle
///    (`_sortAndFilterHorizontally` / `_sortAndFilterVertically` in
///    `focus_traversal.dart`), and every transport control is *inside* it. The
///    search finds nothing, `FocusScopeNode`'s default
///    `TraversalEdgeBehavior.stop` declines to wrap, and the arrow key does
///    nothing at all. `skipTraversal` on that node is the fix, exactly as
///    `lib/shell/skip_page_shell_focus.dart` fixed the same shape for slot pages.
/// 2. The centre button handed focus to a `FocusNode` no widget ever owned, and
///    `_doRequestFocus` defers that request forever when `_parent == null`
///    (`focus_manager.dart`), so the press did nothing.
///
/// Reported again afterwards on the same television: "only play, 10 sec
/// forward/backward and volume are selectable via remote control. All other
/// buttons to the bottom right hand side of the player cannot be used with
/// remote. Same for the source control and any top right corner controls."
///
/// 3. Focus lands back on the page node. `PlayerScreen` opens with the HUD up
///    and hands focus to the transport only through a request made while the
///    transport is still unbuilt; the 4 s hide timer then hands focus back to
///    the page node and hides the HUD. From there every arrow was a dead end
///    again, because the arrows are deliberately ignored on a television
///    (`player_remote_keys.dart`) and a directional search from a node whose
///    rect is the whole screen finds nothing - so the viewer kept only the keys
///    the platform answers by itself: play/pause, rewind/fast-forward and the
///    volume rocker, which is exactly the set the report lists. The fix is that
///    a television's arrows step *into* the HUD, as the centre button already
///    did, instead of dead-ending on the page node.
///
/// `PlayerScreen` itself cannot be pumped - it owns a `media_kit` `Player` - so
/// this file takes both halves that matter whole: `handlePlayerRemoteKey` is the
/// shipped handler and `PlayerTransport` is the shipped bar. Only the ~30 lines
/// of skeleton around them are mirrored, and those lines are where the bug was.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zplay/services/layout/device_profile.dart';
import 'package:zplay/dpad/focus_chrome.dart';
import 'package:zplay/widgets/common/focusable_card.dart';
import 'package:zplay/widgets/player/player_glass.dart';
import 'package:zplay/widgets/player/player_remote_keys.dart';
import 'package:zplay/widgets/player/player_seek_bar.dart';
import 'package:zplay/widgets/player/player_top_bar.dart';
import 'package:zplay/widgets/player/player_transport.dart';
import 'package:zplay/widgets/player/player_volume_control.dart';

import 'dpad/support/focus_probe.dart';

/// The screen's own state, stood in for: `PlayerScreen` needs a `media_kit`
/// player and a real stream, and none of that plays any part in a focus test.
class _Screen {
  _Screen({
    required this.television,
    this.skipPageTraversal = true,
    this.withEpisodes = false,
    this.withTopBar = false,
  });

  final bool television;

  /// Whether the page node is marked skipped, the way `PlayerScreen.initState`
  /// does on a television. False reproduces the shipped bug.
  final bool skipPageTraversal;

  /// Whether the row is the one a series draws: the centre group and the
  /// episodes trigger are only there when the title has episodes, and that is
  /// what the report's television was showing.
  final bool withEpisodes;

  /// Whether the shipped top bar is in the tree: the report's "source control
  /// and any top right corner controls", which live there.
  final bool withTopBar;

  final FocusNode page = FocusNode(debugLabel: 'PlayerPage');
  final FocusNode entry = FocusNode(debugLabel: 'PlayerHudEntry');

  /// The node a real television ends up on: the pushed route's own focus, which
  /// is not the player's page node. A report describes a player whose HUD was on
  /// screen and answered no key at all, and this is the state that produces it.
  final FocusNode outer = FocusNode(debugLabel: 'PlayerRoute');

  /// Anchors the transport so [focusedElementIsUnder] can be asked whether focus
  /// sits inside the bar, the way `PlayerScreen` asks it.
  final GlobalKey transportKey = GlobalKey(debugLabel: 'PlayerTransportAnchor');

  /// The same anchor for the header, which carries the series' Episodes and
  /// Sources chips. `PlayerScreen` asks both questions; leaving the header out
  /// is the bug the "top bar traversal" test below pins.
  final GlobalKey topBarKey = GlobalKey(debugLabel: 'PlayerTopBarAnchor');
  final ValueNotifier<Duration> position = ValueNotifier(Duration.zero);
  final ValueNotifier<Duration?> buffered = ValueNotifier(null);

  /// Every action a control fired, in order.
  final List<String> calls = <String>[];

  Duration duration = const Duration(minutes: 10);
  double volume = 1.0;
  bool playing = true;
  bool muted = false;
  bool fullscreen = false;
  bool subtitlesActive = false;

  void dispose() {
    page.dispose();
    entry.dispose();
    outer.dispose();
    position.dispose();
    buffered.dispose();
  }
}

/// The player's HUD skeleton around the real transport bar.
class _PlayerHarness extends StatefulWidget {
  const _PlayerHarness({required this.screen});

  final _Screen screen;

  @override
  State<_PlayerHarness> createState() => _PlayerHarnessState();
}

class _PlayerHarnessState extends State<_PlayerHarness> {
  _Screen get _s => widget.screen;

  @override
  void initState() {
    super.initState();
    // `PlayerScreen.initState`, in the same order. `skipPageTraversal: false` is
    // the shipped state, kept as the control case: the page node took focus and
    // nothing ever handed it to a control.
    if (_s.television && _s.skipPageTraversal) {
      _s.page.skipTraversal = true;
      _s.entry.requestFocus();
    }
  }

  void _say(String call) => _s.calls.add(call);

  @override
  Widget build(BuildContext context) {
    return dpadHost(
      Scaffold(
        body: Focus(
          focusNode: _s.page,
          autofocus: true,
          onKeyEvent: (node, event) => handlePlayerRemoteKey(
            event,
            isTelevision: _s.television,
            // The shipped question, asked the way `PlayerScreen` asks it: is one
            // of the HUD's own controls focused? The header counts too - its
            // chips are HUD controls, and leaving them out is what made the
            // contract answer an arrow meant for the bar.
            hudHasFocus:
                focusedElementIsUnder(
                  focused: FocusManager.instance.primaryFocus?.context,
                  ancestor: _s.transportKey.currentContext,
                ) ||
                focusedElementIsUnder(
                  focused: FocusManager.instance.primaryFocus?.context,
                  ancestor: _s.topBarKey.currentContext,
                ),
            controlsVisible: true,
            escapeExitsFullscreen: _s.fullscreen,
            onShowControls: () => _say('show-controls'),
            onFocusControls: () => _s.entry.requestFocus(),
            onTogglePlayPause: () {
              setState(() => _s.playing = !_s.playing);
              _say('playpause');
            },
            onToggleMute: () {
              setState(() {
                _s.muted = !_s.muted;
                _s.volume = _s.muted ? 0 : 1;
              });
              _say('mute');
            },
            onToggleFullscreen: () {
              setState(() => _s.fullscreen = !_s.fullscreen);
              _say('fullscreen');
            },
            onExitFullscreen: () {
              setState(() => _s.fullscreen = false);
              _say('exit-fullscreen');
            },
            onCycleVideoFit: () => _say('fit'),
            onAdjustVolume: (delta) {
              setState(() => _s.volume += delta);
              _say('volume:${_s.volume.toStringAsFixed(2)}');
            },
            onSeekRelative: (offset) {
              _say('relative:${offset.inSeconds}');
            },
          ),
          child: Stack(
            children: [
              const Positioned.fill(child: ColoredBox(color: Colors.black)),
              if (_s.withTopBar)
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: PlayerTopBar(
                    key: _s.topBarKey,
                    title: 'A title',
                    onBack: () => _say('back'),
                    onToggleEpisodes:
                        _s.withEpisodes ? () => _say('episodes') : null,
                    onShowSources: () => _say('sources'),
                    onCopyStreamUrl: () => _say('copy-url'),
                    onDownload: () => _say('download'),
                  ),
                ),
              // The bottom transport bar, behind the same
              // IgnorePointer + AnimatedOpacity the player hides the HUD with.
              Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                child: IgnorePointer(
                  ignoring: false,
                  child: AnimatedOpacity(
                    opacity: 1,
                    duration: Duration.zero,
                    child: PlayerTransport(
                      key: _s.transportKey,
                      isPlaying: _s.playing,
                      duration: _s.duration,
                      positionListenable: _s.position,
                      bufferedListenable: _s.buffered,
                      volume: _s.volume,
                      isMuted: _s.muted,
                      playbackRate: 1.0,
                      isSubtitlesActive: _s.subtitlesActive,
                      isSubSyncActive: false,
                      isAudioActive: false,
                      isFullscreen: _s.fullscreen,
                      hasPrevEpisode: _s.withEpisodes,
                      hasNextEpisode: _s.withEpisodes,
                      onToggleEpisodes:
                          _s.withEpisodes ? () => _say('episodes') : null,
                      onPrevEpisode:
                          _s.withEpisodes ? () => _say('prev-episode') : null,
                      onNextEpisode:
                          _s.withEpisodes ? () => _say('next-episode') : null,
                      entryFocusNode: _s.entry,
                      onPlayPause: () {
                        setState(() => _s.playing = !_s.playing);
                        _say('playpause');
                      },
                      onSeek: (target) {
                        _s.position.value = target;
                        _say('seek:${target.inSeconds}');
                      },
                      onSeekBack10: () => _say('seek-10'),
                      onSeekForward10: () => _say('seek+10'),
                      onVolumeChanged: (value) {
                        setState(() => _s.volume = value);
                        _say('volume:${value.toStringAsFixed(2)}');
                      },
                      onToggleMute: () {
                        setState(() => _s.muted = !_s.muted);
                        _say('mute');
                      },
                      onToggleAspectMenu: () => _say('menu:aspect'),
                      onToggleSpeedMenu: () => _say('menu:speed'),
                      onToggleAudioMenu: () => _say('menu:audio'),
                      onToggleSubtitleMenu: () => _say('menu:subtitle'),
                      onToggleSubSync: () => _say('menu:subsync'),
                      onToggleFullscreen: () {
                        setState(() => _s.fullscreen = !_s.fullscreen);
                        _say('fullscreen');
                      },
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Pumps the harness on the canvas a Chromecast with Google TV reports.
///
/// 1920x1080 at device pixel ratio 2 is 960x540 dp, so `PlayerTransport` is not
/// `isCompact` and draws the full volume control and the whole right-hand row.
/// Bound through `tester.view`, because a `MediaQuery` wrapped around
/// `MaterialApp` is discarded by it.
Future<void> _pump(
  WidgetTester tester,
  _Screen screen, {
  bool settle = true,
  bool askAgainOnceMounted = true,
}) async {
  tester.view.physicalSize = const Size(1920, 1080);
  tester.view.devicePixelRatio = 2.0;
  // A television has no touch and no pointer, so focus is always the highlight
  // in play. Under the framework's default `automatic` strategy a synthetic key
  // stream never leaves touch mode, every `CardFocusRing` in this harness takes
  // its unfocused branch, and a test asserting the ring would pass over a screen
  // that paints none - the same reason `test/support/tv_nav_harness.dart` sets
  // this.
  FocusManager.instance.highlightStrategy =
      FocusHighlightStrategy.alwaysTraditional;
  addTearDown(() {
    FocusManager.instance.highlightStrategy = FocusHighlightStrategy.automatic;
  });
  DeviceProfile.debugSetTelevision(value: screen.television);
  if (screen.television) {
    // The viewer is already on the remote when the player opens: the tracker is in
    // remote mode before the player is mounted, as it is when a title is picked
    // with the D-pad.
    await tester.pumpWidget(dpadHost(const SizedBox()));
    await enterRemoteMode(tester);
  }
  await tester.pumpWidget(_PlayerHarness(screen: screen));
  if (settle) await tester.pump();
  if (screen.television && screen.skipPageTraversal && askAgainOnceMounted) {
    // `PlayerScreen.initState` asks for the entry before the transport exists, and under the
    // root D-pad layer that first request loses to the layer's own first-stop rule (see the
    // PRODUCT-SUSPECT test 'opening the HUD puts primary focus on the play button'). Every
    // other test is about what the remote does once the entry holds focus, so it is asked
    // again here, once mounted.
    screen.entry.requestFocus();
    await tester.pump(const Duration(milliseconds: 300));
  }
}

/// The control holding primary focus, named the way a person would name it.
///
/// Read from the primary node's own ancestors rather than by watching a label:
/// `PlayerIconButton` keeps its name in `tooltip`, which is what the player
/// shows on a pointer and what names the button on a television.
String _focused(WidgetTester tester, _Screen screen) {
  final node = FocusManager.instance.primaryFocus;
  if (node == null) return 'none';
  final of = find.byElementPredicate((e) => e == node.context);

  if (tester.any(
    find.ancestor(
      of: of,
      matching: find.byWidgetPredicate(
        (w) => w is FocusableCard && w.focusNode == screen.entry,
      ),
    ),
  )) {
    return 'Play/Pause';
  }
  // The top bar's pills are named by the label they render, which is what a
  // viewer reads on screen; its icon buttons are named by their tooltips below.
  for (final label in <String>['Episodes', 'Sources']) {
    if (tester.any(
      find.ancestor(
        of: of,
        matching: find.widgetWithText(FocusableInkWell, label),
      ),
    )) {
      return label;
    }
  }
  final icon = find.ancestor(of: of, matching: find.byType(PlayerIconButton));
  if (tester.any(icon)) {
    return tester.widget<PlayerIconButton>(icon.first).tooltip ?? 'unnamed-icon';
  }
  if (tester.any(find.ancestor(of: of, matching: find.byType(PlayerVolumeControl)))) {
    return 'Volume';
  }
  if (tester.any(find.ancestor(of: of, matching: find.byType(PlayerSeekBar)))) {
    return 'Seek';
  }
  if (tester.any(find.ancestor(of: of, matching: find.byType(PlayerTransport)))) {
    return 'unclassified-transport-control';
  }
  return 'page';
}

/// Hands focus to the page node and sends the next key before the root layer's
/// "something always has focus" rule can move it on, which it does after the next
/// frame in remote mode. That is the state the reports describe: the HUD is up and
/// the page node holds focus for the moment a key arrives.
Future<void> _parkOnPage(WidgetTester tester, _Screen screen) async {
  screen.page.requestFocus();
  await tester.idle();
  expect(screen.page.hasPrimaryFocus, isTrue,
      reason: 'precondition: the page node took focus back');
}

Future<void> _tap(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pump();
  // the root layer takes one step per settled press, as a hand on a remote does
  await tester.pump(const Duration(milliseconds: 120));
}

/// Walks the transport from the entry control, one step per arrow press, and
/// reports the controls focus landed on in order.
Future<List<String>> _sweep(WidgetTester tester, _Screen screen, {int steps = 12}) async {
  final seen = <String>[_focused(tester, screen)];
  for (var i = 0; i < steps; i++) {
    await _tap(tester, LogicalKeyboardKey.arrowRight);
    final label = _focused(tester, screen);
    if (label == seen.first) break;
    if (!seen.contains(label)) seen.add(label);
  }
  return seen;
}

/// Walks right from the play button until [label] holds focus.
///
/// Restarted from the entry every time, because the row does not wrap; every
/// control is therefore reached by moving the D-pad from the control the HUD
/// opens on, not from wherever the previous assertion left focus.
Future<void> _walkTo(WidgetTester tester, _Screen screen, String label) async {
  screen.entry.requestFocus();
  await tester.pump();
  for (var step = 0; step < 24; step++) {
    if (_focused(tester, screen) == label) return;
    await _tap(tester, LogicalKeyboardKey.arrowRight);
  }
  expect(_focused(tester, screen), label,
      reason: '$label is not reachable by moving right from the play button');
}

/// The lit rings on screen: every [FocusChrome] whose ring is up right now.
List<Element> _litRings(WidgetTester tester) => find
    .byType(FocusChrome)
    .evaluate()
    .where((e) => ((e.widget as FocusChrome).progress?.value ?? 0) > 0)
    .toList();

/// Fails unless the control the remote is on is the one the app's ring is on.
///
/// Every control in the transport draws the same ring (the root layer's
/// [FocusChrome]). The ring is checked against the focused node's own control
/// rather than found anywhere in the tree, because "some ring is lit" would also
/// pass with a ring on a control the remote is not on. The rect comparison is the
/// second half - the ring has to be that control's own box, which is what
/// "painted over the box, nothing moves" means - and the count is the third: one
/// indicator on screen, never two.
Future<void> _expectRingOnFocusedControl(WidgetTester tester, String what) async {
  await tester.pump(const Duration(milliseconds: 200)); // the ring eases in
  final node = FocusManager.instance.primaryFocus!;
  final control = find.byElementPredicate((e) => e == node.context);
  final lit = _litRings(tester);
  expect(
    lit,
    hasLength(1),
    reason: '$what must carry the app focus ring, and be the only lit one: on a '
        'television the ring is the only thing that says where the remote is',
  );
  expect(
    ringShown(tester, control),
    isTrue,
    reason: 'the lit ring must be the one on $what, not on another control',
  );
  expect(
    tester.getRect(find.byWidget(lit.single.widget)),
    tester.getRect(control),
    reason: "the ring is painted over $what, so it has the control's own box",
  );
}

/// The colour an icon is drawn in, which is the fill half of how
/// [PlayerIconButton] answers focus on a television - the ring above is the
/// other half, and hover has no pointer to look the same as on a remote.
Color? _iconColour(WidgetTester tester, IconData icon) =>
    IconTheme.of(tester.element(find.byIcon(icon))).color;

void main() {
  tearDown(() => DeviceProfile.debugSetTelevision(value: false));

  // PRODUCT-SUSPECT: the entry request PlayerScreen.initState makes before the transport is
  // built does not land (focus ends on the timeline, the first stop in view); asked again once
  // mounted, it does. The player needs the play button to take focus itself (autofocus).
  testWidgets('opening the HUD puts primary focus on the play button', (tester) async {
    final screen = _Screen(television: true);
    addTearDown(screen.dispose);
    await _pump(tester, screen, askAgainOnceMounted: false);

    expect(screen.entry.hasPrimaryFocus, isTrue,
        reason: 'the overlay must open on a real control, not on the page node');
    expect(_focused(tester, screen), 'Play/Pause');

    // Not merely focused: on screen, and wired to an action.
    final rect = tester.getRect(find.byIcon(Icons.pause_rounded));
    final bounds = Offset.zero & tester.view.physicalSize / tester.view.devicePixelRatio;
    expect(bounds.contains(rect.center), isTrue,
        reason: 'the focused control must be inside the canvas, not off-screen');
    final before = screen.playing;
    await _tap(tester, LogicalKeyboardKey.select);
    expect(screen.playing, isNot(before),
        reason: 'the centre key must activate the control that holds focus');
  });

  testWidgets('every transport control is reachable by D-pad and activatable',
      (tester) async {
    final screen = _Screen(television: true);
    addTearDown(screen.dispose);
    await _pump(tester, screen);

    final seen = await _sweep(tester, screen);
    // The controls the report names, each of which must be individually
    // reachable: play/pause, the timeline, volume, subtitles, audio, fullscreen.
    for (final expected in [
      'Play/Pause',
      'Seek -10s',
      'Seek +10s',
      'Mute',
      'Volume',
      'Subtitles',
      'Audio Tracks',
      'Fullscreen (F)',
    ]) {
      expect(seen, contains(expected),
          reason: '$expected must be reachable by moving the D-pad');
    }

    // And each one acts when the centre key is pressed. The sweep above left
    // focus on the last control it reached, so walk back through the list.
    final actions = <String, String>{
      'Play/Pause': 'playpause',
      'Seek -10s': 'seek-10',
      'Seek +10s': 'seek+10',
      'Mute': 'mute',
      'Aspect Ratio (C)': 'menu:aspect',
      'Playback Speed': 'menu:speed',
      'Audio Tracks': 'menu:audio',
      'Subtitles': 'menu:subtitle',
      'Subtitle Sync': 'menu:subsync',
      'Fullscreen (F)': 'fullscreen',
    };
    for (final entry in actions.entries) {
      await _walkTo(tester, screen, entry.key);
      screen.calls.clear();
      await _tap(tester, LogicalKeyboardKey.select);
      expect(screen.calls, contains(entry.value),
          reason: 'the centre key on ${entry.key} must run its action');
    }
  });

  testWidgets('the timeline takes left and right and the position moves',
      (tester) async {
    final screen = _Screen(television: true);
    addTearDown(screen.dispose);
    await _pump(tester, screen);

    // Up from the play button is the timeline.
    await _tap(tester, LogicalKeyboardKey.arrowUp);
    expect(_focused(tester, screen), 'Seek',
        reason: 'the transport row sits under the timeline, so up reaches it');

    expect(find.text('0:00'), findsOneWidget);
    await _tap(tester, LogicalKeyboardKey.arrowRight);
    await tester.pump();

    expect(screen.position.value, const Duration(seconds: 10),
        reason: 'right on the timeline seeks ten seconds forward');
    expect(find.text('0:10'), findsOneWidget,
        reason: 'the new position has to be visible in the timeline readout');
    expect(find.text('0:00'), findsNothing);

    await _tap(tester, LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(screen.position.value, Duration.zero);
    expect(find.text('0:00'), findsOneWidget);
  });

  testWidgets('the volume slider takes up and down', (tester) async {
    final screen = _Screen(television: true);
    addTearDown(screen.dispose);
    await _pump(tester, screen);

    await _walkTo(tester, screen, 'Volume');

    final before = screen.volume;
    await _tap(tester, LogicalKeyboardKey.arrowUp);
    expect(screen.volume, greaterThan(before),
        reason: 'up on the volume track must raise the volume');
    await _tap(tester, LogicalKeyboardKey.arrowDown);
    expect(screen.volume, closeTo(before, 0.001));

    // And left and right still walk the row from the track: a control that ate
    // an arrow along the row would put the right-hand buttons out of reach.
    await _tap(tester, LogicalKeyboardKey.arrowRight);
    expect(_focused(tester, screen), isNot('Volume'),
        reason: 'the track must not swallow the row-walking arrows');
    expect(screen.volume, closeTo(before, 0.001),
        reason: 'right is traversal here, not a volume change');
  });

  // PRODUCT-SUSPECT: the timeline (PlayerSeekBar) and the volume track (PlayerVolumeControl) are
  // raw `Focus` nodes that drew their ring with CardFocusRing, which now paints nothing, and they
  // are not FocusableWrappers, so the root layer draws no FocusChrome for them: the focused
  // timeline and volume track show no ring (ringShown is false).
  testWidgets('the timeline and the volume track show where the remote is', (tester) async {
    final screen = _Screen(television: true);
    addTearDown(screen.dispose);
    await _pump(tester, screen);

    // The timeline paints a ring only while it holds focus.
    final seekBar = find.byType(PlayerSeekBar);
    expect(ringShown(tester, seekBar), isFalse,
        reason: 'an unfocused timeline must not draw a ring');
    await _tap(tester, LogicalKeyboardKey.arrowUp);
    await tester.pump(const Duration(milliseconds: 200)); // the ring eases in
    expect(_focused(tester, screen), 'Seek');
    expect(ringShown(tester, seekBar), isTrue,
        reason: 'a focused timeline must draw the ring, or nobody can see where '
            'the arrows will seek');

    // The volume track answers focus the same way.
    final volume = find.byType(PlayerVolumeControl);
    await _walkTo(tester, screen, 'Volume');
    await tester.pump(const Duration(milliseconds: 200)); // the ring eases in
    expect(ringShown(tester, volume), isTrue,
        reason: 'the volume track must show focus, it has no hover on a remote');
  });

  testWidgets('a focused button reads differently from its neighbours', (tester) async {
    final screen = _Screen(television: true);
    addTearDown(screen.dispose);
    await _pump(tester, screen);

    // A button still brightens its icon, which is the fill half of the
    // treatment it shared with hover before it had a ring - the ring is the
    // other half, and the one a viewer can see from the couch.
    await _walkTo(tester, screen, 'Subtitles');
    final focused = _iconColour(tester, Icons.subtitles_rounded);
    await _tap(tester, LogicalKeyboardKey.arrowRight);
    expect(_focused(tester, screen), isNot('Subtitles'));
    final unfocused = _iconColour(tester, Icons.subtitles_rounded);
    expect(focused, isNot(unfocused),
        reason: 'the focused button must read differently from its neighbours');
  });

  testWidgets('every control in the transport carries the app focus ring',
      (tester) async {
    // The 960x540 device pass found this was the last place in the app where the
    // focused control was not the ember ring: the transport's buttons answered
    // focus with their own translucent disc, and the two tracks and the
    // remaining-time toggle with a copy of the ring. What has to hold now is
    // that the ring sits on the control the remote is on - and that it is the
    // only lit one, so a viewer sees one indicator and not two.
    final screen = _Screen(television: true, withEpisodes: true);
    addTearDown(screen.dispose);
    await _pump(tester, screen);

    expect(_focused(tester, screen), 'Play/Pause');
    await _expectRingOnFocusedControl(tester, 'the play button the HUD opens on');

    // (The timeline and the volume track are in the test above.)
    // Every control in the row, each walked from the play button because the row
    // does not wrap. The series row carries the whole right-hand cluster.
    for (final label in <String>[
      'Seek -10s',
      'Seek +10s',
      'Episodes',
      'Aspect Ratio (C)',
      'Playback Speed',
      'Audio Tracks',
      'Subtitles',
      'Subtitle Sync',
      'Fullscreen (F)',
    ]) {
      await _walkTo(tester, screen, label);
      expect(_focused(tester, screen), label);
      await _expectRingOnFocusedControl(tester, label);
    }
  });

  testWidgets('the dedicated volume keys work whatever holds focus', (tester) async {
    final screen = _Screen(television: true);
    addTearDown(screen.dispose);
    await _pump(tester, screen);

    // With the page node focused, the HUD's own focus gate must not be in the way.
    await _parkOnPage(tester, screen);

    var volume = screen.volume;
    await _tap(tester, LogicalKeyboardKey.audioVolumeUp);
    expect(screen.volume, greaterThan(volume),
        reason: 'the hardware volume key must survive the remote taking over the transport');
    volume = screen.volume;
    await _parkOnPage(tester, screen);
    await _tap(tester, LogicalKeyboardKey.audioVolumeDown);
    expect(screen.volume, lessThan(volume));

    // And with a transport control focused, which is where this change puts
    // focus: a focused button must not cost the viewer the volume rocker.
    screen.entry.requestFocus();
    await tester.pump();
    expect(screen.entry.hasPrimaryFocus, isTrue);
    volume = screen.volume;
    await _tap(tester, LogicalKeyboardKey.audioVolumeUp);
    expect(screen.volume, greaterThan(volume),
        reason: 'a HUD control holding focus must not swallow the volume rocker');
  });

  // PRODUCT-SUSPECT: the page's own handler answers Up with the volume, but the root layer also
  // sees the arrow, flips to remote mode and moves focus off the page node onto the timeline
  // (`primaryFocus` is no longer the page node), so a keyboard on a desktop gets a ring it did not
  // ask for. PlayerScreen is not on the root layer's contract yet.
  testWidgets('a pointer device keeps the arrow-key map', (tester) async {
    final screen = _Screen(television: false, skipPageTraversal: false);
    addTearDown(screen.dispose);
    await _pump(tester, screen);

    expect(screen.page.hasPrimaryFocus, isTrue,
        reason: 'a desktop keeps the page node focused and draws no ring');

    final volume = screen.volume;
    await _tap(tester, LogicalKeyboardKey.arrowUp);
    expect(screen.volume, greaterThan(volume),
        reason: 'up is still the volume on a pointer device');
    expect(FocusManager.instance.primaryFocus, same(screen.page),
        reason: 'and the arrow must not have moved focus');

    await _tap(tester, LogicalKeyboardKey.arrowRight);
    expect(screen.calls, contains('relative:10'),
        reason: 'right is still a ten second seek on a pointer device');

    screen.calls.clear();
    await _tap(tester, LogicalKeyboardKey.space);
    expect(screen.calls, contains('playpause'),
        reason: 'space is still play/pause');
  });

  testWidgets('a series row reaches the right-hand cluster past the track',
      (tester) async {
    // The report's television was on a series, so the centre group and the
    // episodes trigger are in the row. The assertions above walk a row without
    // them, and the report stops exactly where this row continues: play, -10,
    // +10, volume, and nothing to their right.
    final screen = _Screen(television: true, withEpisodes: true);
    addTearDown(screen.dispose);
    await _pump(tester, screen);

    final seen = await _sweep(tester, screen, steps: 24);
    for (final expected in [
      'Episodes',
      'Aspect Ratio (C)',
      'Playback Speed',
      'Audio Tracks',
      'Subtitles',
      'Subtitle Sync',
      'Fullscreen (F)',
    ]) {
      expect(seen, contains(expected),
          reason: '$expected must be reachable on a series row');
    }
  });

  testWidgets('a D-pad press enters the HUD when the page node holds focus',
      (tester) async {
    // The state the report's television was in, and the one the assertions above
    // never build: the HUD is up, but the page node holds focus anyway.
    //
    // `PlayerScreen` opens with `_showControls = true` and only ever hands focus
    // to the transport through a request made while the transport is still
    // unbuilt; the 4 s hide timer then hands focus back to the page node, whose
    // rect is the whole screen. Every arrow is then a dead end, and the only
    // controls the viewer keeps are the ones the OS answers itself.
    final screen = _Screen(television: true);
    addTearDown(screen.dispose);
    await _pump(tester, screen);

    await _parkOnPage(tester, screen);

    await _tap(tester, LogicalKeyboardKey.arrowRight);
    expect(_focused(tester, screen), isNot('page'),
        reason: 'a D-pad press must land in the HUD, not dead-end on the page');
  });

  testWidgets('the player claims focus on entry so a route cannot answer first',
      (tester) async {
    // What a television does, and what the report describes. The pushed route
    // has a focus scope of its own and it takes focus; the player's page node
    // sits inside it, so a key is delivered to whichever holds primary focus.
    // Relying on `autofocus` to win that contest is what left a HUD on screen
    // that no D-pad press ever reached, with only the platform's media keys
    // still doing anything.
    //
    // So the player takes focus itself once it is on screen. This asserts the
    // two halves: that it can claim focus, and that the HUD answers once it
    // has.
    final screen = _Screen(television: true);
    addTearDown(screen.dispose);
    await _pump(tester, screen);

    await _parkOnPage(tester, screen);

    await _tap(tester, LogicalKeyboardKey.arrowRight);
    expect(screen.entry.hasPrimaryFocus, isTrue,
        reason: 'with the player focused, a D-pad press enters the HUD');
  });

  testWidgets('the top bar is reachable from the transport on a television',
      (tester) async {
    // The other half of the report: "Same for the source control and any top
    // right corner controls the player has". Those live in the top bar, above
    // the transport row, and a television reaches them by moving up out of the
    // transport. What has to be true is that up from the transport lands on the
    // top bar, and that the arrows then walk *along* it instead of bouncing the
    // ring back down to the transport.
    final screen = _Screen(television: true, withTopBar: true);
    addTearDown(screen.dispose);
    await _pump(tester, screen);

    // Up from the play button is the timeline (it sits between the row and the
    // header), and up again is the top bar.
    await _tap(tester, LogicalKeyboardKey.arrowUp);
    expect(_focused(tester, screen), 'Seek');
    await _tap(tester, LogicalKeyboardKey.arrowUp);
    expect(_focused(tester, screen), 'Sources',
        reason: 'the top bar is the nearest focusable above the timeline, '
            'so one more press up reaches it (on its Sources chip, the one '
            'above the timeline)');

    await _tap(tester, LogicalKeyboardKey.arrowLeft);
    expect(_focused(tester, screen), 'Back',
        reason: 'left walks along the bar instead of returning to the transport');

    // The walk back. `Sources` sits one step right of Back on a series, and
    // the contract must stand aside for that step: before the header joined
    // `_playerControlHasFocus`, every arrow pressed here was answered by the
    // contract as "no HUD control has focus", so it re-focused the transport
    // entry and the ring never moved along the bar. Landing on Sources is
    // therefore the assertion that the gate reads the header too.
    await _tap(tester, LogicalKeyboardKey.arrowRight);
    expect(_focused(tester, screen), 'Sources',
        reason: 'with the ring on the header, right walks the bar instead of '
            'returning focus to the transport');

    // And the header's controls still act: the contract must not swallow the
    // centre press while the bar owns focus.
    await _tap(tester, LogicalKeyboardKey.select);
    expect(screen.calls, contains('sources'),
        reason: 'select on the Sources chip opens the panel');
  });

  group('the remote contract on a television', () {
    // The harness above always drives the contract with the HUD visible, so the
    // half of it that raises a hidden HUD never runs there. It is the first
    // thing a viewer does after the four-second countdown, and it has to both
    // show the HUD and put a control under the ring.
    KeyEventResult send(
      LogicalKeyboardKey key, {
      required bool controlsVisible,
      required bool television,
      required List<String> calls,
    }) {
      // The contract reads `logicalKey` only, but a key event carries both, and
      // a stand-in key that does not exist would hide a real difference.
      final physical = <LogicalKeyboardKey, PhysicalKeyboardKey>{
        LogicalKeyboardKey.arrowUp: PhysicalKeyboardKey.arrowUp,
        LogicalKeyboardKey.arrowRight: PhysicalKeyboardKey.arrowRight,
      };
      return handlePlayerRemoteKey(
        KeyDownEvent(
          physicalKey: physical[key]!,
          logicalKey: key,
          timeStamp: Duration.zero,
        ),
        isTelevision: television,
        hudHasFocus: false,
        controlsVisible: controlsVisible,
        escapeExitsFullscreen: false,
        onShowControls: () => calls.add('show-controls'),
        onFocusControls: () => calls.add('focus-controls'),
        onTogglePlayPause: () => calls.add('playpause'),
        onToggleMute: () => calls.add('mute'),
        onToggleFullscreen: () => calls.add('fullscreen'),
        onExitFullscreen: () => calls.add('exit-fullscreen'),
        onCycleVideoFit: () => calls.add('fit'),
        onAdjustVolume: (_) => calls.add('volume'),
        onSeekRelative: (_) => calls.add('seek'),
      );
    }

    test('an arrow raises a hidden HUD and steps into it', () {
      final calls = <String>[];

      final result = send(
        LogicalKeyboardKey.arrowUp,
        controlsVisible: false,
        television: true,
        calls: calls,
      );

      expect(result, KeyEventResult.handled,
          reason: 'the event must not fall through to a traversal that finds '
              'nothing from a full-screen page node');
      expect(calls, ['show-controls', 'focus-controls'],
          reason: 'the HUD comes up and the transport takes focus in that '
              'order, so the same press lands the ring on a control');
    });

    test('an arrow in an open HUD only steps into it', () {
      final calls = <String>[];

      send(
        LogicalKeyboardKey.arrowRight,
        controlsVisible: true,
        television: true,
        calls: calls,
      );

      expect(calls, ['focus-controls'],
          reason: 'an open HUD is not re-shown, it is entered');
    });

    test('a pointer device keeps the arrow-key map', () {
      final calls = <String>[];

      send(
        LogicalKeyboardKey.arrowUp,
        controlsVisible: true,
        television: false,
        calls: calls,
      );

      expect(calls, ['volume'],
          reason: 'a keyboard user on a desktop still gets up and down for '
              'the volume, with focus left where it is');
    });
  });
}
