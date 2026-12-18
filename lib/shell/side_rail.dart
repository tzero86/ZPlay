import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../dpad/dpad_traversal.dart';
import '../l10n/l10n.dart';
import '../pages/browse/browse_page.dart';
import '../services/theme/design_tokens.dart';
import '../services/window/window_service.dart';
import '../widgets/common/focusable_card.dart';
import '../widgets/common/zplay_logo.dart';
import 'app_shell_scope.dart';

/// The shell's left icon rail (tablet, desktop, television).
///
/// Collapsed (64 dp) it is a strip of icons that takes no vertical space, so a page's artwork runs
/// full height. It paints no panel: on a pointer tablet or desktop the shell lays Home out under it,
/// so the hero artwork runs to the window's edge behind the icons. Expanded (232 dp) it shows labels; the shell expands it while focus or the pointer
/// is in it and floats it over the page, so the page never reflows. It sits on the reading-start
/// side (the right in right-to-left languages).
///
/// Top to bottom: the brand, the destinations (Home, Browse, Live TV, Search, Library), then a gap
/// and the page's own actions, fullscreen (desktop) and Settings.
class SideRail extends StatefulWidget {
  const SideRail({
    super.key,
    required this.current,
    required this.liveTvSelected,
    required this.onSelect,
    required this.onLiveTv,
    required this.pageActions,
    required this.expanded,
    this.region,
    this.nodeFor,
  });

  final ShellSlot current;

  /// Live TV is a vertical of Browse, so it marks itself instead of Browse while it is showing.
  final bool liveTvSelected;
  final ValueChanged<ShellSlot> onSelect;
  final VoidCallback onLiveTv;
  final ValueListenable<List<ShellPageAction>> pageActions;

  /// Labels shown, 232 dp wide; otherwise icons only, 64 dp.
  final bool expanded;

  /// When given, the rail is a focus region: arrows stay inside it, and the shell names its exits.
  final DpadRegionNode? region;

  /// The focus node of an item by id (`home`, `browse`, `live`, `search`, `library`, `settings`, or an
  /// action's tooltip), so the shell can put focus on the current section when the remote enters.
  final FocusNode? Function(String id)? nodeFor;

  static const double collapsedWidth = 64;
  static const double expandedWidth = 232;

  @override
  State<SideRail> createState() => _SideRailState();
}

class _SideRailState extends State<SideRail> {
  static const double _slitWidth = 4;
  static const double _slitHeight = 24;

  final GlobalKey _contentKey = GlobalKey();
  final Map<String, GlobalKey> _navKeys = <String, GlobalKey>{
    for (final id in const <String>['home', 'browse', 'live', 'search', 'library', 'settings']) id: GlobalKey(),
  };
  double? _slitTop;
  bool _measureScheduled = false;

  /// The navigation row the accent slit marks: Live TV while it is showing, otherwise the slot.
  String get _selectedNavId =>
      widget.liveTvSelected && widget.current == ShellSlot.browse ? 'live' : widget.current.name;

  @override
  void initState() {
    super.initState();
    _scheduleMeasure();
  }

