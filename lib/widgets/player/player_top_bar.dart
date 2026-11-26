// Adapted from VyseTV (GPL-3.0, Ayman): lib/screens/player/player_chrome.dart
import 'package:flutter/material.dart';
import '../../models/stream/stream_model.dart';
import '../../services/theme/design_tokens.dart';
import 'player_glass.dart';
import 'stream_bitrate_badge.dart';

/// The "now playing" strip across the top of the video player: back, the title
/// with its episode line and source tags, then the panel pills and tools.
class PlayerTopBar extends StatelessWidget {
  final String title;
  final String? subtitle;

  /// The source currently playing, shown as a tag under the title so the
  /// viewer can see which provider they are on. Null hides the tag.
  ///
  /// This used to be called `quality` and fed the source's raw `name`, which for
  /// a built-in ZPlayHTTP source is the scraped group tag — the sweep read
  /// `111477` next to the title on the 1.5.5 build. The value is the label the
  /// source list shows for the same source, from one rule
  /// (`StreamSource.providerLabel`), so a chip over the video and the row the
  /// user picked can no longer disagree.
  final String? sourceLabel;

  /// The stream behind [sourceLabel]; when set, its bitrate badge is shown
  /// beside the label. Null hides the badge.
  final StreamSource? source;

  /// Runtime for the badge's size-based estimate. Null falls back to the
  /// source name and HLS tiers.
  final int? runtimeMinutes;

  final VoidCallback onBack;

  final VoidCallback? onToggleEpisodes;
  final bool isEpisodesActive;

  /// Opens the in-player sources panel; null hides the Sources badge.
  final VoidCallback? onShowSources;
  final bool isSourcesActive;
  final VoidCallback? onScreenshot;
  final VoidCallback? onToggleAspect;
  final VoidCallback? onCast;
  final VoidCallback? onDownload;
  final bool isDownloading;
  final VoidCallback? onCopyStreamUrl;
  final VoidCallback? onLock;

  const PlayerTopBar({
    super.key,
    required this.title,
    this.subtitle,
    this.sourceLabel,
    this.source,
    this.runtimeMinutes,
    required this.onBack,
    this.onToggleEpisodes,
    this.isEpisodesActive = false,
    this.onShowSources,
    this.isSourcesActive = false,
    this.onScreenshot,
    this.onToggleAspect,
    this.onCast,
    this.onDownload,
    this.isDownloading = false,
    this.onCopyStreamUrl,
    this.onLock,
  });

  static Widget _tool(IconData icon, String tooltip, VoidCallback? onPressed) {
    return PlayerIconButton(
      size: 36,
      iconSize: 20,
      icon: Icon(icon),
      tooltip: tooltip,
      onPressed: onPressed,
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final hasSourceLabel = sourceLabel != null && sourceLabel!.isNotEmpty;
    final hasBadges = hasSourceLabel || source != null;
    final hasPills = onToggleEpisodes != null || onShowSources != null;
    final iconActions = <Widget>[
      if (onCopyStreamUrl != null)
        _tool(Icons.link_rounded, 'Copy Stream URL', onCopyStreamUrl),
      if (onScreenshot != null)
        _tool(Icons.camera_alt_outlined, 'Screenshot', onScreenshot),
      if (onDownload != null)
        PlayerIconButton(
          size: 36,
          iconSize: 20,
          icon: isDownloading
              ? SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: tokens.success,
                  ),
                )
              : const Icon(Icons.file_download_outlined),
          tooltip: isDownloading ? 'Downloading...' : 'Download Media',
          backgroundColor: isDownloading
              ? tokens.success.withValues(alpha: 0.2)
              : null,
          onPressed: onDownload,
        ),
      if (onLock != null)
        _tool(Icons.lock_outline_rounded, 'Lock Screen', onLock),
      if (onCast != null) _tool(Icons.cast_rounded, 'Cast', onCast),
    ];

