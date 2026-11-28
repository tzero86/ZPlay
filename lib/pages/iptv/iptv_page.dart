import 'package:flutter/material.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart';

import '../../models/iptv/iptv_models.dart';
import '../../services/discord/discord_rpc_service.dart';
import '../../services/iptv/hardcoded_channels.dart';
import '../../services/iptv/iptv_controller.dart';
import '../../services/iptv/iptv_settings.dart';
import '../../services/iptv/iptv_storage.dart';
import '../../services/layout/form_factor.dart';
import '../../services/theme/design_tokens.dart';
import '../../services/theme/glass_settings.dart';
import '../../shell/app_shell_scope.dart';
import '../../utils/navigation/route_transitions.dart';
import '../../widgets/common/animated_ambient_background.dart';
import '../../widgets/common/custom_scroll_track.dart';
import '../../widgets/common/focusable_card.dart';
import '../multinutz/multinutz_page.dart';
import 'iptv_channel_sheet.dart';
import 'iptv_channels_tab.dart';
import 'iptv_search_page.dart';
import 'widgets/iptv_tab_strip.dart';

/// Glyph shadow for a bare control sitting on the canvas. Constant rather than
/// scroll-driven: one less thing rebuilding per scroll pixel.
const _glyphShadow = Shadow(
  color: Color(0x99000000),
  blurRadius: 6,
  offset: Offset(0, 1),
);

class IptvPage extends StatefulWidget {
  const IptvPage({super.key});

  @override
  State<IptvPage> createState() => _IptvPageState();
}

class _IptvPageState extends State<IptvPage> {
  final IptvController _ctrl = IptvController.instance;
  final ScrollController _scrollController = ScrollController();

  List<QuickChannel> _quickChannels = [];

  /// The last tab shown in this session. Matches is where a viewer lands; the
  /// other three tabs are one tap away and the choice sticks while navigating.
  static int _lastTab = LiveTvTab.matches.index;
  int _tab = _lastTab;

  @override
  void initState() {
    super.initState();
    DiscordRpcService.instance.setWatchingLiveTv(channelName: 'Live TV');
    _ctrl.init();
    _loadQuickChannels();
  }

  @override
  void dispose() {
    _scrollController.dispose();
    DiscordRpcService.instance.clearToIdle();
    super.dispose();
  }

  Future<void> _loadQuickChannels() async {
    final channels = await IptvQuickChannelStore.load();
    if (!mounted) return;
    setState(() => _quickChannels = channels);
  }

  Future<void> _addQuickChannel(QuickChannel channel) async {
    await IptvQuickChannelStore.add(channel);
    if (!mounted) return;
    setState(() => _quickChannels.add(channel));
  }

  Future<void> _removeQuickChannel(String id) async {
    await IptvQuickChannelStore.remove(id);
    if (!mounted) return;
    setState(() => _quickChannels.removeWhere((c) => c.id == id));
  }

  void _pickTab(int index) {
    setState(() => _tab = _lastTab = index);
  }

  void _openChannel(HardcodedChannel channel) {
    IptvChannelSheet.show(context, channel);
  }

  void _navigateToSettings() {
    AppShellScope.of(context)?.go(ShellSlot.settings);
  }

  void _navigateToSearch() {
    Navigator.push(
      context,
      FadeThroughRoute(
        page: IptvSearchPage(quickChannels: _quickChannels),
      ),
    );
  }

  void _navigateToMultiStreams() {
    Navigator.push(
      context,
      FadeThroughRoute(page: const MultiNutzPage()),
    );
  }

  /// Everything above the first pixel of tab content: the strip the shell's
  /// blended nav rests on, plus the app bar and the tab row.
  static double _topInsetFor(BuildContext context) =>
      MediaQuery.paddingOf(context).top + _IptvGlassAppBar.heightFor(context);

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final topPadding = MediaQuery.paddingOf(context).top;
    final topInset = _topInsetFor(context);

    final tabs = <Widget>[
      _LiveTvPlaceholder(
        key: const ValueKey('live-tv-tab-matches'),
        tab: LiveTvTab.matches,
        topInset: topInset,
      ),
      IptvChannelsTab(
        scrollController: _scrollController,
        topInset: topInset,
        quickChannels: _quickChannels,
        onChannelTap: _openChannel,
        onWatchNow: _openChannel,
        onAddQuickChannel: () => showDialog(
          context: context,
          builder: (ctx) => IptvChannelsTab.addQuickChannelDialog(
            onAdd: _addQuickChannel,
          ),
        ),
        onRemoveQuickChannel: _removeQuickChannel,
      ),
      _LiveTvPlaceholder(
        key: const ValueKey('live-tv-tab-portals'),
        tab: LiveTvTab.portals,
        topInset: topInset,
      ),
      _LiveTvPlaceholder(
        key: const ValueKey('live-tv-tab-playlists'),
        tab: LiveTvTab.playlists,
        topInset: topInset,
      ),
    ];

