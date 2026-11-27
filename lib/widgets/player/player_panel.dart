// Adapted from VyseTV (GPL-3.0, Ayman): lib/screens/player/player_menus.dart
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../dpad/dpad_traversal.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../l10n/l10n.dart';
import '../../services/theme/design_tokens.dart';
import '../common/focusable_card.dart';
import 'player_glass.dart';
import 'player_panel_controller.dart';

/// The panel's tabs, in the order the strip shows them.
enum PlayerPanelTab {
  speed(Icons.speed_rounded),
  audio(Icons.audiotrack_rounded),
  subtitles(Icons.subtitles_rounded),
  sources(Icons.dns_rounded),
  episodes(Icons.video_library_rounded),
  picture(Icons.aspect_ratio_rounded);

  const PlayerPanelTab(this.icon);

  final IconData icon;

  String label(BuildContext context) {
    final AppLocalizations l = l10nOf(context);
    return switch (this) {
      speed => l.playerPanelSpeed,
      audio => l.playerPanelAudio,
      subtitles => l.playerPanelSubtitles,
      sources => l.playerPanelSources,
      episodes => l.playerPanelEpisodes,
      picture => l.playerPanelPicture,
    };
  }
}

/// How wide the panel is in a box [box] big: VyseTV's `sideMenuWidth`, and the
/// whole width less a 10 dp margin each side on a phone held upright.
double panelWidthFor(Size box) {
  final w = box.width;
  if (w < 640) return w - 20;
  return math.min(460, math.max(360, w * .41));
}

/// Swaps [child] when [index] changes, sliding it in from the side the new
/// index lies on. Reduced motion swaps with no transition at all.
class PanelSlide extends StatefulWidget {
  const PanelSlide({super.key, required this.index, required this.child});

  final int index;
  final Widget child;

  @override
  State<PanelSlide> createState() => _PanelSlideState();
}

class _PanelSlideState extends State<PanelSlide> {
  double _way = 1;

  @override
  void didUpdateWidget(PanelSlide old) {
    super.didUpdateWidget(old);
    if (old.index != widget.index) _way = widget.index > old.index ? 1 : -1;
  }

  @override
  Widget build(BuildContext context) {
    final duration = ZplayMotion.of(context, const Duration(milliseconds: 280));
    final keyed = KeyedSubtree(
      key: ValueKey(widget.index),
      child: widget.child,
    );
    if (duration == Duration.zero) return keyed;
    final textDirection = Directionality.of(context);
    return AnimatedSwitcher(
      duration: duration,
      switchInCurve: const Cubic(.22, 1, .36, 1),
      switchOutCurve: Curves.easeOut,
      layoutBuilder: (current, previous) => Stack(
        fit: StackFit.passthrough,
        clipBehavior: Clip.hardEdge,
        children: [
          for (final p in previous)
            Positioned.fill(child: p),
          ?current,
        ],
      ),
      transitionBuilder: (child, a) {
        final arriving = child.key == ValueKey(widget.index);
        return FadeTransition(
          opacity: a,
          child: SlideTransition(
            textDirection: textDirection,
            position: Tween(
              begin: Offset(.06 * _way * (arriving ? 1 : -1), 0),
              end: Offset.zero,
            ).animate(a),
            child: child,
          ),
        );
      },
      child: keyed,
    );
  }
}

/// The right-edge tabbed panel over the picture. Mount it once over the page;
/// it draws nothing while [controller] is closed. It never resizes the page.
///
/// [paneBuilder] gets a bounded box and scrolls itself. Focus: opening lands on
/// the selected tab; Left and Right on the strip move between tabs and select
/// the one that takes focus; Down enters the pane's first row and Up from it
/// returns to the strip. Back is the screen's.
class PlayerPanel extends StatefulWidget {
  const PlayerPanel({
    super.key,
    required this.controller,
    required this.paneBuilder,
    required this.tabs,
    this.heading,
    this.subheading,
    required this.onClose,
  });

  final PlayerPanelController controller;
  final Widget Function(BuildContext, PlayerPanelTab) paneBuilder;
  final Set<PlayerPanelTab> tabs;
  final String? heading;
  final String? subheading;
  final VoidCallback onClose;

  /// Whether the ring is on the tab strip of the panel around [context]. A pane
  /// that lands focus on an inner row when it arrives leaves it alone if so:
  /// the viewer is walking the strip.
  static bool stripFocused(BuildContext context) {
    final state = context.findAncestorStateOfType<_PlayerPanelState>();
    return state != null && state._tabNodes.values.any((n) => n.hasFocus);
  }

  @override
  State<PlayerPanel> createState() => _PlayerPanelState();
}

class _PlayerPanelState extends State<PlayerPanel> {
  final Map<PlayerPanelTab, FocusNode> _tabNodes = {
    for (final t in PlayerPanelTab.values)
      t: FocusNode(debugLabel: 'PanelTab.${t.name}'),
  };
  final FocusNode _close = FocusNode(debugLabel: 'PanelClose');
  final FocusNode _pane = FocusNode(
    debugLabel: 'PanelPane',
    canRequestFocus: false,
    skipTraversal: true,
  );
  bool _wasOpen = false;

