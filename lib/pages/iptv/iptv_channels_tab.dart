import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../models/iptv/iptv_models.dart';
import '../../services/iptv/hardcoded_channels.dart';
import '../../services/iptv/iptv_controller.dart';
import '../../services/iptv/iptv_settings.dart';
import '../../services/iptv/iptv_storage.dart';
import '../../services/layout/form_factor.dart';
import '../../services/theme/app_theme_service.dart';
import '../../services/theme/design_tokens.dart';
import '../../services/storage/app_image_cache.dart';
import '../../widgets/common/focusable_card.dart';
import '../../widgets/common/hover_scroll_rail.dart';
import '../../widgets/common/section_header.dart';
import '../../widgets/iptv/iptv_hero_carousel.dart';
import '../../widgets/iptv/iptv_health_badge.dart';
import '../../widgets/iptv/iptv_slider_section.dart';
import 'widgets/live_guide_band.dart';

/// The Channels tab: the Live TV page's original content, unchanged. Hero,
/// quick channels, the user's ordered category rails, the live guide and the
/// Boxing feed-health rail all live here; the other Live TV tabs own their own
/// jobs and do not rebuild any of this state when selected.
class IptvChannelsTab extends StatefulWidget {
  const IptvChannelsTab({
    super.key,
    required this.scrollController,
    required this.topInset,
    required this.quickChannels,
    required this.onChannelTap,
    required this.onWatchNow,
    required this.onAddQuickChannel,
    required this.onRemoveQuickChannel,
  });

  final ScrollController scrollController;

  /// Space the pinned chrome spends above this tab's content.
  final double topInset;

  final List<QuickChannel> quickChannels;
  final void Function(HardcodedChannel channel) onChannelTap;
  final void Function(HardcodedChannel channel) onWatchNow;
  final VoidCallback onAddQuickChannel;
  final void Function(String id) onRemoveQuickChannel;

  /// The dialog is owned here because its form belongs to this tab; the shell
  /// only supplies where an added channel is persisted.
  static Widget addQuickChannelDialog({
    required void Function(QuickChannel channel) onAdd,
  }) => _AddQuickChannelDialog(onAdd: onAdd);

  @override
  State<IptvChannelsTab> createState() => _IptvChannelsTabState();
}

class _IptvChannelsTabState extends State<IptvChannelsTab> {
  final IptvController _ctrl = IptvController.instance;

  List<HardcodedChannel> _featured = [];
  List<HardcodedChannel> _espnAndCollege = [];
  List<HardcodedChannel> _usSports = [];
  List<HardcodedChannel> _soccer = [];
  List<HardcodedChannel> _combat = [];
  List<HardcodedChannel> _racing = [];
  List<HardcodedChannel> _movies = [];
  List<HardcodedChannel> _news = [];
  List<HardcodedChannel> _arabic = [];
  List<HardcodedChannel> _discovery = [];
  List<HardcodedChannel> _kids = [];
  List<HardcodedChannel> _boxing = [];

  /// Feed health for every Boxing channel, keyed by channel id. Kept from the
  /// app's own recorded hits and snapshots rather than a check run by this tab.
  Map<String, IptvHitHealth> _boxingHealth = const {};
  final Map<String, List<ChannelHit>> _boxingHits = {};
  final Map<String, AliveSnapshot?> _boxingSnapshots = {};

  @override
  void initState() {
    super.initState();
    IptvSettings.changeNotifier.addListener(_onSettingsChanged);
    AppThemeService.currentPalette.addListener(_onSettingsChanged);
    IptvDeadUrlStore.instance.revision.addListener(_onHealthChanged);
    _loadSections();
    _loadBoxingHealth();
  }

  @override
  void dispose() {
    IptvSettings.changeNotifier.removeListener(_onSettingsChanged);
    AppThemeService.currentPalette.removeListener(_onSettingsChanged);
    IptvDeadUrlStore.instance.revision.removeListener(_onHealthChanged);
    super.dispose();
  }

  void _onSettingsChanged() {
    if (!mounted) return;
    setState(() {});
  }

