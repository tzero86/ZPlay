// Adapted from VyseTV (GPL-3.0, Ayman): lib/screens/player/player_chrome.dart
// (RailCaption, PlayerRail, _RailBubble, _RailPainter). ZPlay keeps its own
// focus node, semantics, step and clamp; the look and the bar-cutting are
// VyseTV's.
import 'dart:async';
import 'dart:math' as math;

import 'package:clock/clock.dart';

import '../../dpad/focusable_wrapper.dart';
import '../../dpad/input_mode_tracker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../models/player/player_chapter.dart';
import '../../models/player/skip_segment_model.dart';
import '../../l10n/l10n.dart';
import '../../services/theme/design_tokens.dart';
import 'player_glass.dart';

/// The skip segments as spans the rail can paint: clamped to the media, and
/// dropped when empty or inverted (an end before its start).
@visibleForTesting
List<({int start, int end, bool credits})> railSpans(
  List<MediaSkipSegment> segments,
  int totalMs,
) {
  if (totalMs <= 0) return const [];
  return [
    for (final s in segments)
      if ((s.endMs ?? totalMs).clamp(0, totalMs) >
          (s.startMs ?? 0).clamp(0, totalMs))
        (
          start: (s.startMs ?? 0).clamp(0, totalMs),
          end: (s.endMs ?? totalMs).clamp(0, totalMs),
          credits: s.type == 'credits',
        ),
  ];
}

/// [chapters] in start order: the list itself when it already is, else a
/// sorted copy.
List<PlayerChapter> _sortedByStart(List<PlayerChapter> chapters) {
  for (var i = 1; i < chapters.length; i++) {
    if (chapters[i].start < chapters[i - 1].start) {
      return [...chapters]..sort((a, b) => a.start.compareTo(b.start));
    }
  }
  return chapters;
}

/// Timeline scrubber: a caption line (chapter, time, when it ends) over a
/// custom-painted rail with buffered progress, skip segments, chapter cuts and
/// a hover / drag bubble.
class PlayerSeekBar extends StatefulWidget {
  /// The playhead. The bar listens to it rather than receiving a copied value,
  /// so a position tick repaints the timeline alone instead of the whole
  /// player.
  final ValueListenable<Duration> positionListenable;
  final Duration duration;
  final ValueListenable<Duration?> bufferedListenable;
  final List<MediaSkipSegment> skipSegments;
  final ValueChanged<Duration> onSeek;
  final ValueChanged<bool>? onScrubbingChanged;

  /// The video's own chapters. They cut the rail and name the caption and the
  /// bubble; the rail looks and behaves the same with none. An unsorted list
  /// is sorted once, when it changes.
  final List<PlayerChapter> chapters;

  /// Whether the bar follows the playhead. While false (the chrome is hidden)
  /// the caption and rail hold the values from when ticking stopped and do not
  /// listen, so a position tick schedules no frame for them.
  final bool ticking;

  /// The playback speed, so "ends" is the wall-clock time playback finishes.
  final double playbackRate;

  const PlayerSeekBar({
    super.key,
    required this.positionListenable,
    required this.duration,
    required this.bufferedListenable,
    this.skipSegments = const [],
    required this.onSeek,
    this.onScrubbingChanged,
    this.chapters = const <PlayerChapter>[],
    this.ticking = true,
    this.playbackRate = 1.0,
  });

  /// The rail's 36 dp hit box.
  @visibleForTesting
  static const Key railKey = ValueKey<String>('PlayerSeekBar.rail');

  @override
  State<PlayerSeekBar> createState() => _PlayerSeekBarState();
}

