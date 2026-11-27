// Adapted from VyseTV (GPL-3.0, Ayman): lib/screens/player/player_chrome.dart
// (PlayerDock, PlayKey, _Skip, _Capsule, _Tool). ZPlay keeps its own control
// order, focus nodes, tooltips and gating; the look is VyseTV's.
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../../l10n/l10n.dart';
import '../../models/player/player_chapter.dart';
import '../../models/player/skip_segment_model.dart';
import '../../services/layout/form_factor.dart';
import '../../services/theme/design_tokens.dart';
import 'player_glass.dart';
import 'player_seek_bar.dart';
import 'player_volume_control.dart';
import '../common/focusable_card.dart';

/// Full bottom transport bar containing timeline scrubber, play controls, and menu triggers.
class PlayerTransport extends StatelessWidget {
  final bool isPlaying;

  /// The playhead and the buffered edge, handed to the timeline as listenables
  /// so a tick repaints the bar rather than this whole row.
  final ValueListenable<Duration> positionListenable;
  final Duration duration;
  final ValueListenable<Duration?> bufferedListenable;
  final List<MediaSkipSegment> skipSegments;
  final double volume;
  final bool isMuted;
  final double playbackRate;
  final bool isSubtitlesActive;
  final bool isSubSyncActive;
  final bool isAudioActive;
  final bool isEpisodesActive;
  final bool isFullscreen;
  final bool hasPrevEpisode;
  final bool hasNextEpisode;

  /// The node the player hands focus to when the HUD opens, attached to the
  /// play/pause button so an open HUD lands on a control a remote can act on.
  final FocusNode? entryFocusNode;

  /// The dock tools' nodes, so the player can hand focus back to the tool a
  /// side-panel tab was opened from. Optional; each tool owns one otherwise.
  final FocusNode? episodesFocusNode;
  final FocusNode? aspectFocusNode;
  final FocusNode? speedFocusNode;
  final FocusNode? audioFocusNode;
  final FocusNode? subtitlesFocusNode;

  // Actions
  final VoidCallback onPlayPause;
  final ValueChanged<Duration> onSeek;
  final VoidCallback onSeekBack10;
  final VoidCallback onSeekForward10;
  final ValueChanged<double> onVolumeChanged;
  final VoidCallback onToggleMute;
  final VoidCallback? onToggleEpisodes;
  final VoidCallback onToggleAspectMenu;
  final VoidCallback onToggleSpeedMenu;
  final VoidCallback onToggleAudioMenu;
  final VoidCallback onToggleSubtitleMenu;
  final VoidCallback onToggleSubSync;
  final VoidCallback onToggleFullscreen;
  final VoidCallback? onPrevEpisode;
  final VoidCallback? onNextEpisode;
  final ValueChanged<bool>? onScrubbingChanged;

  /// Chapter marks for the rail; none until a source provides them.
  final List<PlayerChapter> chapters;

  /// False while the chrome is hidden, so a position tick paints nothing.
  final bool ticking;

  const PlayerTransport({
    super.key,
    required this.isPlaying,
    required this.positionListenable,
    required this.duration,
    required this.bufferedListenable,
    this.skipSegments = const [],
    required this.volume,
    required this.isMuted,
    required this.playbackRate,
    required this.isSubtitlesActive,
    required this.isSubSyncActive,
    required this.isAudioActive,
    this.isEpisodesActive = false,
    required this.isFullscreen,
    this.hasPrevEpisode = false,
    this.hasNextEpisode = false,
    this.entryFocusNode,
    this.episodesFocusNode,
    this.aspectFocusNode,
    this.speedFocusNode,
    this.audioFocusNode,
    this.subtitlesFocusNode,
    required this.onPlayPause,
    required this.onSeek,
    required this.onSeekBack10,
    required this.onSeekForward10,
    required this.onVolumeChanged,
    required this.onToggleMute,
    this.onToggleEpisodes,
    required this.onToggleAspectMenu,
    required this.onToggleSpeedMenu,
    required this.onToggleAudioMenu,
    required this.onToggleSubtitleMenu,
    required this.onToggleSubSync,
    required this.onToggleFullscreen,
    this.onPrevEpisode,
    this.onNextEpisode,
    this.onScrubbingChanged,
    this.chapters = const <PlayerChapter>[],
    this.ticking = true,
  });

  // The dock's vertical layout, shared by [build] and [reservedHeight].
  static const double _padTop = ZplaySpacing.s32;
  static const double _padTopCompact = ZplaySpacing.s24;
  static const double _padBottom = ZplaySpacing.s24;
  static const double _padBottomCompact = 14;
  static const double _railGap = ZplaySpacing.s8;
  static const double _railGapCompact = ZplaySpacing.s4;
  static const double _playKeySize = 54;
  static const double _playKeySizeCompact = 46;