  void _loadSections() {
    _featured = [
      HardcodedChannels.byId('espn_plus') ?? HardcodedChannels.byId('espn')!,
      HardcodedChannels.byId('ncaa_cbb') ?? HardcodedChannels.byId('espn')!,
      HardcodedChannels.byId('ufc')!,
      HardcodedChannels.byId('bein_sports')!,
      HardcodedChannels.byId('champions_league')!,
      HardcodedChannels.byId('f1')!,
      HardcodedChannels.byId('nba')!,
      HardcodedChannels.byId('hbo')!,
    ];
    _espnAndCollege = [
      HardcodedChannels.byId('espn_plus')!,
      HardcodedChannels.byId('espn')!,
      HardcodedChannels.byId('espn2')!,
      HardcodedChannels.byId('espnu')!,
      HardcodedChannels.byId('ncaa_cbb')!,
      HardcodedChannels.byId('ncaa_mens_cbb')!,
      HardcodedChannels.byId('ncaa_womens_cbb')!,
      HardcodedChannels.byId('sec_network')!,
      HardcodedChannels.byId('acc_network')!,
      HardcodedChannels.byId('big_ten_network')!,
      HardcodedChannels.byId('pac_12_network')!,
      HardcodedChannels.byId('espnews')!,
      HardcodedChannels.byId('espn_deportes')!,
      HardcodedChannels.byId('longhorn_network')!,
      HardcodedChannels.byId('bally_sports')!,
    ];
    _usSports = [
      HardcodedChannels.byId('nba')!,
      HardcodedChannels.byId('nfl')!,
      HardcodedChannels.byId('nfl_redzone')!,
      HardcodedChannels.byId('mlb')!,
      HardcodedChannels.byId('nhl')!,
      HardcodedChannels.byId('fox_sports')!,
      HardcodedChannels.byId('cbs_sports')!,
      HardcodedChannels.byId('nbc_sports')!,
      HardcodedChannels.byId('dazn')!,
      HardcodedChannels.byId('eurosport')!,
    ];
    _soccer = HardcodedChannels.byCategory('Soccer');
    _combat = HardcodedChannels.byCategory('Combat');
    _racing = HardcodedChannels.byCategory('Racing');
    _movies = HardcodedChannels.byCategory('Movies');
    _news = HardcodedChannels.byCategory('News');
    _arabic = HardcodedChannels.byCategory('Arabic');
    _discovery = HardcodedChannels.byCategory('Discovery');
    _kids = HardcodedChannels.byCategory('Kids');
    _boxing = HardcodedChannels.byCategory('Boxing');
  }

  void _onHealthChanged() {
    if (!mounted) return;
    setState(_resolveBoxingHealth);
  }

  Future<void> _loadBoxingHealth() async {
    if (_boxing.isEmpty) return;
    final hits = <String, List<ChannelHit>>{};
    for (final channel in _boxing) {
      hits[channel.id] = await IptvChannelResultsStore.load(channel.id);
    }
    final snapshots = <String, AliveSnapshot?>{};
    for (final hit in hits.values.expand((list) => list)) {
      final key = hit.portal.portal.key;
      if (snapshots.containsKey(key)) continue;
      snapshots[key] = await IptvAliveStore.load(key);
    }
    if (!mounted) return;
    setState(() {
      _boxingHits
        ..clear()
        ..addAll(hits);
      _boxingSnapshots
        ..clear()
        ..addAll(snapshots);
      _resolveBoxingHealth();
    });
  }

  void _resolveBoxingHealth() {
    final health = <String, IptvHitHealth>{};
    for (final channel in _boxing) {
      final stored = _boxingHits[channel.id] ?? const <ChannelHit>[];
      health[channel.id] = IptvHitHealth.ofChannel(
        stored.map(
          (hit) => IptvHitHealth.resolve(
            streamUrl: hit.streamUrl,
            streamId: hit.stream.streamId,
            snapshot: _boxingSnapshots[hit.portal.portal.key],
          ),
        ),
      );
    }
    _boxingHealth = health;
  }

  static const String _guideCategory = 'Premier Live Broadcasts';
  static const String _boxingCategory = 'Boxing';