  @override
  void didUpdateWidget(covariant SideRail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.current != widget.current || oldWidget.liveTvSelected != widget.liveTvSelected) {
      _scheduleMeasure();
    }
  }

  void _scheduleMeasure() {
    if (_measureScheduled) return;
    _measureScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _measureScheduled = false;
      if (!mounted) return;
      _measureSlit();
    });
  }

  /// Where the slit's top sits in the scroll content's own coordinates, centred on the selected
  /// row's box. Measured after layout so the Spacer and the page actions above/below it are
  /// already placed.
  void _measureSlit() {
    final row = _navKeys[_selectedNavId]?.currentContext?.findRenderObject();
    final content = _contentKey.currentContext?.findRenderObject();
    if (row is! RenderBox || content is! RenderBox || !row.hasSize || !content.hasSize) return;
    final origin = row.localToGlobal(Offset.zero, ancestor: content);
    final top = origin.dy + (row.size.height - _slitHeight) / 2;
    if (_slitTop == null || (_slitTop! - top).abs() > 0.01) {
      setState(() => _slitTop = top);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final l10n = l10nOf(context);
    final window = WindowService.instance;
    final liveTvMarked = widget.liveTvSelected && widget.current == ShellSlot.browse;

    Widget slot(ShellSlot s, String label, IconData icon) => _RailItem(
          key: _navKeys[s.name],
          focusNode: widget.nodeFor?.call(s.name),
          label: label,
          icon: icon,
          selected: s == widget.current && !(s == ShellSlot.browse && liveTvMarked),
          expanded: widget.expanded,
          onTap: () => widget.onSelect(s),
        );

    final column = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        const SizedBox(height: ZplaySpacing.s12),
        const Padding(
          // The icon cells are 8 + 48 + 8 = 64 wide, so their centre is 32 dp in; a 32 dp logo
          // starting 16 dp in shares that centre.
          padding: EdgeInsetsDirectional.only(start: ZplaySpacing.s16),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: ZplayLogo(size: 32),
          ),
        ),
        const SizedBox(height: ZplaySpacing.s16),
        slot(ShellSlot.home, l10n.navHome, Icons.home_rounded),
        slot(ShellSlot.browse, l10n.navBrowse, Icons.grid_view_rounded),
        _RailItem(
          key: _navKeys['live'],
          focusNode: widget.nodeFor?.call('live'),
          label: l10n.navLiveTv,
          icon: BrowseVertical.liveTv.icon,
          selected: liveTvMarked,
          expanded: widget.expanded,
          onTap: widget.onLiveTv,
        ),
        slot(ShellSlot.search, l10n.navSearch, Icons.search_rounded),
        slot(ShellSlot.library, l10n.navLibrary, Icons.bookmark_rounded),
        const Spacer(),
        ValueListenableBuilder<List<ShellPageAction>>(
          valueListenable: widget.pageActions,
          builder: (context, actions, _) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              for (final action in actions)
                _RailItem(
                  focusNode: widget.nodeFor?.call(action.tooltip),
                  label: action.tooltip,
                  icon: action.icon,
                  selected: false,
                  accent: action.accent,
                  expanded: widget.expanded,
                  onTap: action.onTap,
                ),
            ],
          ),
        ),
        if (window.isDesktop)
          ValueListenableBuilder<bool>(
            valueListenable: window.isFullscreenNotifier,
            builder: (context, isFullscreen, _) => _RailItem(
              focusNode: widget.nodeFor?.call('fullscreen'),
              label: isFullscreen ? l10n.shellExitFullscreenTooltip : l10n.shellFullscreenTooltip,
              icon: isFullscreen ? Icons.fullscreen_exit_rounded : Icons.fullscreen_rounded,
              selected: isFullscreen,
              expanded: widget.expanded,
              onTap: window.toggleFullscreen,
            ),
          ),
        slot(ShellSlot.settings, l10n.navSettings, Icons.settings_rounded),
        const SizedBox(height: ZplaySpacing.s8),
      ],
    );

    // No panel: while open, a gradient scrim darkens what is behind the labels instead.
    final Duration slitDuration = ZplayMotion.of(context, const Duration(milliseconds: 420));
    Widget rail = AnimatedContainer(
      duration: ZplayMotion.of(context, ZplayMotion.base),
      curve: ZplayMotion.standard,
      width: widget.expanded ? SideRail.expandedWidth : SideRail.collapsedWidth,
      child: Stack(
        children: <Widget>[
          Positioned.fill(
            child: IgnorePointer(
              child: AnimatedOpacity(
                duration: ZplayMotion.of(context, ZplayMotion.slow),
                curve: ZplayMotion.standard,
                opacity: widget.expanded ? 1 : 0,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: AlignmentDirectional.centerStart,
                      end: AlignmentDirectional.centerEnd,
                      colors: <Color>[
                        tokens.bg.withValues(alpha: 0.95),
                        tokens.bg.withValues(alpha: 0.7),
                        tokens.bg.withValues(alpha: 0),
                      ],
                      stops: const <double>[0, 0.45, 1],
                    ),
                  ),
                ),
              ),
            ),
          ),
          // Scrolls on a window too short for the whole column, so Settings is never cut off.
          ClipRect(
            child: LayoutBuilder(
              builder: (context, box) {
                _scheduleMeasure();
                return ScrollConfiguration(
                  behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
                  child: SingleChildScrollView(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(minHeight: box.maxHeight),
                      child: IntrinsicHeight(
                        child: Stack(
                          key: _contentKey,
                          children: <Widget>[
                            column,
                            // VyseTV's rail visor (lib/screens/shell/shell.dart, GPL-3.0, Ayman):
                            // a slit of light at the window edge that glides to the selected entry.
                            if (_slitTop != null)
                              AnimatedPositionedDirectional(
                                duration: slitDuration,
                                curve: ZplayMotion.standard,
                                start: 0,
                                top: _slitTop!,
                                width: _slitWidth,
                                height: _slitHeight,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: tokens.accent,
                                    borderRadius: const BorderRadiusDirectional.horizontal(
                                      end: Radius.circular(4),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
    final node = widget.region;
    if (node != null) rail = DpadRegion(node: node, child: rail);
    return rail;
  }
}

/// One rail entry: a 48 dp icon cell, plus the label when the rail is expanded.
class _RailItem extends StatelessWidget {
  const _RailItem({
    super.key,
    required this.label,
    required this.icon,
    required this.selected,
    required this.expanded,
    required this.onTap,
    this.accent = false,
    this.focusNode,
  });

  final FocusNode? focusNode;
  final String label;
  final IconData icon;
  final bool selected;
  final bool expanded;
  final bool accent;
  final VoidCallback onTap;

  static const BorderRadius _radius = BorderRadius.all(Radius.circular(ZplaySpacing.s12));

  /// The rail has no panel, so on a pointer desktop its glyphs and names sit straight on Home's
  /// hero artwork. A soft shadow keeps them legible over a bright frame without drawing a strip.
  static const List<Shadow> _overArt = <Shadow>[
    Shadow(color: Color(0x59000000), blurRadius: 7, offset: Offset(0, 1)),
  ];

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: Tooltip(
        message: expanded ? '' : label,
        waitDuration: const Duration(milliseconds: 500),
        child: Padding(
          padding: const EdgeInsetsDirectional.symmetric(horizontal: ZplaySpacing.s8, vertical: 1),
          child: FocusableCard(
            focusNode: focusNode,
            onTap: onTap,
            focusRadius: ZplaySpacing.s12,
            builder: (context, state) {
              final active = selected || state.hovered || state.focused;
              final Color fg = accent ? tokens.accent : (active ? tokens.textPrimary : tokens.textSecondary);
              final Color fill = state.hovered ? tokens.fill : Colors.transparent;
              return AnimatedContainer(
                duration: ZplayMotion.of(context, ZplayMotion.fast),
                curve: ZplayMotion.standard,
                height: 44,
                decoration: BoxDecoration(color: fill, borderRadius: _radius),
                child: Row(
                  children: <Widget>[
                    SizedBox(width: 48, child: Center(child: Icon(icon, size: 22, color: fg, shadows: _overArt))),
                    if (expanded)
                      Expanded(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: ZplayType.label.toStyle(color: fg).copyWith(
                                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                                shadows: _overArt,
                              ),
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