    final tabStack = IndexedStack(index: _tab, children: tabs);
    final backgroundContent = IptvSettings.enableAmbientLights.value
        ? AnimatedAmbientBackground(child: tabStack)
        : Container(color: tokens.bg, child: tabStack);

    final overlayChildren = <Widget>[
      Positioned(
        top: 0,
        left: 0,
        right: 0,
        child: _IptvGlassAppBar(
          topPadding: topPadding,
          scrollController: _scrollController,
          selectedTab: LiveTvTab.values[_tab],
          onTabSelected: (tab) => _pickTab(tab.index),
          portalCount: _ctrl.verified.length,
          playlistCount: _ctrl.m3uPlaylists.length,
          onSearchTap: _navigateToSearch,
          onSettingsTap: _navigateToSettings,
          onMultiStreamsTap: _navigateToMultiStreams,
        ),
      ),
      if (MediaQuery.sizeOf(context).width > 800)
        Positioned(
          right: ZplaySpacing.s24,
          bottom: ZplaySpacing.s40,
          child: CustomScrollTrack(controller: _scrollController),
        ),
    ];

    return Scaffold(
      backgroundColor: tokens.bg,
      body: ValueListenableBuilder<bool>(
        valueListenable: GlassSettings.enabled,
        builder: (context, enabled, _) {
          final overlays = Stack(children: overlayChildren);
          if (enabled) {
            return LiquidGlassView(
              realTimeCapture: true,
              useSync: true,
              pixelRatio: 0.85,
              refreshRate: LiquidGlassRefreshRate.deviceRefreshRate,
              regionCapture: true,
              backgroundWidget: backgroundContent,
              child: overlays,
            );
          }
          return Container(
            color: tokens.bg,
            child: Stack(
              children: [
                RepaintBoundary(child: backgroundContent),
                ...overlayChildren,
              ],
            ),
          );
        },
      ),
    );
  }
}

/// A tab body used until its task lands. Keeps the four-tab shell runnable at
/// every step of the restructure.
class _LiveTvPlaceholder extends StatelessWidget {
  const _LiveTvPlaceholder({
    super.key,
    required this.tab,
    required this.topInset,
  });

