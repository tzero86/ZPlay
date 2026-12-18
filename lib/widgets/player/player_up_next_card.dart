// Adapted from VyseTV (GPL-3.0, Ayman): lib/screens/player/player_episodes.dart (UpNextCard, _EdgeTrace)
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../models/movie/video.dart';
import '../../services/theme/design_tokens.dart';
import 'player_glass.dart';

/// "Up next" card with an edge-trace countdown. With [auto] the trace runs
/// round the card's edge and [onPlay] fires when it completes; without it the
/// card waits for a button. [onPlay] fires at most once per card instance.
class UpNextCard extends StatefulWidget {
  const UpNextCard({
    super.key,
    required this.episode,
    required this.auto,
    required this.paused,
    required this.onPlay,
    required this.onCancel,
    this.countdown = const Duration(seconds: 3),
    this.autofocusPlay = false,
    this.playFocusNode,
  });

  final Video episode;
  final bool auto;

  /// Freezes the countdown (a panel or modal is open); false resumes it.
  final bool paused;
  final VoidCallback onPlay;
  final VoidCallback onCancel;
  final Duration countdown;

  /// True on a remote, so Play now holds focus when the card appears.
  final bool autofocusPlay;

  /// Lets the screen move focus to Play now when the card appears.
  final FocusNode? playFocusNode;

  @override
  State<UpNextCard> createState() => _UpNextCardState();
}

class _UpNextCardState extends State<UpNextCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c;
  bool _done = false;
  final _geometry = _TraceGeometry();

  @override
  void initState() {
    super.initState();
    _c = AnimationController(
      vsync: this,
      duration: widget.countdown,
      // The countdown is a deadline the viewer must be able to beat, not
      // decoration: the OS remove-animations flag must not shrink it.
      animationBehavior: AnimationBehavior.preserve,
    )
      ..addStatusListener((s) {
        if (s == AnimationStatus.completed) _play();
      });
    _sync();
  }

  @override
  void didUpdateWidget(UpNextCard old) {
    super.didUpdateWidget(old);
    _sync();
  }

  void _sync() {
    if (_done) return;
    if (widget.auto && !widget.paused) {
      if (!_c.isAnimating) _c.forward();
    } else {
      _c.stop();
    }
  }

  void _play() {
    if (_done) return;
    _done = true;
    _c.stop();
    widget.onPlay();
  }

  void _cancel() {
    if (_done) return;
    _done = true;
    _c.stop();
    widget.onCancel();
  }

  @override
  void dispose() {
    _done = true;
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = l10nOf(context);
    final tokens = context.tokens;
    final dir = Directionality.of(context);
    final reduce = MediaQuery.disableAnimationsOf(context);
    final ep = widget.episode;
    final label = (ep.season != null && ep.episode != null)
        ? '${l.playerUpNextEpisode(ep.season!, ep.episode!)}  ${ep.title}'
        : ep.title;
    const radius = ZplayLookRadius.card;

    final body = Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(ZplayLookRadius.tag),
                child: SizedBox(
                  width: 96,
                  height: 54,
                  child: ep.thumbnail != null && ep.thumbnail!.isNotEmpty
                      ? CachedNetworkImage(
                          imageUrl: ep.thumbnail!,
                          fit: BoxFit.cover,
                          errorWidget: (_, _, _) => _still(tokens),
                        )
                      : _still(tokens),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l.playerUpNextTitle,
                      style: ZplayType.label.toStyle(color: PlayerTheme.accent),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      label,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: ZplayType.body.toStyle(color: tokens.textPrimary),
                    ),
                    if (widget.auto)
                      AnimatedBuilder(
                        animation: _c,
                        builder: (_, _) {
                          final left =
                              (widget.countdown.inMilliseconds *
                                      (1 - _c.value) /
                                      1000)
                                  .ceil()
                                  .clamp(0, 9999);
                          return Text(
                            l.playerUpNextStartingIn(left),
                            style: ZplayType.label.toStyle(
                              color: tokens.textSecondary,
                            ),
                          );
                        },
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _button(
                l.playerUpNextPlayNow,
                _play,
                tokens,
                filled: true,
                autofocus: widget.autofocusPlay,
                focusNode: widget.playFocusNode,
              ),
              _button(l.playerUpNextCancel, _cancel, tokens),
            ],
          ),
        ],
      ),
    );

    final card = ConstrainedBox(
      key: const ValueKey('up-next-card'),
      constraints: const BoxConstraints(maxWidth: 380),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 20, sigmaY: 20),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: PlayerTheme.elevated,
              borderRadius: BorderRadius.circular(radius),
            ),
            child: Stack(
              children: [
                body,
                if (widget.auto)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: RepaintBoundary(
                        child: AnimatedBuilder(
                        animation: _c,
                        builder: (_, _) => CustomPaint(
                          key: const ValueKey('up-next-trace'),
                          painter: _EdgeTrace(
                            progress: _c.value,
                            color: PlayerTheme.accent,
                            radius: radius,
                            glow: !reduce,
                            textDirection: dir,
                            geometry: _geometry,
                          ),
                        ),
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

    return Padding(
      padding: const EdgeInsets.all(16),
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: ZplayMotion.of(context, const Duration(milliseconds: 240)),
        curve: Curves.easeOutCubic,
        builder: (_, v, child) => Opacity(
          key: const ValueKey('up-next-entry'),
          opacity: v,
          child: child,
        ),
        child: card,
      ),
    );
  }

  Widget _still(ZplayTokens tokens) => ColoredBox(
    color: tokens.surfaceOverlay,
    child: Icon(Icons.play_arrow_rounded, color: tokens.textSecondary),
  );

  Widget _button(
    String text,
    VoidCallback onTap,
    ZplayTokens tokens, {
    bool filled = false,
    bool autofocus = false,
    FocusNode? focusNode,
  }) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 44),
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: filled ? PlayerTheme.accent : tokens.fillStrong,
        borderRadius: BorderRadius.circular(ZplayLookRadius.control),
      ),
      child: FocusableInkWell(
        borderRadius: BorderRadius.circular(ZplayLookRadius.control),
        onTap: onTap,
        autofocus: autofocus,
        focusNode: focusNode,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          child: Text(
            text,
            style: ZplayType.label.toStyle(
              color: filled ? tokens.bg : tokens.textPrimary,
            ),
          ),
        ),
      ),
    ),
  );
}