  /// The height the dock occupies above the bottom safe inset: padding,
  /// the rail's caption and hit box, the gap and the control row, rounded up
  /// to the next 4 dp. Anything that floats over the video above the dock
  /// (the skip button) sits on top of it.
  ///
  /// Measured at 1x text: wide is 32 + 16 caption + 4 + 36 rail + 8 + 54 row
  /// + 24 = 174; compact is 24 + 16 + 4 + 36 + 4 + 48 + 14 = 146.
  static double reservedHeight({required bool compact}) => compact ? 148 : 176;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final l10n = l10nOf(context);
    final screenWidth = MediaQuery.sizeOf(context).width;
    final isCompact = screenWidth < 680;
    final isDesktop =
        !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);
    // The fullscreen control exists on a television too; without it the row ended
    // at the subtitle-sync button and the remote had no fullscreen button at all.
    // Reading it from the shell's classifier rather than the platform keeps the
    // decision in the one place that answers "what is this running on".
    final isTelevision = FormFactorService.of(context) == FormFactor.television;
    // VyseTV's skip key is 46/29 and its tool 40/22; a phone keeps today's
    // smaller targets so the row still fits a narrow screen.
    final skipSize = isCompact ? 40.0 : 46.0;
    final skipIconSize = isCompact ? 26.0 : 29.0;
    final toolSize = isCompact ? 36.0 : 40.0;
    final toolIconSize = isCompact ? 20.0 : 22.0;
    final gap = isCompact ? 2.0 : 4.0;

    Widget tool({
      required IconData icon,
      required String tooltip,
      required VoidCallback? onPressed,
      bool active = false,
      Color? activeColor,
      bool showActiveBadge = false,
      Color? badgeColor,
      FocusNode? focusNode,
    }) => PlayerIconButton(
      focusNode: focusNode,
      size: toolSize,
      iconSize: toolIconSize,
      icon: Icon(icon),
      tooltip: tooltip,
      active: active,
      activeColor: activeColor,
      showActiveBadge: showActiveBadge,
      badgeColor: badgeColor,
      borderRadius: 11,
      onPressed: onPressed,
    );

    return Container(
      padding: EdgeInsets.fromLTRB(
        isCompact ? 14 : 28,
        isCompact ? _padTopCompact : _padTop,
        isCompact ? 14 : 28,
        isCompact ? _padBottomCompact : _padBottom,
      ),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [
            tokens.bg.withValues(alpha: 0.70),
            tokens.bg.withValues(alpha: 0.30),
            Colors.transparent,
          ],
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // The caption line over the painted rail.
          PlayerSeekBar(
            positionListenable: positionListenable,
            duration: duration,
            bufferedListenable: bufferedListenable,
            skipSegments: skipSegments,
            onSeek: onSeek,
            onScrubbingChanged: onScrubbingChanged,
            chapters: chapters,
            ticking: ticking,
            playbackRate: playbackRate,
          ),

          SizedBox(height: isCompact ? _railGapCompact : _railGap),

          // The control row. Its left-to-right order is the D-pad's: the HUD
          // opens on the play key and every other control is reached with Right.
          Row(
            children: [
              _PlayKey(
                isPlaying: isPlaying,
                size: isCompact ? _playKeySizeCompact : _playKeySize,
                iconSize: isCompact ? 28 : 32,
                onTap: onPlayPause,
                focusNode: entryFocusNode,
              ),

              SizedBox(width: isCompact ? ZplaySpacing.s8 : 10),

              PlayerIconButton(
                size: skipSize,
                iconSize: skipIconSize,
                icon: const Icon(Icons.replay_10_rounded),
                tooltip: l10n.playerSeekBack,
                onPressed: onSeekBack10,
              ),

              SizedBox(width: gap),

              PlayerIconButton(
                size: skipSize,
                iconSize: skipIconSize,
                icon: const Icon(Icons.forward_10_rounded),
                tooltip: l10n.playerSeekForward,
                onPressed: onSeekForward10,
              ),

              // The full slider on wide screens, the mute button on compact.
              if (!isCompact) ...[
                const SizedBox(width: 10),
                PlayerVolumeControl(
                  volume: volume,
                  isMuted: isMuted,
                  onVolumeChanged: onVolumeChanged,
                  onToggleMute: onToggleMute,
                ),
              ] else ...[
                SizedBox(width: gap),
                PlayerIconButton(
                  size: skipSize,
                  iconSize: toolIconSize,
                  icon: Icon(
                    isMuted || volume == 0
                        ? Icons.volume_off_rounded
                        : (volume > 1.0
                              ? Icons.volume_up_rounded
                              : Icons.volume_down_rounded),
                  ),
                  tooltip: isMuted ? l10n.playerUnmute : l10n.playerMute,
                  onPressed: onToggleMute,
                ),
              ],

              // Episode navigation, when there is room for it.
              if (!isCompact && (hasPrevEpisode || hasNextEpisode)) ...[
                const SizedBox(width: ZplaySpacing.s16),
                if (hasPrevEpisode && onPrevEpisode != null)
                  PlayerIconButton(
                    size: 40,
                    iconSize: 22,
                    icon: const Icon(Icons.skip_previous_rounded),
                    tooltip: l10n.playerPreviousEpisode,
                    onPressed: onPrevEpisode,
                  ),
                if (hasNextEpisode && onNextEpisode != null) ...[
                  const SizedBox(width: 6),
                  PlayerIconButton(
                    size: 40,
                    iconSize: 22,
                    icon: const Icon(Icons.skip_next_rounded),
                    tooltip: l10n.playerNextEpisode,
                    onPressed: onNextEpisode,
                  ),
                ],
              ],

              const Spacer(),

              _ToolCapsule(
                children: [
                  if (onToggleEpisodes != null)
                    tool(
                      icon: Icons.video_library_rounded,
                      tooltip: l10n.playerEpisodes,
                      focusNode: episodesFocusNode,
                      active: isEpisodesActive,
                      activeColor: PlayerTheme.accent,
                      onPressed: onToggleEpisodes,
                    ),
                  tool(
                    icon: Icons.aspect_ratio_rounded,
                    tooltip: l10n.playerAspectRatio,
                    focusNode: aspectFocusNode,
                    onPressed: onToggleAspectMenu,
                  ),
                  tool(
                    icon: Icons.speed_rounded,
                    tooltip: l10n.playerPlaybackSpeed,
                    focusNode: speedFocusNode,
                    showActiveBadge: playbackRate != 1.0,
                    onPressed: onToggleSpeedMenu,
                  ),
                  tool(
                    icon: Icons.audiotrack_rounded,
                    tooltip: l10n.playerAudioTracks,
                    focusNode: audioFocusNode,
                    onPressed: onToggleAudioMenu,
                  ),
                  tool(
                    icon: Icons.subtitles_rounded,
                    tooltip: l10n.playerSubtitles,
                    focusNode: subtitlesFocusNode,
                    showActiveBadge: isSubtitlesActive,
                    badgeColor: tokens.success,
                    onPressed: onToggleSubtitleMenu,
                  ),
                  tool(
                    icon: Icons.tune_rounded,
                    tooltip: l10n.playerSubtitleSync,
                    active: isSubSyncActive,
                    activeColor: PlayerTheme.accent,
                    onPressed: onToggleSubSync,
                  ),
                  // A television has no window manager, but the button is not
                  // window chrome here: it drives the immersive system UI mode,
                  // and without it a remote had no fullscreen control at all.
                  if (isDesktop || isTelevision)
                    tool(
                      icon: isFullscreen
                          ? Icons.fullscreen_exit_rounded
                          : Icons.fullscreen_rounded,
                      tooltip: isFullscreen
                          ? l10n.playerExitFullscreen
                          : l10n.playerFullscreen,
                      onPressed: onToggleFullscreen,
                    ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Play / pause: a solid, soft-cornered key (VyseTV `PlayKey`). It is the
/// HUD's entry control, and draws no glass lens whatever the Glass setting.
class _PlayKey extends StatelessWidget {
  final bool isPlaying;
  final double size;
  final double iconSize;
  final VoidCallback onTap;

  /// Supplied when the player owns where the HUD opens its focus.
  final FocusNode? focusNode;

  const _PlayKey({
    required this.isPlaying,
    required this.size,
    required this.iconSize,
    required this.onTap,
    this.focusNode,
  });

  static const double _radius = 17;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return FocusableCard(
      onTap: onTap,
      focusNode: focusNode,
      // The HUD opens on this control when a remote is driving: the transport takes the entry
      // itself, so it does not depend on a request made before the transport was built.
      autofocus: focusNode != null && FormFactorService.hasRemoteInput,
      focusRadius: _radius,
      builder: (context, state) {
        // Focus is highlighted like hover: a remote has no pointer, so the
        // scale and the app's ring are what say this control is live.
        return AnimatedScale(
          scale: state.highlighted ? 1.05 : 1.0,
          duration: ZplayMotion.of(context, ZplayMotion.fast),
          curve: ZplayMotion.standard,
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              color: tokens.textPrimary,
              borderRadius: BorderRadius.circular(_radius),
              boxShadow: [
                BoxShadow(
                  color: tokens.bg.withValues(alpha: 0.40),
                  offset: const Offset(0, 6),
                  blurRadius: 18,
                ),
              ],
            ),
            alignment: Alignment.center,
            child: AnimatedSwitcher(
              duration: ZplayMotion.of(
                context,
                const Duration(milliseconds: 130),
              ),
              child: Icon(
                isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                key: ValueKey<bool>(isPlaying),
                color: tokens.bg,
                size: iconSize,
              ),
            ),
          ),
        );
      },
    );
  }
}

/// The tools, grouped in one translucent capsule (VyseTV `_Capsule`).
class _ToolCapsule extends StatelessWidget {
  final List<Widget> children;

  const _ToolCapsule({required this.children});

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: tokens.textPrimary.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: tokens.textPrimary.withValues(alpha: 0.08)),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: children),
    );
  }
}

