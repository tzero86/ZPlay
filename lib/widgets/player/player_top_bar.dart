// Adapted from VyseTV (GPL-3.0, Ayman): lib/screens/player/player_chrome.dart
import 'dart:math' as math;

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

  /// Narrowest the actions may be scaled before tools fold into "More".
  static const double _minActionScale = 0.8;

  /// Width of one round tool, and of the "More" button.
  static const double _toolSize = 36;

  /// The title's floor before the actions fold.
  static const double _titleFloor = 96;

  /// The title's floor once nothing else can fold.
  static const double _titleMin = 48;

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
    final downloadLabel = isDownloading ? 'Downloading...' : 'Download Media';
    // The tools, in the order a "More" menu lists them when they fold.
    final menuTools = <_MenuTool>[
      if (onCopyStreamUrl != null)
        _MenuTool(Icons.link_rounded, 'Copy Stream URL', onCopyStreamUrl!),
      if (onScreenshot != null)
        _MenuTool(Icons.camera_alt_outlined, 'Screenshot', onScreenshot!),
      if (onDownload != null)
        _MenuTool(Icons.file_download_outlined, downloadLabel, onDownload!),
      if (onLock != null)
        _MenuTool(Icons.lock_outline_rounded, 'Lock Screen', onLock!),
      if (onCast != null) _MenuTool(Icons.cast_rounded, 'Cast', onCast!),
    ];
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
          tooltip: downloadLabel,
          backgroundColor: isDownloading
              ? tokens.success.withValues(alpha: 0.2)
              : null,
          onPressed: onDownload,
        ),
      if (onLock != null)
        _tool(Icons.lock_outline_rounded, 'Lock Screen', onLock),
      if (onCast != null) _tool(Icons.cast_rounded, 'Cast', onCast),
    ];

    final episodesPill = onToggleEpisodes == null
        ? null
        : _TopBarBadge(
            icon: Icons.video_library_rounded,
            label: 'Episodes',
            active: isEpisodesActive,
            onTap: onToggleEpisodes!,
          );
    final sourcesPill = onShowSources == null
        ? null
        : _TopBarBadge(
            icon: Icons.playlist_play_rounded,
            label: 'Sources',
            active: isSourcesActive,
            onTap: onShowSources!,
          );

    Widget toolsCapsule(List<Widget> children) => Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: tokens.textPrimary.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(ZplayRadius.full),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: children),
    );

    /// The actions at a fold level: 0 shows everything, 1 folds the tools
    /// into "More", 2 folds Episodes in as well.
    Widget actionsAt(int fold) {
      final folded = <_MenuTool>[
        if (fold >= 2 && onToggleEpisodes != null)
          _MenuTool(Icons.video_library_rounded, 'Episodes', onToggleEpisodes!),
        if (fold >= 1) ...menuTools,
      ];
      final pills = <Widget>[
        if (episodesPill != null && fold < 2) episodesPill,
        ?sourcesPill,
      ];
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < pills.length; i++) ...[
            if (i > 0) const SizedBox(width: ZplaySpacing.s8),
            pills[i],
          ],
          if (fold == 0 && iconActions.isNotEmpty) ...[
            if (pills.isNotEmpty) const SizedBox(width: ZplaySpacing.s8),
            toolsCapsule(iconActions),
          ],
          if (folded.isNotEmpty) ...[
            if (pills.isNotEmpty) const SizedBox(width: ZplaySpacing.s8),
            toolsCapsule([_MoreButton(tools: folded)]),
          ],
        ],
      );
    }

    // Natural widths, measured once, to pick how much folds.
    final textScaler = MediaQuery.textScalerOf(context);
    final pillText = DefaultTextStyle.of(context).style.merge(_TopBarBadge.labelStyle(tokens));
    double pillWidth(String label) {
      final painter = TextPainter(
        text: TextSpan(text: label, style: pillText),
        textDirection: TextDirection.ltr,
        textScaler: textScaler,
        maxLines: 1,
      )..layout();
      final w = painter.width;
      painter.dispose();
      return _TopBarBadge.chromeWidth + w;
    }

    double widthAt(int fold) {
      final parts = <double>[
        if (onToggleEpisodes != null && fold < 2) pillWidth('Episodes'),
        if (onShowSources != null) pillWidth('Sources'),
        if (fold == 0 && iconActions.isNotEmpty)
          iconActions.length * _toolSize + 4,
        if (fold > 0 &&
            (menuTools.isNotEmpty || (fold >= 2 && onToggleEpisodes != null)))
          _toolSize + 4,
      ];
      if (parts.isEmpty) return 0;
      return parts.reduce((a, b) => a + b) +
          (parts.length - 1) * ZplaySpacing.s8;
    }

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
          // Back and its gaps are fixed and the title column keeps a floor.
          // On a narrow view the actions may scale a little (never below
          // [_minActionScale]); past that the tools fold into "More", then
          // Episodes does, and then the title gives up its floor. The
          // FittedBox stays as a last guard on an extreme width.
          const fixed = 44 + ZplaySpacing.s16 + ZplaySpacing.s12;
          double room(double titleFloor) =>
              (constraints.maxWidth - fixed - titleFloor).clamp(
                0.0,
                double.infinity,
              );
          var actionsMax = room(_titleFloor);
          var fold = 0;
          while (fold < 2 && widthAt(fold) * _minActionScale > actionsMax) {
            if (widthAt(fold + 1) == widthAt(fold)) break;
            fold++;
          }
          if (widthAt(fold) > actionsMax) {
            actionsMax = math.max(actionsMax, room(_titleMin));
          }
          final shownActions = fold == 0 ? actions : actionsAt(fold);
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
                  child: shownActions,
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
  /// Everything in a pill but its label: padding, icon, gap and border.
  static const double chromeWidth = ZplaySpacing.s12 * 2 + 18 + 7 + 1.2 * 2;

  static TextStyle labelStyle(ZplayTokens tokens) => ZplayType.label
      .toStyle(color: tokens.textPrimary)
      .copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.1);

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
        constraints: const BoxConstraints(minHeight: 36),
        alignment: Alignment.center,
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
            Text(label, style: labelStyle(tokens)),
          ],
        ),
      ),
    );
  }
}