/// The countdown: a stroke that grows clockwise round the rounded edge from
/// the top centre (mirrored in RTL).
class _EdgeTrace extends CustomPainter {
  _EdgeTrace({
    required this.progress,
    required this.color,
    required this.radius,
    required this.glow,
    required this.textDirection,
    required this.geometry,
  });

  final _TraceGeometry geometry;
  final double progress;
  final Color color;
  final double radius;
  final bool glow;
  final TextDirection textDirection;

  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0) return;
    if (textDirection == TextDirection.rtl) {
      canvas.translate(size.width, 0);
      canvas.scale(-1, 1);
    }
    final metric = geometry.metricFor(size, radius);
    final part = metric.extractPath(0, metric.length * progress.clamp(0.0, 1.0));
    if (glow) {
      canvas.drawPath(
        part,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 6
          ..color = color.withValues(alpha: 0.45)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
      );
    }
    canvas.drawPath(
      part,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(_EdgeTrace o) =>
      o.progress != progress ||
      o.color != color ||
      o.glow != glow ||
      o.textDirection != textDirection;
}

/// The rounded-rect path metric, rebuilt only when the card's size changes.
class _TraceGeometry {
  Size? _size;
  ui.PathMetric? _metric;

  ui.PathMetric metricFor(Size size, double radius) {
    if (_metric != null && _size == size) return _metric!;
    final r = (Offset.zero & size).deflate(1.5);
    final arc = Radius.circular(radius);
    final path = Path()
      ..moveTo(r.left + r.width / 2, r.top)
      ..lineTo(r.right - radius, r.top)
      ..arcToPoint(Offset(r.right, r.top + radius), radius: arc)
      ..lineTo(r.right, r.bottom - radius)
      ..arcToPoint(Offset(r.right - radius, r.bottom), radius: arc)
      ..lineTo(r.left + radius, r.bottom)
      ..arcToPoint(Offset(r.left, r.bottom - radius), radius: arc)
      ..lineTo(r.left, r.top + radius)
      ..arcToPoint(Offset(r.left + radius, r.top), radius: arc)
      ..close();
    _size = size;
    return _metric = path.computeMetrics().first;
  }
}