  final LiveTvTab tab;
  final double topInset;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return ListView(
      padding: EdgeInsets.only(top: topInset),
      children: [
        Padding(
          padding: const EdgeInsets.all(ZplaySpacing.s32),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(tab.icon, size: 40, color: tokens.textMuted),
              const SizedBox(height: ZplaySpacing.s12),
              Text(
                tab.label,
                style: ZplayType.title.toStyle(color: tokens.textPrimary),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _IptvGlassAppBar extends StatelessWidget {
  final VoidCallback onSearchTap;
  final VoidCallback onSettingsTap;
  final VoidCallback onMultiStreamsTap;
  final LiveTvTab selectedTab;
  final ValueChanged<LiveTvTab> onTabSelected;
  final int portalCount;
  final int playlistCount;

  /// The strip the shell's blended nav is resting on, charged to this page as
  /// its top `MediaQuery` padding rather than stacked above it.
  final double topPadding;

  /// The page's own scroll, so the fill can follow it.
  final ScrollController? scrollController;

  const _IptvGlassAppBar({
    required this.onSearchTap,
    required this.onSettingsTap,
    required this.onMultiStreamsTap,
    required this.selectedTab,
    required this.onTabSelected,
    required this.portalCount,
    required this.playlistCount,
    required this.topPadding,
    this.scrollController,
  });

  static const double _scrollThreshold = 32.0;

  static double buttonSizeFor(BuildContext context) {
    final isSmall = MediaQuery.sizeOf(context).width < 420;
    return FormFactorService.of(context) == FormFactor.compact
        ? (isSmall ? ZplaySpacing.s40 : ZplaySpacing.s48 - ZplaySpacing.s4)
        : kMinInteractiveDimension;
  }

  static double _rowPaddingFor(BuildContext context) =>
      MediaQuery.sizeOf(context).width < 420
      ? ZplaySpacing.s8
      : ZplaySpacing.s12;

  static double _stripHeightFor(BuildContext context) =>
      FormFactorService.of(context) == FormFactor.television
      ? ZplaySpacing.s48
      : 44;

  static const double _stripGap = ZplaySpacing.s4;

  /// Chrome height *below* [topPadding]. The page reserves exactly this as its
  /// scroll inset, so no content ever draws through the controls or the tabs.
  static double heightFor(BuildContext context) =>
      _rowPaddingFor(context) * 2 +
      buttonSizeFor(context) +
      _stripGap +
      _stripHeightFor(context);

  @override
  Widget build(BuildContext context) {
    final controller = scrollController;
    if (controller == null) return _chrome(context, 0);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final offset = controller.hasClients ? controller.offset : 0.0;
        return _chrome(context, (offset / _scrollThreshold).clamp(0.0, 1.0));
      },
    );
  }

  Widget _chrome(BuildContext context, double t) {
    final tokens = context.tokens;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final isExpanded = screenWidth >= 760;
    final isSmall = screenWidth < 420;
    final horizontalPadding = isSmall
        ? ZplaySpacing.s12
        : (screenWidth < 540 ? ZplaySpacing.s20 : ZplaySpacing.s24);
    final rowPadding = _rowPaddingFor(context);
    final buttonSize = buttonSizeFor(context);
    final buttonSpacing = isSmall ? ZplaySpacing.s8 : ZplaySpacing.s12;

    return Container(
      padding: EdgeInsets.fromLTRB(
        horizontalPadding,
        topPadding + rowPadding,
        horizontalPadding,
        rowPadding,
      ),
      decoration: BoxDecoration(color: tokens.bg.withValues(alpha: 0.92 * t)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Text(
                '${HardcodedChannels.all.length} CHANNELS',
                style: ZplayType.overline.toStyle(color: tokens.textMuted),
              ),
              const Spacer(),
              _GlassActionButton(
                size: buttonSize,
                icon: Icons.dashboard_rounded,
                tooltip: 'Multi Streams (Multi-View Window)',
                label: 'Multi Streams',
                showLabel: isExpanded,
                onTap: onMultiStreamsTap,
              ),
              SizedBox(width: buttonSpacing),
              _GlassActionButton(
                size: buttonSize,
                icon: Icons.settings_input_antenna_rounded,
                tooltip: 'Manage Portals & Playlists',
                onTap: () => onTabSelected(LiveTvTab.portals),
              ),
              SizedBox(width: buttonSpacing),
              _GlassActionButton(
                size: buttonSize,
                icon: Icons.search_rounded,
                tooltip: 'Search Channels',
                onTap: onSearchTap,
              ),
              SizedBox(width: buttonSpacing),
              _GlassActionButton(
                size: buttonSize,
                icon: Icons.settings_rounded,
                tooltip: 'Settings',
                onTap: onSettingsTap,
              ),
            ],
          ),
          const SizedBox(height: _stripGap),
          IptvTabStrip(
            selected: selectedTab,
            onSelected: onTabSelected,
            portalCount: portalCount,
            playlistCount: playlistCount,
          ),
        ],
      ),
    );
  }
}

class _GlassActionButton extends StatefulWidget {
  final IconData icon;
  final String tooltip;
  final double size;
  final VoidCallback? onTap;
  final String? label;
  final bool showLabel;

  const _GlassActionButton({
    required this.icon,
    required this.tooltip,
    this.size = ZplaySpacing.s40,
    this.onTap,
    this.label,
    this.showLabel = false,
  });

  @override
  State<_GlassActionButton> createState() => _GlassActionButtonState();
}

class _GlassActionButtonState extends State<_GlassActionButton> {
  bool _hovered = false;

  double get _iconSize => (widget.size * 0.5).clamp(16.0, 20.0);

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final showLabel = widget.showLabel && widget.label != null;
    return FocusableCard(
      onTap: widget.onTap,
      builder: (context, state) {
        final highlighted = _hovered || state.focused;
        return MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: Tooltip(
            message: widget.tooltip,
            child: SizedBox(
              height: widget.size,
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: showLabel ? ZplaySpacing.s12 : ZplaySpacing.s0,
                ),
                child: showLabel
                    ? Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            widget.icon,
                            color: highlighted
                                ? tokens.textPrimary
                                : tokens.textEmphasis,
                            size: _iconSize,
                            shadows: const [_glyphShadow],
                          ),
                          const SizedBox(width: ZplaySpacing.s8),
                          Text(
                            widget.label!,
                            style: ZplayType.label.toStyle(
                              color: tokens.textPrimary,
                            ),
                          ),
                        ],
                      )
                    : SizedBox(
                        width: widget.size,
                        child: Center(
                          child: Icon(
                            widget.icon,
                            color: highlighted
                                ? tokens.textPrimary
                                : tokens.textEmphasis,
                            size: _iconSize,
                            shadows: const [_glyphShadow],
                          ),
                        ),
                      ),
              ),
            ),
          ),
        );
      },
    );
  }
}
