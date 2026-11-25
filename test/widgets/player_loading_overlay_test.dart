/// Guards the two controls a dead stream leaves a television viewer.
///
/// Reported on the 1.5.5 build (960x540 dp, Chromecast with Google TV): the
/// player raised its "This stream is not responding" overlay, and neither escape
/// action took the ring nor answered the centre button (`accent_px=0`), so a
/// viewer whose source had died had no remote way out of the overlay or onto
/// another source.
///
/// Both buttons were Material buttons, which *are* focusable — the defect was
/// that nothing ever moved focus onto them, and that the player's own shortcuts
/// answered every key before the focus system saw it. The gate that stands those
/// shortcuts down knew only about the transport bar; the overlay is outside it,
/// so the arrows and the centre button were consumed by the player itself. The
/// overlay now takes focus when it appears, and the gate asks about both anchors.
///
/// `PlayerScreen` cannot be pumped — it owns a `media_kit` `Player` — so this
/// file takes the shipped halves whole: `PlayerLoadingOverlay`, which is the
/// overlay's own widget, and `handlePlayerRemoteKey`, which is the shipped
/// contract. Only the page skeleton between them is mirrored, and those ~15 lines
/// are where the defect was.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zplay/dpad/focus_chrome.dart';
import 'package:zplay/widgets/common/pill_button.dart';
import 'package:zplay/services/theme/design_tokens.dart';
import 'package:zplay/widgets/common/focusable_card.dart';
import 'package:zplay/widgets/player/player_loading_overlay.dart';
import 'package:zplay/widgets/player/player_remote_keys.dart';

import '../dpad/support/focus_probe.dart';
import '../support/tv_nav_harness.dart';

/// Whether any control on screen is drawing its focus ring.
///
/// The assertion this whole file turns on: on a television a control that cannot
/// show where the remote is, is a control the user cannot find.
bool _focusedRing(WidgetTester tester) => find
    .byType(FocusChrome)
    .evaluate()
    .any((e) => ((e.widget as FocusChrome).progress?.value ?? 0) > 0);

/// The primary action: the dialog's first app button (solid white).
Finder _filledAction() => find.byType(PillButton).first;

/// The colour of the ring drawn over [control], or null when it shows none.
Color? _ringColour(WidgetTester tester, Finder control) {
  if (!ringShown(tester, control)) return null;
  final Element element = control.evaluate().first;
  final chromes = <FocusChrome>[];
  element.visitAncestorElements((e) {
    if (e.widget is FocusChrome) chromes.add(e.widget as FocusChrome);
    return true;
  });
  void down(Element e) {
    if (e.widget is FocusChrome) chromes.add(e.widget as FocusChrome);
    e.visitChildElements(down);
  }

  down(element);
  return chromes
      .firstWhere((c) => (c.progress?.value ?? 0) > 0)
      .color;
}

/// The fill the filled action is painted with.
///
/// The primary is the app's solid white button, so its fill is the text
/// primary colour - the colour the ring has to separate from.
Color _filledActionFill(WidgetTester tester) {
  final BuildContext context = tester.element(_filledAction());
  return ZplayTokens.of(context).textPrimary;
}

/// The primary's label: the ring is drawn around it, inside the button.
Finder _filledActionLabel() =>
    find.descendant(of: _filledAction(), matching: find.byType(Text)).first;

/// The quiet "Go back" action's own focus target.
Finder _quietGoBack() => find.ancestor(
  of: find.text('Go back'),
  matching: find.byType(FocusableCard),
);

const String _message =
    'This stream is not responding - the source may be expired.';

/// The overlay as the screen builds it, with both actions recorded.
Widget _overlay({
  required FocusNode entry,
  required void Function(String) onAction,
  Key? key,
  bool stalled = true,
}) {
  return PlayerLoadingOverlay(
    key: key,
    message: _message,
    stalled: stalled,
    entryFocusNode: entry,
    onChooseSource: () => onAction('choose-source'),
    onGoBack: () => onAction('go-back'),
  );
}