/// A tool folded into the strip's "More" menu.
class _MenuTool {
  const _MenuTool(this.icon, this.label, this.onTap);
  final IconData icon;
  final String label;
  final VoidCallback onTap;
}

/// The folded tools behind one round button, opened as a popup menu (focusable
/// items, so a remote walks it like any other menu).
class _MoreButton extends StatelessWidget {
  const _MoreButton({required this.tools});
  final List<_MenuTool> tools;

  Future<void> _open(BuildContext context) async {
    final box = context.findRenderObject()! as RenderBox;
    final overlay =
        Navigator.of(context).overlay!.context.findRenderObject()! as RenderBox;
    final rect = Rect.fromPoints(
      box.localToGlobal(Offset.zero, ancestor: overlay),
      box.localToGlobal(box.size.bottomRight(Offset.zero), ancestor: overlay),
    );
    final picked = await showMenu<_MenuTool>(
      context: context,
      position: RelativeRect.fromRect(rect, Offset.zero & overlay.size),
      items: [
        for (final t in tools)
          PopupMenuItem<_MenuTool>(
            value: t,
            child: Row(
              children: [
                Icon(t.icon, size: 20),
                const SizedBox(width: ZplaySpacing.s12),
                Text(t.label),
              ],
            ),
          ),
      ],
    );
    picked?.onTap();
  }

  @override
  Widget build(BuildContext context) => PlayerIconButton(
    size: PlayerTopBar._toolSize,
    iconSize: 20,
    icon: const Icon(Icons.more_horiz_rounded),
    tooltip: 'More',
    onPressed: () => _open(context),
  );
}