  List<PlayerPanelTab> get _visible => [
    for (final t in PlayerPanelTab.values)
      if (widget.tabs.contains(t)) t,
  ];

  PlayerPanelTab? get _current {
    final tab = widget.controller.tab;
    if (tab == null) return null;
    final visible = _visible;
    if (visible.isEmpty) return null;
    return visible.contains(tab) ? tab : visible.first;
  }

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onController);
    _wasOpen = widget.controller.isOpen;
    if (_wasOpen) _focusSelectedTab();
  }

  @override
  void didUpdateWidget(PlayerPanel old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_onController);
      widget.controller.addListener(_onController);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onController);
    for (final n in _tabNodes.values) {
      n.dispose();
    }
    _close.dispose();
    _pane.dispose();
    super.dispose();
  }

  void _onController() {
    final open = widget.controller.isOpen;
    if (open == _wasOpen) {
      if (open) _followSelectedTab();
      return;
    }
    _wasOpen = open;
    if (open) {
      _focusSelectedTab();
    } else {
      _returnFocus();
    }
  }

  /// A tab switched from code (a dock tool pressed while open) while the ring
  /// stands on another tab or in the outgoing pane: the ring moves to the selected one, so the strip
  /// never shows one tab selected and another focused.
  void _followSelectedTab() {
    final tab = _current;
    if (tab == null) return;
    final strayTab = _tabNodes.entries.any(
      (e) => e.key != tab && e.value.hasPrimaryFocus,
    );
    // A row of the outgoing pane goes with it; leaving the ring there lets the
    // D-pad layer heal it onto the old tab, which would select it again.
    if (!strayTab && !_pane.hasFocus) return;
    final node = _tabNodes[tab]!;
    if (node.context != null) Dpad.giveFocus(node);
  }

  void _focusSelectedTab() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final tab = _current;
      if (tab == null || !widget.controller.isOpen) return;
      if (_pane.hasFocus || _close.hasFocus) return;
      final node = _tabNodes[tab]!;
      if (node.context != null) Dpad.giveFocus(node);
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  /// Hands focus back to whatever opened the panel, once the frame that removes
  /// the panel is done. If that control is gone or not yet focusable (the HUD
  /// is still outside the traversal) the opener is left for the screen to claim.
  void _returnFocus() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final opener = widget.controller.opener;
      if (opener == null || opener.context == null) return;
      if (!opener.canRequestFocus) return;
      // As the D-pad layer's own choice: a plain request is treated as
      // Flutter's fallback and moved to the stop nearest the row that vanished.
      final back = widget.controller.takeOpener();
      if (back != null) Dpad.giveFocus(back);
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  void _select(PlayerPanelTab tab) => widget.controller.select(tab);

  KeyEventResult _onStripKey(PlayerPanelTab tab, KeyEvent event) {
    final key = event.logicalKey;
    final isDown = event is KeyDownEvent || event is KeyRepeatEvent;
    if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight) {
      if (isDown) {
        final rtl = Directionality.of(context) == TextDirection.rtl;
        final step =
            (key == LogicalKeyboardKey.arrowRight ? 1 : -1) * (rtl ? -1 : 1);
        final visible = _visible;
        final at = visible.indexOf(tab) + step;
        if (at >= 0 && at < visible.length) {
          _tabNodes[visible[at]]!.requestFocus();
        }
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      if (isDown) _focusFirstRow();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Iterable<FocusNode> get _paneStops => _pane.traversalDescendants.where(
    (n) => n.canRequestFocus && !n.skipTraversal && n.context != null,
  );

  void _focusFirstRow() {
    final stops = _paneStops.toList();
    if (stops.isEmpty) return;
    stops.sort((a, b) {
      final byTop = a.rect.top.compareTo(b.rect.top);
      return byTop != 0 ? byTop : a.rect.left.compareTo(b.rect.left);
    });
    stops.first.requestFocus();
  }

  KeyEventResult _onPaneKey(KeyEvent event) {
    if (event.logicalKey != LogicalKeyboardKey.arrowUp) {
      return KeyEventResult.ignored;
    }
    final here = FocusManager.instance.primaryFocus;
    if (here == null) return KeyEventResult.ignored;
    final y = here.rect.center.dy;
    final anyAbove = _paneStops.any((n) => n.rect.center.dy < y - 1);
    if (anyAbove) return KeyEventResult.ignored;
    if (event is KeyDownEvent) {
      final tab = _current;
      if (tab != null) _tabNodes[tab]!.requestFocus();
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final tab = _current;
        if (tab == null) return const SizedBox.shrink();
        return LayoutBuilder(
          builder: (context, c) {
            final box = c.biggest;
            final narrow = box.width < 640;
            final width = panelWidthFor(box);
            final radius = narrow
                ? ZplayRadius.lgAll
                : const BorderRadiusDirectional.horizontal(
                    start: Radius.circular(ZplayRadius.lg),
                  );
            return Align(
              alignment: AlignmentDirectional.centerEnd,
              child: Padding(
                padding: narrow ? const EdgeInsets.all(10) : EdgeInsets.zero,
                child: _Entry(
                  child: SizedBox(
                    key: const ValueKey('player-panel'),
                    width: width,
                    height: narrow ? box.height - 20 : box.height,
                    child: Material(
                      color: PlayerTheme.elevated,
                      shape: RoundedRectangleBorder(
                        borderRadius: radius,
                        side: BorderSide(color: PlayerTheme.edgeSoft),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: _body(context, tab),
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _body(BuildContext context, PlayerPanelTab tab) {
    final visible = _visible;
    final l = l10nOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(
            ZplaySpacing.s16,
            ZplaySpacing.s12,
            ZplaySpacing.s8,
            ZplaySpacing.s4,
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (widget.heading != null)
                      Text(
                        widget.heading!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: ZplayType.subtitle.toStyle(
                          color: PlayerTheme.ink,
                        ),
                      ),
                    if (widget.subheading != null)
                      Text(
                        widget.subheading!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: ZplayType.caption.toStyle(
                          color: PlayerTheme.inkSubtle,
                        ),
                      ),
                  ],
                ),
              ),
              Focus(
                canRequestFocus: false,
                skipTraversal: true,
                onKeyEvent: (_, e) {
                  if (e.logicalKey != LogicalKeyboardKey.arrowDown) {
                    return KeyEventResult.ignored;
                  }
                  if (e is KeyDownEvent) _tabNodes[tab]!.requestFocus();
                  return KeyEventResult.handled;
                },
                child: PlayerIconButton(
                  focusNode: _close,
                  icon: const Icon(Icons.close_rounded),
                  tooltip: l.playerPanelClose,
                  onPressed: widget.onClose,
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: ZplaySpacing.s8,
            vertical: ZplaySpacing.s4,
          ),
          child: Row(
            children: [
              for (final t in visible)
                if (t == tab)
                  Flexible(child: _tabChip(context, t, selected: true))
                else
                  _tabChip(context, t, selected: false),
            ],
          ),
        ),
        Expanded(
          child: Focus(
            focusNode: _pane,
            onKeyEvent: (_, e) => _onPaneKey(e),
            child: ClipRect(
              child: PanelSlide(
                index: visible.indexOf(tab),
                child: widget.paneBuilder(context, tab),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _tabChip(
    BuildContext context,
    PlayerPanelTab t, {
    required bool selected,
  }) {
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (focused) {
        if (focused) _select(t);
      },
      onKeyEvent: (_, e) => _onStripKey(t, e),
      child: FocusableCard(
        key: ValueKey('panel-tab-${t.name}'),
        focusNode: _tabNodes[t],
        railEntry: selected,
        focusRadius: ZplayRadius.full,
        onTap: () {
          _select(t);
          _tabNodes[t]!.requestFocus();
        },
        builder: (context, state) => Semantics(
          button: true,
          selected: selected,
          excludeSemantics: true,
          label: t.label(context),
          child: Tooltip(
            message: selected ? '' : t.label(context),
            excludeFromSemantics: true,
            child: Container(
            constraints: const BoxConstraints(minHeight: 44, minWidth: 44),
            padding: EdgeInsets.symmetric(
              horizontal: selected ? ZplaySpacing.s12 : ZplaySpacing.s8,
            ),
            decoration: BoxDecoration(
              color: selected ? PlayerTheme.raised : Colors.transparent,
              borderRadius: ZplayRadius.fullAll,
              border: Border.all(
                color: selected ? PlayerTheme.edge : Colors.transparent,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  t.icon,
                  size: 18,
                  color: selected ? PlayerTheme.ink : PlayerTheme.inkMuted,
                ),
                if (selected) ...[
                const SizedBox(width: ZplaySpacing.s8),
                Flexible(child: Text(
                  t.label(context),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: ZplayType.label
                      .copyWith(
                        weight: selected ? FontWeight.w600 : FontWeight.w500,
                      )
                      .toStyle(
                        color: selected
                            ? PlayerTheme.ink
                            : PlayerTheme.inkMuted,
                      ),
                )),
                ],
              ],
            ),
          ),
          ),
        ),
      ),
    );
  }
}

/// The panel's arrival: a short fade and slide from its edge. Built only while
/// the panel is open, so nothing animates while it is closed.
class _Entry extends StatelessWidget {
  const _Entry({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final textDirection = Directionality.of(context);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: ZplayMotion.of(context, const Duration(milliseconds: 280)),
      curve: const Cubic(.22, 1, .36, 1),
      builder: (context, v, child) => Opacity(
        opacity: v.clamp(0.0, 1.0),
        child: FractionalTranslation(
          translation: Offset(
            (1 - v) * .08 * (textDirection == TextDirection.rtl ? -1 : 1),
            0,
          ),
          child: child,
        ),
      ),
      child: child,
    );
  }
}