void main() {
  late FocusNode entry;

  setUp(() {
    entry = FocusNode(debugLabel: 'PlayerStallChooseSource');
  });

  tearDown(() {
    entry.dispose();
  });

  testWidgets('a stall lands the remote on "Choose another source"', (
    tester,
  ) async {
    final actions = <String>[];

    await pumpTelevision(tester, _overlay(entry: entry, onAction: actions.add));

    expect(
      entry.hasPrimaryFocus,
      isTrue,
      reason:
          'the overlay is the only way off a dead source, so it has to take '
          'focus itself: the page underneath it holds the D-pad otherwise',
    );
    await tester.pump(tvSettleStep); // the ring eases in
    expect(
      _focusedRing(tester),
      isTrue,
      reason:
          'a remote user has to see which action the centre button will take',
    );
  });

  testWidgets('the centre button takes the action that holds focus', (
    tester,
  ) async {
    final actions = <String>[];

    await pumpTelevision(tester, _overlay(entry: entry, onAction: actions.add));
    await pressDpad(tester, LogicalKeyboardKey.select);

    expect(
      actions,
      ['choose-source'],
      reason:
          'the centre button has to reach the source picker, or a dead '
          'stream is still a dead end',
    );
  });

  testWidgets('an arrow reaches the second action and activates it', (
    tester,
  ) async {
    final actions = <String>[];

    await pumpTelevision(tester, _overlay(entry: entry, onAction: actions.add));
    await pressDpad(tester, LogicalKeyboardKey.arrowRight);
    expectFocusHeld(
      tester,
      reason: 'right from the first action must land on one',
    );
    expect(
      focusedId(tester),
      'Go back',
      reason: 'the two actions are one row: the arrows move between them',
    );

    await pressDpad(tester, LogicalKeyboardKey.select);
    expect(actions, ['go-back']);
  });

  testWidgets('the ring separates from the filled action it marks', (
    tester,
  ) async {
    await pumpTelevision(tester, _overlay(entry: entry, onAction: (_) {}));
    await tester.pump(tvSettleStep); // the ring eases in

    // Drawn is not the same as visible. The filled action's own fill is the
    // accent, so an accent ring painted on it is the same colour as the shape it
    // marks, and the sweep reported exactly that: "the ember ring is painted over
    // an accent-tinted pill and the two read as one shape". The two have to be
    // different colours to be distinguishable, the same rule the See All pills
    // were held to.
    expect(
      _ringColour(tester, _filledActionLabel()),
      allOf(isNotNull, isNot(_filledActionFill(tester))),
      reason: 'the ring has to be visible against the fill it is drawn on',
    );

    // The neighbour is the control that already read clearly, and it keeps the
    // app's one accent ring: only the button the ring could not be seen on
    // changed, and both buttons' sizes, fills and hit targets are untouched.
    await pressDpad(tester, LogicalKeyboardKey.arrowRight);
    final BuildContext context = tester.element(_quietGoBack());
    expect(
      _ringColour(tester, find.text('Go back')),
      Theme.of(context).colorScheme.primary,
      reason:
          'the outlined action still wears the accent every other control '
          'in the app is marked with',
    );
  });

  testWidgets('the overlay ring is painted over the button, not around it', (
    tester,
  ) async {
    await pumpTelevision(tester, _overlay(entry: entry, onAction: (_) {}));

    final Rect ring = tester.getRect(
      find.descendant(
        of: _filledAction(),
        matching: find.byType(FocusChrome),
      ),
    );
    final Rect button = tester.getRect(_filledAction());
    expect(
      ring.size,
      button.size,
      reason:
          'the ring has to hug the button it marks; a wrapper that grew the '
          'control would also re-flow the overlay when focus arrived',
    );
  });

  group('the player stands its shortcuts down for the overlay', () {
    /// The page skeleton, mirroring `PlayerScreen`'s ~15 lines.
    ///
    /// [widenedGate] selects the gate the contract is given: `true` is the
    /// shipped one, which asks whether the overlay's actions hold focus as well
    /// as the transport bar.
    Widget page({
      required GlobalKey overlayKey,
      required FocusNode pageNode,
      required bool widenedGate,
      required void Function(String) onShortcut,
      required void Function(String) onAction,
    }) {
      return Focus(
        focusNode: pageNode,
        autofocus: true,
        onKeyEvent: (node, event) => handlePlayerRemoteKey(
          event,
          isTelevision: true,
          hudHasFocus:
              widenedGate &&
              focusedElementIsUnder(
                focused: FocusManager.instance.primaryFocus?.context,
                ancestor: overlayKey.currentContext,
              ),
          controlsVisible: true,
          escapeExitsFullscreen: false,
          onShowControls: () => onShortcut('show-controls'),
          onFocusControls: () => onShortcut('focus-controls'),
          onTogglePlayPause: () => onShortcut('play-pause'),
          onToggleMute: () => onShortcut('mute'),
          onToggleFullscreen: () => onShortcut('fullscreen'),
          onExitFullscreen: () => onShortcut('exit-fullscreen'),
          onCycleVideoFit: () => onShortcut('fit'),
          onAdjustVolume: (_) => onShortcut('volume'),
          onSeekRelative: (_) => onShortcut('seek'),
        ),
        child: _overlay(key: overlayKey, entry: entry, onAction: onAction),
      );
    }

    testWidgets('the centre button reaches the focused action, not the HUD', (
      tester,
    ) async {
      final overlayKey = GlobalKey();
      final pageNode = FocusNode(debugLabel: 'PlayerPage');
      addTearDown(pageNode.dispose);
      final shortcuts = <String>[];
      final actions = <String>[];

      await pumpTelevision(
        tester,
        page(
          overlayKey: overlayKey,
          pageNode: pageNode,
          widenedGate: true,
          onShortcut: shortcuts.add,
          onAction: actions.add,
        ),
      );
      expect(entry.hasPrimaryFocus, isTrue);

      await pressDpad(tester, LogicalKeyboardKey.select);

      expect(
        shortcuts,
        isEmpty,
        reason:
            'the shortcut gate has to stand down while a control other than '
            'the transport holds focus',
      );
      expect(actions, ['choose-source']);
    });

    testWidgets('an arrow moves focus inside the overlay instead of the HUD', (
      tester,
    ) async {
      final overlayKey = GlobalKey();
      final pageNode = FocusNode(debugLabel: 'PlayerPage');
      addTearDown(pageNode.dispose);
      final shortcuts = <String>[];
      final actions = <String>[];

      await pumpTelevision(
        tester,
        page(
          overlayKey: overlayKey,
          pageNode: pageNode,
          widenedGate: true,
          onShortcut: shortcuts.add,
          onAction: actions.add,
        ),
      );

      await pressDpad(tester, LogicalKeyboardKey.arrowRight);

      expect(shortcuts, isEmpty);
      expect(focusedId(tester), 'Go back');
    });
  });
}