  Widget _buildLiveGuide(String title, List<HardcodedChannel> channels) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: ZplaySpacing.s8),
        SectionHeader(
          title: title,
          subtitle: 'Channel list and programme schedule',
          count: channels.length,
        ),
        const SizedBox(height: ZplaySpacing.s12),
        LiveGuideBand(
          channels: channels,
          onWatchLive: widget.onWatchNow,
          onFindStreams: widget.onChannelTap,
        ),
        const SizedBox(height: ZplaySpacing.s24),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final spotlightEnabled = IptvSettings.enableSpotlight.value;
    final visibleCategories = IptvSettings.visibleCategories.value;

    final Map<String, (String, List<HardcodedChannel>)> categoryMap = {
      'Premier Live Broadcasts': (
        'Top worldwide sporting events and championship channels',
        _featured,
      ),
      'ESPN & College Basketball (NCAA)': (
        'ESPN+, ESPN, ESPN2, ESPNU, NCAA Men\'s & Women\'s CBB, SEC & ACC',
        _espnAndCollege,
      ),
      'US Major Leagues & Sports': (
        'NBA TV, NFL Network, RedZone, MLB, NHL, Fox Sports & CBS Sports',
        _usSports,
      ),
      'Global Football & Soccer': (
        'UEFA Champions League, Premier League, beIN Sports, La Liga & Serie A',
        _soccer,
      ),
      'Boxing': (
        'Sky Sports Box Office, DAZN, TNT Sports Box Office & free combat channels',
        _boxing,
      ),
      'Combat & Martial Arts': (
        'UFC Fight Pass, WWE, AEW, World Boxing & PPV',
        _combat,
      ),
      'Motorsport & Racing': (
        'Formula 1, MotoGP, NASCAR Cup, IndyCar & Rally WRC',
        _racing,
      ),
      'Movies & Premium Networks': (
        'HBO, Showtime, Starz, Cinemax, Paramount & AMC',
        _movies,
      ),
      '24/7 Global News Networks': (
        'CNN, BBC World, Fox News, Sky News, Al Jazeera & Bloomberg',
        _news,
      ),
      'Arabic & Regional Hub': (
        'MBC, Rotana, OSN, Abu Dhabi TV, Dubai TV & Al Arabiya',
        _arabic,
      ),
      'Discovery & Documentaries': (
        'National Geographic, Discovery Channel, History & Animal Planet',
        _discovery,
      ),
      'Kids & Family': (
        'Cartoon Network, Disney Channel, Nickelodeon & Spacetoon',
        _kids,
      ),
      'US Region': (
        'ABC News Live, CBS News 24/7, NBC News Now, Weather Channel & more',
        HardcodedChannels.byCategory('US'),
      ),
      'UK Region': (
        'BBC One UK, ITV News, Sky News UK, Channel 4 & more',
        HardcodedChannels.byCategory('UK'),
      ),
      'Canada Region': (
        'CBC News, CTV News, TSN Sportsnet, Crave & Global News',
        HardcodedChannels.byCategory('CA'),
      ),
      'Bay Area': (
        'KTVU Fox 2, KPIX 5 CBS, KGO 7 ABC, KRON 4 & NBC Bay Area',
        HardcodedChannels.byCategory('Bay Area'),
      ),
      'International Sports': (
        'Willow Cricket, Fox Soccer Plus, GolTV, TUDN, Viaplay & more',
        HardcodedChannels.byCategory('Int. Sports'),
      ),
    };

    return RefreshIndicator(
      color: tokens.accent,
      backgroundColor: tokens.surface,
      onRefresh: () async {
        _ctrl.scrape();
      },
      child: ListView(
        controller: widget.scrollController,
        clipBehavior: Clip.none,
        padding: EdgeInsets.only(top: widget.topInset),
        physics: const BouncingScrollPhysics(
          parent: AlwaysScrollableScrollPhysics(),
        ),
        children: [
          if (spotlightEnabled)
            IptvHeroCarousel(
              channels: _featured,
              onWatchNow: widget.onWatchNow,
              onSourcesTap: widget.onChannelTap,
            )
          else
            const SizedBox(height: ZplaySpacing.s24),
          const SizedBox(height: ZplaySpacing.s20),
          _QuickChannelsSlider(
            channels: widget.quickChannels,
            onChannelTap: widget.onChannelTap,
            onAddTap: widget.onAddQuickChannel,
            onRemoveTap: widget.onRemoveQuickChannel,
          ),
          const SizedBox(height: ZplaySpacing.s8),
          for (final catName in visibleCategories)
            if (categoryMap.containsKey(catName) &&
                categoryMap[catName]!.$2.isNotEmpty)
              if (catName == _guideCategory)
                _buildLiveGuide(catName, categoryMap[catName]!.$2)
              else
                IptvSliderSection(
                  title: catName,
                  subtitle: categoryMap[catName]!.$1,
                  channels: categoryMap[catName]!.$2,
                  healthByChannelId:
                      catName == _boxingCategory ? _boxingHealth : null,
                  onChannelTap: widget.onChannelTap,
                ),
          SizedBox(
            height: ZplaySpacing.s24 + MediaQuery.paddingOf(context).bottom,
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Quick Channels Slider (user-added channels)
// ─────────────────────────────────────────────────────────────────────────────
class _QuickChannelsSlider extends StatelessWidget {
  final List<QuickChannel> channels;
  final Function(HardcodedChannel) onChannelTap;
  final VoidCallback onAddTap;
  final Function(String) onRemoveTap;

  const _QuickChannelsSlider({
    required this.channels,
    required this.onChannelTap,
    required this.onAddTap,
    required this.onRemoveTap,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final width = MediaQuery.sizeOf(context).width;
    final cardWidth = width < 600
        ? 140.0
        : width < 1000
        ? 160.0
        : 180.0;
    final posterH = cardWidth * 1.35;
    final totalH = posterH + 60;

    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: ZplaySpacing.s16,
        vertical: ZplaySpacing.s4,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                'Quick Channels',
                style: ZplayType.title.toStyle(color: tokens.textPrimary),
              ),
              const Spacer(),
              IconButton(
                icon: const Icon(Icons.add_circle_outline_rounded, size: 24),
                color: tokens.accent,
                tooltip: 'Add Quick Channel',
                onPressed: onAddTap,
              ),
            ],
          ),
          const SizedBox(height: 8),
          HoverScrollRail(
            height: totalH,
            itemCount: channels.length + 1,
            padding: const EdgeInsets.symmetric(horizontal: ZplaySpacing.s4),
            spacing: ZplaySpacing.s12,
            edgeTolerance: HoverScrollRail.slopEdgeTolerance,
            arrowStyle: RailArrowStyle.pointer,
            itemBuilder: (context, index) {
              if (index == channels.length) {
                return SizedBox(
                  width: cardWidth,
                  child: _QuickAddCard(onTap: onAddTap),
                );
              }
              final ch = channels[index];
              return SizedBox(
                width: cardWidth,
                child: _QuickChannelCard(
                  channel: ch,
                  onTap: () => onChannelTap(ch.toHardcoded()),
                  onRemove: () => onRemoveTap(ch.id),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

class _QuickChannelCard extends StatelessWidget {
  final QuickChannel channel;
  final VoidCallback onTap;
  final VoidCallback onRemove;

  const _QuickChannelCard({
    required this.channel,
    required this.onTap,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return FocusableCard(
      onTap: onTap,
      builder: (context, state) => GestureDetector(
        onLongPress: onRemove,
        child: Stack(
          children: [
            Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(ZplayLookRadius.card),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: channel.gradient,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Center(
                      child: channel.iconUrl != null
                          ? CachedNetworkImage(
                              imageUrl: channel.iconUrl!,
                              cacheManager: AppImageCache.manager,
                              fit: BoxFit.contain,
                              errorWidget: (_, __, ___) =>
                                  _QuickChannelIcon(channel.short),
                            )
                          : _QuickChannelIcon(channel.short),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          channel.name,
                          style: ZplayType.label.toStyle(
                            color: tokens.textPrimary,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          channel.category,
                          style: ZplayType.caption.toStyle(
                            color: tokens.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Positioned(
              top: 0,
              right: 0,
              child: FocusableCard(
                onTap: onRemove,
                builder: (context, closeState) => SizedBox(
                  width: FormFactorService.of(context) == FormFactor.compact
                      ? 40.0
                      : kMinInteractiveDimension,
                  height: FormFactorService.of(context) == FormFactor.compact
                      ? 40.0
                      : kMinInteractiveDimension,
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.all(ZplaySpacing.s4),
                      decoration: BoxDecoration(
                        color: tokens.danger,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.close_rounded,
                        color: tokens.textPrimary,
                        size: 14,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _QuickAddCard extends StatelessWidget {
  final VoidCallback onTap;
  const _QuickAddCard({required this.onTap});

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return FocusableCard(
      onTap: onTap,
      builder: (context, state) => Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(ZplayLookRadius.card),
          color: tokens.surface,
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.add_rounded, color: tokens.accent, size: 36),
            const SizedBox(height: 8),
            Text(
              'Add Channel',
              style: ZplayType.label.toStyle(color: tokens.accent),
            ),
          ],
        ),
      ),
    );
  }
}

class _QuickChannelIcon extends StatelessWidget {
  final String short;
  const _QuickChannelIcon(this.short);

  @override
  Widget build(BuildContext context) {
    return Text(
      short,
      style: ZplayType.titleLarge.toStyle(color: context.tokens.textPrimary),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Add Quick Channel Dialog
// ─────────────────────────────────────────────────────────────────────────────
class _AddQuickChannelDialog extends StatefulWidget {
  final void Function(QuickChannel) onAdd;

  const _AddQuickChannelDialog({required this.onAdd});

  @override
  State<_AddQuickChannelDialog> createState() => _AddQuickChannelDialogState();
}

class _AddQuickChannelDialogState extends State<_AddQuickChannelDialog> {
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _shortCtrl = TextEditingController();
  final _keywordsCtrl = TextEditingController();

  List<Color> _gradient = [const Color(0xFF7C5CFF), const Color(0xFF1A1A1A)];
  final List<List<Color>> _presetGradients = [
    [const Color(0xFF7C5CFF), const Color(0xFF1A1A1A)],
    [const Color(0xFFCC0000), const Color(0xFF1A1A1A)],
    [const Color(0xFF003366), const Color(0xFF0066CC)],
    [const Color(0xFFD4AF37), const Color(0xFF1A1A1A)],
    [const Color(0xFF00AA00), const Color(0xFF1A1A1A)],
    [const Color(0xFFFF6D00), const Color(0xFF1A1A1A)],
    [const Color(0xFF0066CC), const Color(0xFF003366)],
    [const Color(0xFFCC0000), const Color(0xFF001965)],
  ];

  String _selectedCategory = 'Quick';
  final List<String> _categories = [
    'Quick',
    'US',
    'UK',
    'CA',
    'Bay Area',
    'Sports',
    'News',
    'Movies',
    'Int. Sports',
  ];

  @override
  void dispose() {
    _nameCtrl.dispose();
    _shortCtrl.dispose();
    _keywordsCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return AlertDialog(
      backgroundColor: tokens.surfaceOverlay,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(ZplayLookRadius.panel),
      ),
      title: Text(
        'Add Quick Channel',
        style: ZplayType.title.toStyle(color: tokens.textPrimary),
      ),
      content: SizedBox(
        width: 360,
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  controller: _nameCtrl,
                  style: ZplayType.body.toStyle(color: tokens.textPrimary),
                  decoration: InputDecoration(
                    labelText: 'Channel Name',
                    labelStyle: ZplayType.body.toStyle(
                      color: tokens.textEmphasis,
                    ),
                    filled: true,
                    fillColor: tokens.fill,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(
                        ZplayLookRadius.control,
                      ),
                      borderSide: BorderSide.none,
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(
                        ZplayLookRadius.control,
                      ),
                      borderSide: BorderSide(color: tokens.accent),
                    ),
                  ),
                  validator: (v) =>
                      v == null || v.trim().isEmpty ? 'Required' : null,
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: TextFormField(
                        controller: _shortCtrl,
                        style: ZplayType.body.toStyle(
                          color: tokens.textPrimary,
                        ),
                        decoration: InputDecoration(
                          labelText: 'Short Code (optional)',
                          labelStyle: ZplayType.body.toStyle(
                            color: tokens.textEmphasis,
                          ),
                          filled: true,
                          fillColor: tokens.fill,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(
                              ZplayLookRadius.control,
                            ),
                            borderSide: BorderSide.none,
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(
                              ZplayLookRadius.control,
                            ),
                            borderSide: BorderSide(color: tokens.accent),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        value: _selectedCategory,
                        dropdownColor: tokens.surfaceOverlay,
                        style: ZplayType.body.toStyle(
                          color: tokens.textPrimary,
                        ),
                        decoration: InputDecoration(
                          labelText: 'Category',
                          labelStyle: ZplayType.body.toStyle(
                            color: tokens.textEmphasis,
                          ),
                          filled: true,
                          fillColor: tokens.fill,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(
                              ZplayLookRadius.control,
                            ),
                            borderSide: BorderSide.none,
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(
                              ZplayLookRadius.control,
                            ),
                            borderSide: BorderSide(color: tokens.accent),
                          ),
                        ),
                        items: _categories
                            .map(
                              (c) => DropdownMenuItem<String>(
                                value: c,
                                child: Text(
                                  c,
                                  style: ZplayType.body.toStyle(
                                    color: tokens.textPrimary,
                                  ),
                                ),
                              ),
                            )
                            .toList(),
                        onChanged: (v) =>
                            setState(() => _selectedCategory = v ?? 'Quick'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _keywordsCtrl,
                  style: ZplayType.body.toStyle(color: tokens.textPrimary),
                  decoration: InputDecoration(
                    labelText: 'Keywords (comma-separated)',
                    labelStyle: ZplayType.body.toStyle(
                      color: tokens.textEmphasis,
                    ),
                    hintText: 'e.g. cnn, news, international',
                    hintStyle: ZplayType.body.toStyle(color: tokens.textMuted),
                    filled: true,
                    fillColor: tokens.fill,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(
                        ZplayLookRadius.control,
                      ),
                      borderSide: BorderSide.none,
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(
                        ZplayLookRadius.control,
                      ),
                      borderSide: BorderSide(color: tokens.accent),
                    ),
                  ),
                  validator: (v) =>
                      v == null || v.trim().isEmpty ? 'Required' : null,
                ),
                const SizedBox(height: 16),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Gradient',
                    style: ZplayType.bodySmall.toStyle(
                      color: tokens.textEmphasis,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: _presetGradients.map((g) {
                    final isSelected = _gradient == g;
                    return FocusableCard(
                      onTap: () => setState(() => _gradient = g),
                      builder: (context, state) => Container(
                        width:
                            FormFactorService.of(context) == FormFactor.compact
                            ? 36
                            : kMinInteractiveDimension,
                        height:
                            FormFactorService.of(context) == FormFactor.compact
                            ? 36
                            : kMinInteractiveDimension,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(
                            ZplayLookRadius.chip,
                          ),
                          gradient: LinearGradient(colors: g),
                          border: Border.all(
                            color: isSelected
                                ? tokens.accent
                                : Colors.transparent,
                            width: 2,
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(
            'Cancel',
            style: ZplayType.label.toStyle(color: tokens.textEmphasis),
          ),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: tokens.accent,
            foregroundColor: tokens.onAccent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(ZplayLookRadius.control),
            ),
          ),
          onPressed: () {
            if (_formKey.currentState!.validate()) {
              final id = 'user_${DateTime.now().millisecondsSinceEpoch}';
              final name = _nameCtrl.text.trim();
              final shortVal = _shortCtrl.text.trim().isEmpty
                  ? name.substring(0, name.length > 3 ? 3 : name.length)
                      .toUpperCase()
                  : _shortCtrl.text.trim().toUpperCase();
              final channel = QuickChannel(
                id: id,
                name: name,
                short: shortVal,
                category: _selectedCategory,
                keywords: _keywordsCtrl.text
                    .trim()
                    .split(',')
                    .map((s) => s.trim())
                    .where((s) => s.isNotEmpty)
                    .toList(),
                gradient: _gradient,
              );
              widget.onAdd(channel);
              Navigator.pop(context);
            }
          },
          child: const Text('Add'),
        ),
      ],
    );
  }
}
