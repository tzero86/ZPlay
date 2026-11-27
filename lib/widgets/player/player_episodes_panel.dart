import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../../dpad/dpad_traversal.dart';
import '../../models/movie/video.dart';
import '../../services/theme/design_tokens.dart';
import 'player_glass.dart';
import 'player_panel.dart';
import '../../services/storage/app_image_cache.dart';
import '../common/focusable_card.dart';

/// The side panel's Episodes pane: season pills and episode cards, landing on
/// the playing episode.
class PlayerEpisodesPanel extends StatefulWidget {
  final List<Video> videos;
  final Video? currentEpisode;
  final Function(Video selectedEpisode) onEpisodeSelected;
  final VoidCallback onClose;

  /// The season (or 50-episode batch) to show first, when it exists; the one
  /// holding [currentEpisode] otherwise.
  final int? initialSeason;

  /// Told each time the viewer picks another season, so a host can hand it
  /// back as [initialSeason] when the pane is built again.
  final ValueChanged<int>? onSeasonChanged;

  const PlayerEpisodesPanel({
    super.key,
    required this.videos,
    this.currentEpisode,
    required this.onEpisodeSelected,
    required this.onClose,
    this.initialSeason,
    this.onSeasonChanged,
  });

  @override
  State<PlayerEpisodesPanel> createState() => _PlayerEpisodesPanelState();
}

class _PlayerEpisodesPanelState extends State<PlayerEpisodesPanel> {
  final ScrollController _scrollController = ScrollController();
  late int _selectedSeason;
  String? _selectedEpisodeId;
  final FocusNode _currentNode = FocusNode(debugLabel: 'EpisodesCurrent');

  List<int> _seasons = [];
  Map<int, List<Video>> _seasonEpisodes = {};
  Map<int, String> _seasonLabels = {};