    final actions = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (onToggleEpisodes != null)
          _TopBarBadge(
            icon: Icons.video_library_rounded,
            label: 'Episodes',
            active: isEpisodesActive,
            onTap: onToggleEpisodes!,
          ),
        if (onShowSources != null) ...[
          if (onToggleEpisodes != null) const SizedBox(width: ZplaySpacing.s8),
          _TopBarBadge(
            icon: Icons.playlist_play_rounded,
            label: 'Sources',
            active: isSourcesActive,
            onTap: onShowSources!,
          ),
        ],
        if (iconActions.isNotEmpty) ...[
          if (hasPills) const SizedBox(width: ZplaySpacing.s8),
          Container(
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              color: tokens.textPrimary.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(ZplayRadius.full),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: iconActions),
          ),
        ],
      ],
    );

    return Container(
      padding: EdgeInsetsDirectional.only(
        top: MediaQuery.paddingOf(context).top + ZplaySpacing.s12,
        start: ZplaySpacing.s24,
        end: ZplaySpacing.s24,
        bottom: ZplaySpacing.s24,
      ),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            tokens.bg.withValues(alpha: 0.60),
            tokens.bg.withValues(alpha: 0.25),
            Colors.transparent,
          ],
        ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          // Back and its gaps are fixed and the title column keeps a floor, so
          // on a narrow view the actions scale down instead of leaving it.
          const reserved = 44 + ZplaySpacing.s16 + ZplaySpacing.s12 + 96;
          final actionsMax = (constraints.maxWidth - reserved).clamp(
            0.0,
            double.infinity,
          );
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              PlayerIconButton(
                size: 44,
                iconSize: 26,
                icon: const Icon(Icons.chevron_left_rounded),
                tooltip: 'Back',
                backgroundColor: tokens.bg.withValues(alpha: 0.20),
                borderRadius: ZplayRadius.full,
                onPressed: onBack,
              ),
              const SizedBox(width: ZplaySpacing.s16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      style: ZplayType.title
                          .toStyle(color: tokens.textPrimary)
                          .copyWith(
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.4,
                            shadows: const [
                              Shadow(
                                color: Color(0x99000000),
                                offset: Offset(0, 2),
                                blurRadius: 8,
                              ),
                            ],
                          ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (subtitle != null && subtitle!.isNotEmpty) ...[
                      const SizedBox(height: ZplaySpacing.s2),
                      Text(
                        subtitle!,
                        style: ZplayType.label
                            .toStyle(color: tokens.textEmphasis)
                            .copyWith(
                              fontWeight: FontWeight.w400,
                              shadows: const [
                                Shadow(
                                  color: Color(0x99000000),
                                  offset: Offset(0, 1),
                                  blurRadius: 4,
                                ),
                              ],
                            ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                    if (hasBadges) ...[
                      const SizedBox(height: ZplaySpacing.s4),
                      Wrap(
                        spacing: 6,
                        runSpacing: ZplaySpacing.s4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (hasSourceLabel)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: ZplaySpacing.s2,
                              ),
                              decoration: BoxDecoration(
                                color: tokens.textPrimary.withValues(
                                  alpha: ZplayOpacity.overlayHover,
                                ),
                                borderRadius: ZplayRadius.xsAll,
                              ),
                              child: Text(
                                sourceLabel!.toUpperCase(),
                                style: ZplayType.overline
                                    .toStyle(color: tokens.textPrimary)
                                    .copyWith(
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: 0.6,
                                    ),
                              ),
                            ),
                          if (source != null)
                            StreamBitrateBadge(
                              source: source!,
                              runtimeMinutes: runtimeMinutes,
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: ZplaySpacing.s12),
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: actionsMax),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: AlignmentDirectional.centerEnd,
                  child: actions,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// The Episodes / Sources pill: a capsule on a translucent wash, with an accent
/// border and glow while its panel is the one open.
class _TopBarBadge extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;

  const _TopBarBadge({
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return FocusableInkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(ZplayRadius.full),
      child: AnimatedContainer(
        duration: ZplayMotion.of(context, ZplayMotion.fast),
        padding: const EdgeInsets.symmetric(
          horizontal: ZplaySpacing.s12,
          vertical: ZplaySpacing.s8,
        ),
        decoration: BoxDecoration(
          color: active
              ? PlayerTheme.accent.withValues(alpha: 0.30)
              : tokens.textPrimary.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(ZplayRadius.full),
          border: Border.all(
            color: active
                ? PlayerTheme.accent.withValues(alpha: 0.85)
                : Colors.transparent,
            width: 1.2,
          ),
          boxShadow: active
              ? [
                  BoxShadow(
                    color: PlayerTheme.accent.withValues(alpha: 0.35),
                    blurRadius: 10,
                    offset: const Offset(0, 2),
                  ),
                ]
              : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 18,
              color: active ? tokens.accent : tokens.textPrimary,
            ),
            const SizedBox(width: 7),
            Text(
              label,
              style: ZplayType.label
                  .toStyle(color: tokens.textPrimary)
                  .copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.1),
            ),
          ],
        ),
      ),
    );
  }
}
