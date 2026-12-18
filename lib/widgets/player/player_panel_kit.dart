// Adapted from VyseTV (GPL-3.0, Ayman): lib/screens/player/player_menus.dart
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/theme/design_tokens.dart';
import '../common/focusable_card.dart';
import 'player_glass.dart';

/// The smallest a remote or finger target in the panel gets.
const double kPanelTarget = 44;

TextStyle _label(bool selected) => ZplayType.label
    .copyWith(size: 14, weight: selected ? FontWeight.w600 : FontWeight.w500)
    .toStyle(color: selected ? PlayerTheme.ink : PlayerTheme.inkMuted);

/// One choice in a list: label, an optional value on the right, and a check
/// mark that tells a viewer on a remote which option is live.
class PanelRow extends StatelessWidget {
  const PanelRow({
    super.key,
    required this.label,
    this.value,
    this.icon,
    this.selected = false,
    this.focusNode,
    required this.onTap,
  });

  final String label;
  final String? value;
  final IconData? icon;
  final bool selected;

  /// To send focus back to this row from code (a modal it opened closing).
  final FocusNode? focusNode;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Semantics(
      container: true,
      button: true,
      selected: selected,
      excludeSemantics: true,
      label: value == null ? label : '$label, $value',
      onTap: onTap,
      child: FocusableInkWell(
        focusNode: focusNode,
        borderRadius: BorderRadius.circular(ZplayLookRadius.control),
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: kPanelTarget),
          padding: const EdgeInsets.symmetric(
            horizontal: ZplaySpacing.s12,
            vertical: ZplaySpacing.s8,
          ),
          decoration: BoxDecoration(
            color: selected ? tokens.fillStrong : Colors.transparent,
            borderRadius: BorderRadius.circular(ZplayLookRadius.control),
          ),
          child: Row(
            children: [
              if (icon != null) ...[
                Icon(
                  icon,
                  size: 18,
                  color: selected ? PlayerTheme.ink : PlayerTheme.inkMuted,
                ),
                const SizedBox(width: ZplaySpacing.s12),
              ],
              Expanded(child: Text(label, style: _label(selected))),
              if (value != null) ...[
                const SizedBox(width: ZplaySpacing.s8),
                Flexible(
                  child: Text(
                    value!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: ZplayType.caption.toStyle(
                      color: PlayerTheme.inkSubtle,
                    ),
                  ),
                ),
              ],
              if (selected) ...[
                const SizedBox(width: ZplaySpacing.s8),
                Icon(Icons.check_rounded, size: 18, color: PlayerTheme.accent),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// A small overline above a group of rows.
class PanelCaption extends StatelessWidget {
  const PanelCaption(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(
      ZplaySpacing.s12,
      ZplaySpacing.s16,
      ZplaySpacing.s12,
      ZplaySpacing.s8,
    ),
    child: Text(
      text,
      style: ZplayType.overline
          .copyWith(size: 10.5, weight: FontWeight.w700)
          .toStyle(color: PlayerTheme.inkSubtle),
    ),
  );
}

bool _isStep(KeyEvent e) => e is KeyDownEvent || e is KeyRepeatEvent;

/// A row of choices that is one focus stop. Left and Right move a cursor
/// between them, Enter commits it. Up and Down are not consumed.
class PanelSegments<T> extends StatefulWidget {
  const PanelSegments({
    super.key,
    required this.options,
    required this.value,
    required this.onChanged,
  });

  final List<(T, String)> options;
  final T value;
  final ValueChanged<T> onChanged;

  @override
  State<PanelSegments<T>> createState() => _PanelSegmentsState<T>();
}

class _PanelSegmentsState<T> extends State<PanelSegments<T>> {
  late int _cursor = _valueIndex;

  int get _valueIndex {
    final at = widget.options.indexWhere((o) => o.$1 == widget.value);
    return at < 0 ? 0 : at;
  }

  @override
  void didUpdateWidget(PanelSegments<T> old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value) _cursor = _valueIndex;
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final key = event.logicalKey;
    if (key != LogicalKeyboardKey.arrowLeft &&
        key != LogicalKeyboardKey.arrowRight) {
      return KeyEventResult.ignored;
    }
    if (!_isStep(event)) return KeyEventResult.handled;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final step =
        (key == LogicalKeyboardKey.arrowRight ? 1 : -1) * (rtl ? -1 : 1);
    setState(() {
      _cursor = (_cursor + step).clamp(0, widget.options.length - 1);
    });
    return KeyEventResult.handled;
  }

  void _commit(int at) {
    setState(() => _cursor = at);
    widget.onChanged(widget.options[at].$1);
  }

  @override
  Widget build(BuildContext context) {
    final lit = _valueIndex;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: _onKey,
      onFocusChange: (focused) {
        if (!focused && mounted) setState(() => _cursor = _valueIndex);
      },
      child: FocusableCard(
        focusRadius: ZplayLookRadius.control,
        onTap: () => _commit(_cursor),
        builder: (context, state) {
          final tokens = context.tokens;
          return Container(
          constraints: const BoxConstraints(minHeight: kPanelTarget),
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: tokens.fill,
            borderRadius: BorderRadius.circular(ZplayLookRadius.control),
          ),
          child: Row(
            children: [
              for (var i = 0; i < widget.options.length; i++)
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _commit(i),
                    child: Container(
                      alignment: Alignment.center,
                      constraints: const BoxConstraints(
                        minHeight: kPanelTarget - 6,
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: ZplaySpacing.s4,
                      ),
                      decoration: BoxDecoration(
                        color: i == lit ? tokens.fillStrong : null,
                        borderRadius: BorderRadius.circular(
                          ZplayLookRadius.inside(ZplayLookRadius.control, 3),
                        ),
                        border: Border.all(
                          color: i == _cursor && state.focused
                              ? PlayerTheme.accent
                              : Colors.transparent,
                        ),
                      ),
                      child: Text(
                        widget.options[i].$2,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: _label(i == lit),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
        },
      ),
    );
  }
}

/// Label on one side; minus, value, plus on the other. One focus stop: Left
/// steps down, Right steps up (mirrored in RTL), Enter resets. Up and Down are
/// not consumed.
class PanelStepper extends StatelessWidget {
  const PanelStepper({
    super.key,
    required this.label,
    required this.valueText,
    required this.onMinus,
    required this.onPlus,
    this.onReset,
  });

  final String label;
  final String valueText;
  final VoidCallback onMinus;
  final VoidCallback onPlus;
  final VoidCallback? onReset;

  KeyEventResult _onKey(BuildContext context, KeyEvent event) {
    final key = event.logicalKey;
    if (key != LogicalKeyboardKey.arrowLeft &&
        key != LogicalKeyboardKey.arrowRight) {
      return KeyEventResult.ignored;
    }
    if (!_isStep(event)) return KeyEventResult.handled;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final left = key == LogicalKeyboardKey.arrowLeft;
    (left != rtl ? onMinus : onPlus)();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (_, e) => _onKey(context, e),
      child: FocusableCard(
        focusRadius: ZplayLookRadius.control,
        onTap: onReset ?? () {},
        builder: (context, state) => Container(
          constraints: const BoxConstraints(minHeight: kPanelTarget),
          padding: const EdgeInsets.symmetric(horizontal: ZplaySpacing.s12),
          child: Row(
            children: [
              Expanded(child: Text(label, style: _label(false))),
              _StepButton(icon: Icons.remove_rounded, onTap: onMinus),
              ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 64),
                child: Text(
                  valueText,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  style: ZplayType.label.toStyle(
                    color: PlayerTheme.ink,
                    tabular: true,
                  ),
                ),
              ),
              _StepButton(icon: Icons.add_rounded, onTap: onPlus),
              // Touch and mouse reset; a remote resets with Enter, so this is
              // not a focus stop.
              if (onReset != null)
                _StepButton(
                  icon: Icons.restart_alt_rounded,
                  onTap: onReset!,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StepButton extends StatelessWidget {
  const _StepButton({required this.icon, required this.onTap});

  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: onTap,
    child: SizedBox(
      width: kPanelTarget,
      height: kPanelTarget,
      child: Center(
        child: Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: context.tokens.fillStrong,
          ),
          child: Icon(icon, size: 18, color: PlayerTheme.ink),
        ),
      ),
    ),
  );
}

/// A labelled on/off switch row. Enter flips it.
class PanelToggle extends StatelessWidget {
  const PanelToggle({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    void flip() => onChanged(!value);
    return Semantics(
      container: true,
      toggled: value,
      excludeSemantics: true,
      label: label,
      onTap: flip,
      child: FocusableInkWell(
        borderRadius: BorderRadius.circular(ZplayLookRadius.control),
        onTap: flip,
        child: Container(
          constraints: const BoxConstraints(minHeight: kPanelTarget),
          padding: const EdgeInsets.symmetric(
            horizontal: ZplaySpacing.s12,
            vertical: ZplaySpacing.s8,
          ),
          child: Row(
            children: [
              Expanded(child: Text(label, style: _label(value))),
              const SizedBox(width: ZplaySpacing.s8),
              AnimatedContainer(
                duration: ZplayMotion.of(context, ZplayMotion.fast),
                width: 40,
                height: 22,
                padding: const EdgeInsets.all(2),
                alignment: value
                    ? AlignmentDirectional.centerEnd
                    : AlignmentDirectional.centerStart,
                decoration: BoxDecoration(
                  color: value ? PlayerTheme.accent : tokens.fillStrong,
                  borderRadius: ZplayRadius.fullAll,
                ),
                child: Container(
                  width: 18,
                  height: 18,
                  decoration: BoxDecoration(
                    color: PlayerTheme.ink,
                    shape: BoxShape.circle,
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