  @override
  void initState() {
    super.initState();
    _organizeSeasons();

    _selectedEpisodeId = widget.currentEpisode?.id;

    // Find the season/batch containing the current episode
    int initialSeason = _seasons.isNotEmpty ? _seasons.first : 1;
    if (widget.currentEpisode != null) {
      for (final entry in _seasonEpisodes.entries) {
        final hasEp = entry.value.any(
          (v) =>
              v.id == widget.currentEpisode?.id ||
              (v.episode != null &&
                  v.episode == widget.currentEpisode?.episode),
        );
        if (hasEp) {
          initialSeason = entry.key;
          break;
        }
      }
    }
    if (widget.initialSeason != null &&
        _seasons.contains(widget.initialSeason)) {
      initialSeason = widget.initialSeason!;
    }
    _selectedSeason = initialSeason;

    // Auto-scroll to currently playing episode and active season tab on open
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollToCurrentEpisode(immediate: true);
      _landHosted();
    });
  }

  /// Hosted, arriving puts the ring on the playing episode (the reveal scrolls
  /// it into view), unless the viewer is walking the tab strip.
  void _landHosted() {
    if (!mounted || PlayerPanel.stripFocused(context)) return;
    _focusCurrent(3);
  }

  /// A card far down the list is built only once the jump to it has laid the
  /// list out again, so this waits up to [frames] frames for it.
  void _focusCurrent(int frames) {
    if (!mounted) return;
    if (_currentNode.context != null && _currentNode.canRequestFocus) {
      Dpad.giveFocus(_currentNode);
      return;
    }
    if (frames <= 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => _focusCurrent(frames - 1));
    WidgetsBinding.instance.scheduleFrame();
  }

  void _organizeSeasons() {
    final map = <int, List<Video>>{};
    final distinctSeasons = widget.videos.map((v) => v.season ?? 1).toSet();

    if (distinctSeasons.length > 1) {
      for (final video in widget.videos) {
        final s = video.season ?? 1;
        map.putIfAbsent(s, () => []).add(video);
      }
      final seasons = map.keys.toList()..sort();
      for (final s in seasons) {
        map[s]!.sort((a, b) => (a.episode ?? 0).compareTo(b.episode ?? 0));
      }
      _seasons = seasons;
      _seasonEpisodes = map;
      _seasonLabels = {for (final s in seasons) s: 'Season $s'};
    } else if (widget.videos.length > 50) {
      // Group single season with 50+ episodes into 50-episode tabs (e.g. 1-50, 51-100)
      const chunkSize = 50;
      final sortedVideos = List<Video>.from(widget.videos)
        ..sort((a, b) => (a.episode ?? 0).compareTo(b.episode ?? 0));

      final batchKeys = <int>[];
      final batchLabels = <int, String>{};

      for (int i = 0; i < sortedVideos.length; i += chunkSize) {
        final batchNum = (i ~/ chunkSize) + 1;
        final end = (i + chunkSize < sortedVideos.length)
            ? i + chunkSize
            : sortedVideos.length;
        final chunk = sortedVideos.sublist(i, end);
        final startEp = chunk.first.episode ?? (i + 1);
        final endEp = chunk.last.episode ?? end;

        map[batchNum] = chunk;
        batchKeys.add(batchNum);
        batchLabels[batchNum] = '$startEp - $endEp';
      }

      _seasons = batchKeys;
      _seasonEpisodes = map;
      _seasonLabels = batchLabels;
    } else {
      const s = 1;
      map[s] = List<Video>.from(widget.videos)
        ..sort((a, b) => (a.episode ?? 0).compareTo(b.episode ?? 0));
      _seasons = [s];
      _seasonEpisodes = map;
      _seasonLabels = {s: 'Season 1'};
    }
  }

  void _scrollToCurrentEpisode({bool immediate = false}) {
    if (!mounted || widget.currentEpisode == null) return;

    final currentList = _seasonEpisodes[_selectedSeason] ?? [];
    final idx = currentList.indexWhere(
      (v) => v.id == widget.currentEpisode?.id,
    );
    if (idx < 0) return;

    // Approximate card height: 110px compact, 180px expanded
    final targetOffset = (idx * 116.0).clamp(
      0.0,
      _scrollController.hasClients
          ? _scrollController.position.maxScrollExtent
          : 9999.0,
    );

    if (immediate) {
      if (_scrollController.hasClients) {
        _scrollController.jumpTo(targetOffset);
      } else {
        Future.delayed(const Duration(milliseconds: 60), () {
          if (mounted && _scrollController.hasClients) {
            _scrollController.jumpTo(targetOffset);
          }
        });
      }
    } else {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          targetOffset,
          duration: const Duration(milliseconds: 320),
          curve: ZplayMotion.standard,
        );
      }
    }
  }

  void _selectSeason(int season) {
    if (_selectedSeason == season) return;
    setState(() {
      _selectedSeason = season;
      final episodesInSeason = _seasonEpisodes[season] ?? [];
      if (episodesInSeason.isNotEmpty) {
        _selectedEpisodeId = episodesInSeason.first.id;
      }
    });

    widget.onSeasonChanged?.call(season);

    if (_scrollController.hasClients) {
      _scrollController.jumpTo(0.0);
    }
  }

  void _handleEpisodeTap(Video video) {
    if (_selectedEpisodeId == video.id) {
      // Second tap on the selected card -> open sources panel!
      widget.onEpisodeSelected(video);
    } else {
      // First tap -> select and smoothly expand card
      setState(() {
        _selectedEpisodeId = video.id;
      });
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _currentNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _buildHosted();
  }

  bool _isCurrent(Video video) =>
      widget.currentEpisode?.id == video.id ||
      (widget.currentEpisode?.season == video.season &&
          widget.currentEpisode?.episode == video.episode);

  Widget _buildHosted() {
    final tokens = context.tokens;
    final episodes = _seasonEpisodes[_selectedSeason] ?? [];
    final currentIdx = episodes.indexWhere(_isCurrent);
    return LayoutBuilder(
      builder: (context, c) {
        final isCompact = c.maxWidth < 400;
        return ListView(
          controller: _scrollController,
          padding: const EdgeInsets.symmetric(
            horizontal: ZplaySpacing.s8,
            vertical: ZplaySpacing.s8,
          ),
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: ZplaySpacing.s12,
                vertical: ZplaySpacing.s4,
              ),
              child: Text(
                '${_seasonLabels[_selectedSeason] ?? "Season $_selectedSeason"} • ${episodes.length} Episodes',
                style: ZplayType.bodySmall
                    .copyWith(weight: FontWeight.w500)
                    .toStyle(color: tokens.textSecondary),
              ),
            ),
            if (_seasons.length > 1)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: ZplaySpacing.s4,
                  vertical: ZplaySpacing.s8,
                ),
                // Pills wrap rather than scroll sideways: one Scrollable, and
                // every season a plain Left/Right/Down away.
                child: Wrap(
                  spacing: ZplaySpacing.s8,
                  runSpacing: ZplaySpacing.s8,
                  children: [for (final s in _seasons) _buildSeasonPill(s)],
                ),
              ),
            for (var i = 0; i < episodes.length; i++)
              Padding(
                key: ValueKey('episode-${episodes[i].id}'),
                padding: const EdgeInsets.only(bottom: 10),
                child: _buildEpisodeCard(
                  video: episodes[i],
                  index: i,
                  isCurrentPlaying: _isCurrent(episodes[i]),
                  isSelected: _selectedEpisodeId == episodes[i].id,
                  isCompact: isCompact,
                  focusNode: i == currentIdx ? _currentNode : null,
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildSeasonPill(int season) {
    final tokens = context.tokens;
    final isActive = season == _selectedSeason;
    final tabLabel = _seasonLabels[season] ?? 'Season $season';
    return FocusableInkWell(
      onTap: () => _selectSeason(season),
      borderRadius: ZplayRadius.smAll,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 6,
        ),
        decoration: BoxDecoration(
          color: isActive
              ? PlayerTheme.accent.withValues(alpha: 0.28)
              : tokens.textPrimary.withValues(
                  alpha: ZplayOpacity.borderSubtle,
                ),
          borderRadius: ZplayRadius.smAll,
          border: Border.all(
            color: isActive
                ? PlayerTheme.accent.withValues(alpha: 0.80)
                : tokens.textPrimary.withValues(
                    alpha: ZplayOpacity.borderMedium,
                  ),
            width: 1.2,
          ),
          boxShadow: isActive
              ? [
                  BoxShadow(
                    color: PlayerTheme.accent.withValues(
                      alpha: 0.35,
                    ),
                    blurRadius: 10,
                    offset: const Offset(0, 2),
                  ),
                ]
              : null,
        ),
        alignment: Alignment.center,
        child: Text(
          tabLabel,
          style: ZplayType.label
              .copyWith(
                weight: isActive
                    ? FontWeight.w700
                    : FontWeight.w500,
              )
              .toStyle(
                color: isActive
                    ? tokens.textPrimary
                    : tokens.textEmphasis,
              ),
        ),
      ),
    );
  }

  Widget _buildEpisodeCard({
    required Video video,
    required int index,
    required bool isCurrentPlaying,
    required bool isSelected,
    required bool isCompact,
    FocusNode? focusNode,
  }) {
    final tokens = context.tokens;
    final epNum = video.episode ?? (index + 1);
    final epTitle = video.title.isNotEmpty ? video.title : 'Episode $epNum';
    final hasOverview =
        video.overview != null && video.overview!.trim().isNotEmpty;

    return FocusableCard(
      focusNode: focusNode,
      onTap: () => _handleEpisodeTap(video),
      builder: (context, state) {
        final isHovered = state.highlighted;
        return AnimatedScale(
          scale: isSelected ? 1.0 : (isHovered ? 1.015 : 1.0),
          duration: const Duration(milliseconds: 180),
          curve: ZplayMotion.standard,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 240),
            curve: ZplayMotion.standard,
            decoration: BoxDecoration(
              color: isSelected
                  ? tokens.surface
                  : (isHovered
                        ? tokens.textPrimary.withValues(
                            alpha: ZplayOpacity.overlayHover,
                          )
                        : tokens.bg.withValues(alpha: 0.12)),
              borderRadius: ZplayRadius.mdAll,
              border: Border.all(
                color: isSelected
                    ? PlayerTheme.accent
                    : (isCurrentPlaying
                          ? tokens.success.withValues(alpha: 0.70)
                          : (isHovered
                                ? tokens.textPrimary.withValues(alpha: 0.28)
                                : tokens.textPrimary.withValues(
                                    alpha: ZplayOpacity.borderMedium,
                                  ))),
                width: isSelected ? 1.8 : 1.0,
              ),
              boxShadow: [
                if (isSelected)
                  BoxShadow(
                    color: PlayerTheme.accent.withValues(alpha: 0.30),
                    blurRadius: 18,
                    offset: const Offset(0, 4),
                  )
                else if (isHovered)
                  BoxShadow(
                    color: tokens.bg.withValues(alpha: 0.50),
                    blurRadius: 12,
                    offset: const Offset(0, 3),
                  ),
              ],
            ),
            padding: EdgeInsets.all(isCompact ? 10 : ZplaySpacing.s12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Top Row: Thumbnail + Episode Info
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Thumbnail Container
                    ClipRRect(
                      borderRadius: ZplayRadius.smAll,
                      child: Container(
                        width: isSelected ? 116 : (isCompact ? 92 : 104),
                        height: isSelected ? 68 : (isCompact ? 56 : 62),
                        color: tokens.surface,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            if (video.thumbnail != null &&
                                video.thumbnail!.isNotEmpty)
                              CachedNetworkImage(
                                imageUrl: video.thumbnail!,
                                cacheManager: AppImageCache.manager,
                                fit: BoxFit.cover,
                                errorWidget: (_, __, ___) =>
                                    _buildThumbPlaceholder(epNum),
                              )
                            else
                              _buildThumbPlaceholder(epNum),

                            // Subtle dark gradient overlay
                            Container(
                              decoration: const BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [
                                    Colors.transparent,
                                    Color(0x99000000),
                                  ],
                                ),
                              ),
                            ),

                            // Episode Badge on Thumbnail
                            Positioned(
                              left: 5,
                              bottom: 5,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 5,
                                  vertical: 1.5,
                                ),
                                decoration: BoxDecoration(
                                  color: tokens.bg.withValues(alpha: 0.75),
                                  borderRadius: ZplayRadius.xsAll,
                                ),
                                child: Text(
                                  'EP $epNum',
                                  style: ZplayType.overline
                                      .copyWith(
                                        weight: FontWeight.w800,
                                        letterSpacing: 0.4,
                                      )
                                      .toStyle(color: tokens.textPrimary),
                                ),
                              ),
                            ),

                            // Center Play Icon Indicator
                            if (isSelected || isHovered)
                              Center(
                                child: Container(
                                  padding: const EdgeInsets.all(6),
                                  decoration: BoxDecoration(
                                    color:
                                        (isSelected
                                                ? PlayerTheme.accent
                                                : tokens.bg)
                                            .withValues(alpha: 0.85),
                                    shape: BoxShape.circle,
                                  ),
                                  child: Icon(
                                    Icons.play_arrow_rounded,
                                    color: tokens.textPrimary,
                                    size: 16,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),

                    const SizedBox(width: ZplaySpacing.s12),

                    // Episode Title & Details
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _metaLine(
                            children: [
                              // "NOW PLAYING" Badge
                              if (isCurrentPlaying) ...[
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 2,
                                  ),
                                  margin: const EdgeInsets.only(right: 6),
                                  decoration: BoxDecoration(
                                    color: tokens.success.withValues(
                                      alpha: 0.20,
                                    ),
                                    borderRadius: ZplayRadius.xsAll,
                                    border: Border.all(
                                      color: tokens.success.withValues(
                                        alpha: 0.60,
                                      ),
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Container(
                                        width: 6,
                                        height: 6,
                                        decoration: BoxDecoration(
                                          color: tokens.success,
                                          shape: BoxShape.circle,
                                        ),
                                      ),
                                      const SizedBox(width: ZplaySpacing.s4),
                                      Flexible(
                                        child: Text(
                                          'PLAYING',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: ZplayType.overline
                                              .copyWith(
                                                weight: FontWeight.w800,
                                                letterSpacing: 0.5,
                                              )
                                              .toStyle(color: tokens.success),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],

                              if (video.released != null &&
                                  video.released!.isNotEmpty) ...[
                                Text(
                                  video.released!,
                                  style: ZplayType.caption.toStyle(
                                    color: tokens.textSecondary,
                                  ),
                                ),
                              ],
                            ],
                          ),

                          const SizedBox(height: 3),

                          // Episode Title
                          Text(
                            epTitle,
                            style: ZplayType.subtitle
                                .copyWith(
                                  weight: isSelected || isCurrentPlaying
                                      ? FontWeight.w700
                                      : FontWeight.w600,
                                  letterSpacing: -0.2,
                                )
                                .toStyle(
                                  color: isSelected
                                      ? tokens.accent
                                      : (isCurrentPlaying
                                            ? tokens.success
                                            : tokens.textPrimary),
                                ),
                            maxLines: isSelected ? 2 : 1,
                            overflow: TextOverflow.ellipsis,
                          ),

                          if (!isSelected && hasOverview) ...[
                            const SizedBox(height: 3),
                            Text(
                              video.overview!,
                              style: ZplayType.bodySmall.toStyle(
                                color: tokens.textSecondary,
                              ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),

                // Expanded Section for Selected Episode
                if (isSelected) ...[
                  const SizedBox(height: 10),
                  if (hasOverview) ...[
                    Text(
                      video.overview!,
                      style: ZplayType.bodySmall.toStyle(
                        color: tokens.textEmphasis,
                      ),
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: ZplaySpacing.s12),
                  ],

                  // "SELECT SOURCE / PLAY" Action Button
                  FocusableInkWell(
                    onTap: () => widget.onEpisodeSelected(video),
                    borderRadius: ZplayRadius.smAll,
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 38),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [PlayerTheme.accent, tokens.accentHover],
                        ),
                        borderRadius: ZplayRadius.smAll,
                        boxShadow: [
                          BoxShadow(
                            color: PlayerTheme.accent.withValues(alpha: 0.45),
                            blurRadius: 10,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.play_circle_filled_rounded,
                            color: tokens.onAccent,
                            size: 18,
                          ),
                          const SizedBox(width: ZplaySpacing.s8),
                          Flexible(
                            child: Text(
                              'Select Sources',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: ZplayType.label
                                  .copyWith(
                                    weight: FontWeight.w700,
                                    letterSpacing: 0.1,
                                  )
                                  .toStyle(color: tokens.onAccent),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _metaLine({required List<Widget> children}) => Wrap(
    runSpacing: 2,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: children,
  );

  Widget _buildThumbPlaceholder(int epNum) {
    final tokens = context.tokens;
    return Container(
      color: tokens.surface,
      alignment: Alignment.center,
      child: Icon(Icons.tv_rounded, color: tokens.textDisabled, size: 26),
    );
  }
}