class _PlayerSeekBarState extends State<PlayerSeekBar>
    with SingleTickerProviderStateMixin {
  bool _isScrubbing = false;
  double? _scrubFraction;
  double? _hoverFraction;
  bool _showRemainingTime = true;
  bool _focused = false;
  bool? _keyboardMode;

  /// Where the last commit or arrow step sent playback, held until the engine
  /// reports a position near it, so the thumb does not snap back while a
  /// stream buffers and repeated arrows add up instead of restarting from a
  /// position that has not moved yet.
  Duration? _pendingTarget;
  Timer? _pendingTimer;

  /// Close enough to the target that the engine has arrived.
  static const Duration _arrival = Duration(milliseconds: 1500);

  /// How long a target is held when the engine never reaches it.
  static const Duration _pendingHold = Duration(seconds: 3);

  /// The rail's thickening under hover, drag or D-pad focus.
  late final AnimationController _grow = AnimationController(
    vsync: this,
    duration: _growDuration,
  );
  static const Duration _growDuration = Duration(milliseconds: 140);

  /// What the bar shows while [PlayerSeekBar.ticking] is false.
  late final ValueNotifier<Duration> _frozenPosition = ValueNotifier(
    widget.positionListenable.value,
  );
  late final ValueNotifier<Duration?> _frozenBuffered = ValueNotifier(
    widget.bufferedListenable.value,
  );

  /// The track's own focus, so a remote can scrub it.
  ///
  /// `GestureDetector` is pointer-only: it is not a `Focus` widget, so no key,
  /// remote or D-pad event can reach it, and the timeline is the control a
  /// viewer reaches for most. Arrows step it and commit, which is the ten-foot
  /// equivalent of a drag and means no separate seek buttons are needed.
  final FocusNode _focusNode = FocusNode(debugLabel: 'PlayerSeekBar');

  /// How far one arrow press moves. Ten seconds matches the skip buttons
  /// elsewhere in the transport, so the D-pad and the on-screen controls agree.
  static const Duration _arrowStep = Duration(seconds: 10);

  /// [PlayerSeekBar.chapters] in start order, sorted when the list changes.
  late List<PlayerChapter> _chapters = _sortedByStart(widget.chapters);

  /// Bumped on a slow timer while the bar is shown, so the caption's "ends"
  /// time keeps up with the wall clock while playback is paused.
  final ValueNotifier<int> _clockTick = ValueNotifier(0);
  Timer? _clockTimer;
  static const Duration _clockEvery = Duration(seconds: 15);

  /// The screen is wide enough for the caption to say when it ends.
  static const double _endsMinScreenWidth = 680;

  @visibleForTesting
  double get debugGrow => _grow.value;

  ValueListenable<Duration> get _position =>
      widget.ticking ? widget.positionListenable : _frozenPosition;

  ValueListenable<Duration?> get _buffered =>
      widget.ticking ? widget.bufferedListenable : _frozenBuffered;

  bool get _hasDuration => widget.duration.inMilliseconds > 0;

  @override
  void initState() {
    super.initState();
    widget.positionListenable.addListener(_onPosition);
    _syncClock();
  }

  /// Runs the "ends" clock only while the bar is shown and has a duration.
  void _syncClock() {
    final run = widget.ticking && _hasDuration;
    if (run && _clockTimer == null) {
      _clockTimer = Timer.periodic(_clockEvery, (_) => _clockTick.value++);
    } else if (!run) {
      _clockTimer?.cancel();
      _clockTimer = null;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _grow.duration = ZplayMotion.of(context, _growDuration);
  }

  @override
  void didUpdateWidget(PlayerSeekBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.chapters, widget.chapters)) {
      _chapters = _sortedByStart(widget.chapters);
    }
    _syncClock();
    if (oldWidget.positionListenable != widget.positionListenable) {
      oldWidget.positionListenable.removeListener(_onPosition);
      widget.positionListenable.addListener(_onPosition);
    }
    if (!widget.ticking &&
        (oldWidget.ticking ||
            oldWidget.positionListenable != widget.positionListenable ||
            oldWidget.bufferedListenable != widget.bufferedListenable)) {
      _frozenPosition.value = widget.positionListenable.value;
      _frozenBuffered.value = widget.bufferedListenable.value;
    }
  }

  @override
  void dispose() {
    // Torn down mid-drag (a load replaced the dock): the end of the scrub can
    // no longer arrive, so report it now or the owner keeps the chrome up.
    if (_isScrubbing) widget.onScrubbingChanged?.call(false);
    _clockTimer?.cancel();
    _clockTick.dispose();
    widget.positionListenable.removeListener(_onPosition);
    _pendingTimer?.cancel();
    _grow.dispose();
    _frozenPosition.dispose();
    _frozenBuffered.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  /// Lets go of the held target once the engine reports a position near it.
  void _onPosition() {
    final target = _pendingTarget;
    if (target == null) return;
    if ((widget.positionListenable.value - target).abs() <= _arrival) {
      _clearPending();
    }
  }

  void _setPending(Duration target) {
    _pendingTimer?.cancel();
    _pendingTimer = Timer(_pendingHold, _clearPending);
    setState(() => _pendingTarget = target);
  }

  void _clearPending() {
    _pendingTimer?.cancel();
    _pendingTimer = null;
    if (!mounted || _pendingTarget == null) return;
    setState(() => _pendingTarget = null);
  }

  /// An arrow press or a screen reader's increase / decrease: steps from where the last step went if the engine has
  /// not got there yet, so presses accumulate on a buffering stream.
  void _stepFromTarget(Duration delta) {
    if (!_hasDuration) return;
    final target = _clamp(
      (_pendingTarget ?? widget.positionListenable.value) + delta,
    );
    // Held before the seek: an engine that moves at once clears it again
    // from the position listener.
    _setPending(target);
    widget.onSeek(target);
    // A step is a scrub that begins and commits at once, as a tap is. The rail
    // answers its own arrows, so the owner's key handler never sees them; the
    // finished scrub is what restarts its hide countdown mid-seek.
    widget.onScrubbingChanged?.call(true);
    widget.onScrubbingChanged?.call(false);
  }

  /// [value] held inside the media's bounds.
  ///
  /// Shared by the arrow keys and the accessibility actions so both clamp
  /// identically.
  Duration _clamp(Duration value) {
    if (value < Duration.zero) return Duration.zero;
    if (value > widget.duration) return widget.duration;
    return value;
  }

  String _formatDuration(Duration d) {
    if (d.isNegative) {
      return '-${_formatDuration(-d)}';
    }
    final hours = d.inHours;
    final minutes = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    if (hours > 0) {
      return '$hours:$minutes:$seconds';
    }
    return '${d.inMinutes}:$seconds';
  }

  Duration _atFraction(double f) =>
      Duration(milliseconds: (f * widget.duration.inMilliseconds).round());

  /// What the timeline reads: the drag preview, then a held target, then the
  /// playhead. The caption time, the thumb and the announced slider value all
  /// read this, so they cannot disagree.
  Duration _displayPosition(Duration position) {
    if (_scrubFraction != null) return _atFraction(_scrubFraction!);
    return _pendingTarget ?? position;
  }

  bool get _focusShown =>
      _focused && InputModeTracker.currentMode == InputMode.keyboard;

  void _syncGrow() {
    if (_hoverFraction != null || _scrubFraction != null || _focusShown) {
      _grow.forward();
    } else {
      _grow.reverse();
    }
  }

  void _onFocusChange(bool focused) {
    _focused = focused;
    _syncGrow();
  }

  void _beginScrub(double fraction) {
    setState(() {
      _isScrubbing = true;
      _scrubFraction = fraction;
    });
    widget.onScrubbingChanged?.call(true);
    _syncGrow();
  }

  void _endScrub({required bool commit}) {
    final fraction = _scrubFraction;
    setState(() {
      _isScrubbing = false;
      _scrubFraction = null;
    });
    if (commit && fraction != null && _hasDuration) {
      final target = _atFraction(fraction);
      _setPending(target);
      widget.onSeek(target);
    }
    widget.onScrubbingChanged?.call(false);
    _syncGrow();
  }

  void _setHover(double? fraction) {
    setState(() => _hoverFraction = fraction);
    _syncGrow();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
      _stepFromTarget(-_arrowStep);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
      _stepFromTarget(_arrowStep);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    // A switch between remote and pointer shows or hides the focus growth.
    final keyboard = InputModeTracker.isKeyboardMode(context);
    if (_keyboardMode != null && _keyboardMode != keyboard) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _syncGrow();
      });
    }
    _keyboardMode = keyboard;

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Its own layer: a position tick repaints the caption's text, not
            // the dock around it.
            RepaintBoundary(
              child: AnimatedBuilder(
                animation: Listenable.merge([_position, _clockTick]),
                builder: (context, _) => _buildCaption(
                  context,
                  _displayPosition(_position.value),
                ),
              ),
            ),
            const SizedBox(height: ZplaySpacing.s4),
            ValueListenableBuilder<Duration>(
              valueListenable: _position,
              child: _buildRail(context, width),
              builder: (context, position, rail) =>
                  _semantics(context, _displayPosition(position), rail!),
            ),
          ],
        );
      },
    );
  }

  /// The track is a slider to a screen reader: its value is the position
  /// readout, and the actions are the same ten-second step the left and right
  /// arrows take. The subtree is excluded because its own gesture handler would
  /// otherwise contribute a second, position-less tap action.
  Widget _semantics(BuildContext context, Duration shown, Widget rail) {
    final l10n = l10nOf(context);
    return Semantics(
      container: true,
      slider: true,
      label: l10n.playerPlaybackPosition,
      value: l10n.playerSeekPosition(
        _formatDuration(shown),
        _formatDuration(widget.duration),
      ),
      increasedValue: l10n.playerSeekPosition(
        _formatDuration(_clamp(shown + _arrowStep)),
        _formatDuration(widget.duration),
      ),
      decreasedValue: l10n.playerSeekPosition(
        _formatDuration(_clamp(shown - _arrowStep)),
        _formatDuration(widget.duration),
      ),
      // The same step the arrows take, from the same held target, so the
      // announced next value is the one the action seeks to.
      onIncrease: () => _stepFromTarget(_arrowStep),
      onDecrease: () => _stepFromTarget(-_arrowStep),
      excludeSemantics: true,
      child: rail,
    );
  }

  /// The line over the rail: the chapter on the start side; the time, the
  /// total / remaining toggle and when it will end on the other.
  Widget _buildCaption(BuildContext context, Duration shown) {
    final tokens = context.tokens;
    final l10n = l10nOf(context);
    final timeStyle = ZplayType.labelNumeric.toStyle(color: tokens.textPrimary);
    final dimStyle = ZplayType.labelNumeric.toStyle(
      color: PlayerTheme.inkMuted,
    );
    final chapter = chapterAt(_chapters, shown);
    var remaining = widget.duration - shown;
    if (remaining.isNegative) remaining = Duration.zero;

    String? ends;
    if (_hasDuration &&
        MediaQuery.sizeOf(context).width >= _endsMinScreenWidth) {
      final rate = widget.playbackRate <= 0 ? 1.0 : widget.playbackRate;
      final at = clock.now().add(remaining * (1 / rate));
      ends = l10n.playerEndsAt(TimeOfDay.fromDateTime(at).format(context));
    }

    return Row(
      children: [
        Expanded(
          child: Text(
            chapter?.title ?? '',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: ZplayType.labelNumeric.toStyle(color: PlayerTheme.inkMuted),
          ),
        ),
        const SizedBox(width: ZplaySpacing.s12),
        Text(_formatDuration(shown), style: timeStyle),
        if (_hasDuration) ...[
          const SizedBox(width: ZplaySpacing.s8),
          // Pointer-only: a focus stop here would sit above the rail and take
          // the Up step meant for the top strip.
          MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () =>
                  setState(() => _showRemainingTime = !_showRemainingTime),
              child: Text(
                _showRemainingTime
                    ? _formatDuration(-remaining)
                    : _formatDuration(widget.duration),
                style: dimStyle,
              ),
            ),
          ),
        ],
        if (ends != null) Text('  ·  $ends', style: dimStyle),
      ],
    );
  }

  /// The 36 dp hit box: focus, pointer input, the painted rail and the bubble.
  /// The media timeline runs left to right in every language.
  Widget _buildRail(BuildContext context, double width) {
    final tokens = context.tokens;
    final totalMs = widget.duration.inMilliseconds;
    double at(double dx) => width <= 0 ? 0 : (dx / width).clamp(0.0, 1.0);

    final pending = _pendingTarget;
    final held =
        _scrubFraction ??
        (pending != null && totalMs > 0
            ? (pending.inMilliseconds / totalMs).clamp(0.0, 1.0)
            : null);

    // The bubble follows the pointer only. On a remote the caption already
    // shows the time.
    final bubbleFraction = totalMs > 0
        ? (_scrubFraction ?? _hoverFraction)
        : null;
    final bubbleTime = bubbleFraction == null
        ? null
        : _atFraction(bubbleFraction);

    return Directionality(
      textDirection: TextDirection.ltr,
      child: FocusableWrapper(
        focusNode: _focusNode,
        // the timeline is a control of the root D-pad layer: it wears the ring, and
        // Left/Right seek instead of moving focus
        disableScale: true,
        useFocusGlow: false,
        borderRadius: 6,
        onFocusChange: _onFocusChange,
        onKeyEvent: _onKey,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (e) => _setHover(at(e.localPosition.dx)),
          onHover: (e) => _setHover(at(e.localPosition.dx)),
          onExit: (_) => _setHover(null),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (e) {
              if (!_hasDuration) return;
              _beginScrub(at(e.localPosition.dx));
              _endScrub(commit: true);
            },
            onHorizontalDragStart: (e) {
              if (!_hasDuration) return;
              _beginScrub(at(e.localPosition.dx));
            },
            onHorizontalDragUpdate: (e) {
              if (!_isScrubbing) return;
              setState(() => _scrubFraction = at(e.localPosition.dx));
            },
            onHorizontalDragEnd: (_) {
              if (_isScrubbing) _endScrub(commit: true);
            },
            onHorizontalDragCancel: () {
              if (_isScrubbing) _endScrub(commit: false);
            },
            child: SizedBox(
              key: PlayerSeekBar.railKey,
              height: 36,
              width: width,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned.fill(
                    child: RepaintBoundary(
                      child: CustomPaint(
                        painter: _RailPainter(
                          position: _position,
                          buffered: _buffered,
                          ticking: widget.ticking,
                          totalMs: totalMs,
                          grow: _grow,
                          chapters: _chapters,
                          spans: railSpans(widget.skipSegments, totalMs),
                          heldFraction: held,
                          base: tokens.textPrimary.withValues(alpha: 0.22),
                          bufferedColor: tokens.textPrimary.withValues(
                            alpha: 0.35,
                          ),
                          playedFrom: PlayerTheme.accent,
                          playedTo: tokens.accentHover,
                          credits: tokens.success.withValues(alpha: 0.60),
                          otherSegment: tokens.warning.withValues(alpha: 0.60),
                          thumb: Colors.white,
                          halo: PlayerTheme.accent.withValues(alpha: 0.28),
                        ),
                      ),
                    ),
                  ),
                  if (bubbleFraction != null && bubbleTime != null)
                    Positioned(
                      bottom: 30,
                      left: (bubbleFraction * width - 80).clamp(
                        0.0,
                        math.max(0.0, width - 160),
                      ),
                      width: 160,
                      child: IgnorePointer(
                        child: Center(
                          child: _RailBubble(
                            time: _formatDuration(bubbleTime),
                            chapter: chapterAt(
                              _chapters,
                              bubbleTime,
                            )?.title,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The time (and chapter) under the pointer, over the rail.
class _RailBubble extends StatelessWidget {
  const _RailBubble({required this.time, this.chapter});
  final String time;
  final String? chapter;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: ZplaySpacing.s8,
        vertical: ZplaySpacing.s4,
      ),
      decoration: BoxDecoration(
        color: tokens.surfaceOverlay.withValues(alpha: 0.94),
        borderRadius: ZplayRadius.xsAll,
        border: Border.all(color: PlayerTheme.edge),
        boxShadow: [
          BoxShadow(
            color: tokens.bg.withValues(alpha: 0.54),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            time,
            style: ZplayType.caption
                .toStyle(color: tokens.textPrimary, tabular: true)
                .copyWith(fontWeight: FontWeight.w700),
          ),
          if (chapter != null && chapter!.isNotEmpty)
            Text(
              chapter!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: ZplayType.caption.toStyle(color: PlayerTheme.inkMuted),
            ),
        ],
      ),
    );
  }
}

/// One bar, cut only at the video's own chapters and skippable parts, with
/// what is buffered shaded in. It thickens with [grow] and only then shows the
/// thumb.
class _RailPainter extends CustomPainter {
  _RailPainter({
    required this.position,
    required this.buffered,
    required this.ticking,
    required this.totalMs,
    required this.grow,
    required this.chapters,
    required this.spans,
    required this.heldFraction,
    required this.base,
    required this.bufferedColor,
    required this.playedFrom,
    required this.playedTo,
    required this.credits,
    required this.otherSegment,
    required this.thumb,
    required this.halo,
  }) : super(
         repaint: Listenable.merge([
           grow,
           if (ticking) position,
           if (ticking) buffered,
         ]),
       );

  final ValueListenable<Duration> position;
  final ValueListenable<Duration?> buffered;
  final bool ticking;
  final int totalMs;
  final Animation<double> grow;
  final List<PlayerChapter> chapters;

  /// The skip segments, clamped and with empty or inverted ones dropped
  /// ([railSpans]).
  final List<({int start, int end, bool credits})> spans;

  /// The drag preview or a held target, drawn instead of the playhead.
  final double? heldFraction;

  final Color base;
  final Color bufferedColor;
  final Color playedFrom;
  final Color playedTo;
  final Color credits;
  final Color otherSegment;
  final Color thumb;
  final Color halo;

  static const double _gap = 3.0;

  /// Two cuts closer than this make one.
  static const double _minCut = 4.0;

  /// More chapters than this are noise on the bar, not cuts.
  static const int _maxChapterCuts = 60;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    if (w <= 0) return;
    final y = size.height / 2;

    if (totalMs <= 0) {
      const h = 4.0;
      canvas.drawRRect(
        RRect.fromLTRBR(0, y - h / 2, w, y + h / 2, const Radius.circular(h / 2)),
        Paint()..color = base,
      );
      return;
    }

    final t = grow.value;
    final h = 4 + 3 * t;
    double x(int ms) => (ms / totalMs).clamp(0.0, 1.0) * w;

    final points = <double>{
      if (chapters.length <= _maxChapterCuts)
        for (final c in chapters) x(c.start.inMilliseconds),
      for (final s in spans) ...[x(s.start), x(s.end)],
    }.where((v) => v > 0 && v < w).toList()..sort();
    final cuts = <double>[];
    for (final v in points) {
      if (cuts.isEmpty || v - cuts.last >= _minCut) cuts.add(v);
    }

    final top = y - h / 2, bottom = y + h / 2;
    final path = Path();
    var from = 0.0;
    for (final cut in [...cuts, w]) {
      final to = cut == w ? w : cut - _gap / 2;
      if (to > from) {
        path.addRRect(RRect.fromLTRBR(from, top, to, bottom, Radius.circular(h / 2)));
      }
      from = cut + _gap / 2;
    }

    final played = heldFraction != null
        ? heldFraction!.clamp(0.0, 1.0) * w
        : x(position.value.inMilliseconds);
    final bufferedX = x(buffered.value?.inMilliseconds ?? 0);

    canvas.save();
    canvas.clipPath(path);
    canvas.drawRect(Rect.fromLTRB(0, top, w, bottom), Paint()..color = base);
    if (bufferedX > 0) {
      canvas.drawRect(
        Rect.fromLTRB(0, top, bufferedX, bottom),
        Paint()..color = bufferedColor,
      );
    }
    for (final s in spans) {
      canvas.drawRect(
        Rect.fromLTRB(x(s.start), top, x(s.end), bottom),
        Paint()..color = s.credits ? credits : otherSegment,
      );
    }
    if (played > 0) {
      canvas.drawRect(
        Rect.fromLTRB(0, top, played, bottom),
        Paint()
          ..shader = LinearGradient(
            colors: [playedFrom, playedTo],
          ).createShader(Rect.fromLTRB(0, top, math.max(1, played), bottom)),
      );
    }
    canvas.restore();

    if (t > 0) {
      canvas.drawCircle(Offset(played, y), 8.5 * t, Paint()..color = halo);
      canvas.drawCircle(Offset(played, y), 5.5 * t, Paint()..color = thumb);
    }
  }

  @override
  bool shouldRepaint(_RailPainter old) =>
      old.position != position ||
      old.buffered != buffered ||
      old.ticking != ticking ||
      old.totalMs != totalMs ||
      old.grow != grow ||
      !listEquals(old.chapters, chapters) ||
      !listEquals(old.spans, spans) ||
      old.heldFraction != heldFraction ||
      old.base != base ||
      old.bufferedColor != bufferedColor ||
      old.playedFrom != playedFrom ||
      old.playedTo != playedTo ||
      old.credits != credits ||
      old.otherSegment != otherSegment ||
      old.thumb != thumb ||
      old.halo != halo;
}
