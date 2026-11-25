import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../dpad/focus_theme.dart';
import '../../dpad/focusable_wrapper.dart';
import '../../dpad/input_mode_tracker.dart';
import '../../services/layout/form_factor.dart';

/// What a card needs to know about how it is currently being pointed at.
///
/// [hovered] and [focused] are deliberately separate: a design may want to
/// answer them differently, and the ring is drawn for focus only. Most cards
/// want [highlighted], which is the union — a D-pad user and a mouse user should
/// both see the card they are on.
@immutable
class CardInteraction {
  const CardInteraction({
    required this.hovered,
    required this.focused,
    required this.pressed,
  });

  final bool hovered;
  final bool focused;
  final bool pressed;

  /// True when either input family is pointing at this card. Use this for lift,
  /// zoom and poster brightening so pointer and D-pad behave identically.
  bool get highlighted => hovered || focused;

  static const CardInteraction idle = CardInteraction(
    hovered: false,
    focused: false,
    pressed: false,
  );
}

/// The one control primitive: pointer (hover, press, tap, cursor) plus the D-pad.
///
/// Focus, the ring, select/long-press keys and scrolling into view belong to the root D-pad
/// layer (`lib/dpad`, ported from VyseTV) through [FocusableWrapper]; this widget adds what a
/// pointer needs. [builder] draws the card from [CardInteraction], where `focused` is only
/// true while a remote or keyboard is in charge. The ring takes the corners of what [builder]
/// draws unless [focusRadius] says otherwise.
class FocusableCard extends StatefulWidget {
  const FocusableCard({
    super.key,
    required this.builder,
    this.onTap,
    this.onLongPress,
    this.autofocus = false,
    this.autofocusFallback = false,
    this.railEntry = false,
    this.enabled = true,
    this.cursor = SystemMouseCursors.click,
    this.focusNode,
    this.focusRadius,
    this.focusScale = 1,
    this.focusInset = EdgeInsets.zero,
    this.focusGlow = false,
  });

  final Widget Function(BuildContext context, CardInteraction state) builder;

  /// A tap, and OK on a remote.
  final VoidCallback? onTap;

  /// Holding OK (or the remote's Menu key). Pointer long presses stay with whoever handles them.
  final VoidCallback? onLongPress;

  /// Take focus when first shown, if nothing else has it.
  final bool autofocus;

  /// Where a D-pad lands when the page opens and nothing on it has [autofocus].
  final bool autofocusFallback;

  /// Where a D-pad lands when it enters this control's row from across it (a tab strip).
  final bool railEntry;

  /// Whether this card can be focused and activated. A disabled card still swallows taps.
  final bool enabled;
  final MouseCursor cursor;

  /// Supply one only to move focus here from code.
  final FocusNode? focusNode;

  /// The ring's corner radius; null takes the shape [builder] draws.
  final double? focusRadius;

  /// How much the card grows while focused (1 = not at all). Paint only.
  final double focusScale;

  /// How far inside the card's edges the ring sits; negative draws outside.
  final EdgeInsets focusInset;

  /// The soft glow around the ring. Off by default: a glow reads as a ghost border.
  final bool focusGlow;

  @override
  State<FocusableCard> createState() => _FocusableCardState();
}

class _FocusableCardState extends State<FocusableCard> {
  bool _hovered = false;
  bool _focused = false;
  bool _pressed = false;

  void _activate() {
    if (!widget.enabled) return;
    if (!kIsWeb &&
        !FormFactorService.hasRemoteInput &&
        defaultTargetPlatform != TargetPlatform.windows &&
        defaultTargetPlatform != TargetPlatform.macOS &&
        defaultTargetPlatform != TargetPlatform.linux) {
      HapticFeedback.selectionClick();
    }
    widget.onTap?.call();
  }

  void _set(void Function() change) {
    if (mounted) setState(change);
  }

  @override
  Widget build(BuildContext context) {
    final focusShown = _focused && InputModeTracker.isKeyboardMode(context);
    final enabled = widget.enabled;
    return FocusableWrapper(
      focusNode: widget.focusNode,
      autofocus: widget.autofocus,
      autofocusFallback: widget.autofocusFallback,
      railEntry: widget.railEntry,
      canRequestFocus: enabled && (widget.onTap != null || widget.onLongPress != null),
      onSelect: enabled && widget.onTap != null ? _activate : null,
      onLongPress: widget.onLongPress,
      enableLongPress: widget.onLongPress != null,
      onFocusChange: (focused) => _set(() => _focused = focused),
      borderRadius: widget.focusRadius ?? FocusTheme.defaultBorderRadius,
      matchChildShape: widget.focusRadius == null,
      disableScale: widget.focusScale == 1,
      focusScale: widget.focusScale,
      focusInset: widget.focusInset,
      useFocusGlow: widget.focusGlow,
      child: MouseRegion(
        cursor: enabled ? widget.cursor : MouseCursor.defer,
        onEnter: (_) => _set(() => _hovered = true),
        onExit: (_) => _set(() {
          _hovered = false;
          _pressed = false;
        }),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) => _set(() => _pressed = true),
          onTapCancel: () => _set(() => _pressed = false),
          onTapUp: (_) => _set(() => _pressed = false),
          onTap: _activate,
          child: widget.builder(
            context,
            CardInteraction(hovered: _hovered, focused: focusShown, pressed: _pressed),
          ),
        ),
      ),
    );
  }
}

/// Kept so existing call sites compile: the ring is now drawn by the root D-pad layer
/// ([FocusableCard] > [FocusableWrapper] > `FocusChrome`), so this paints nothing. Call sites are
/// removed in the Stage 1 sweep and this class goes with the last one.
class CardFocusRing extends StatelessWidget {
  const CardFocusRing({
    super.key,
    required this.focused,
    required this.radius,
    required this.child,
    this.color,
  });

  final bool focused;
  final BorderRadius radius;
  final Widget child;
  final Color? color;

  @override
  Widget build(BuildContext context) => child;
}
