// Adapted from VyseTV (GPL-3.0, Ayman): lib/screens/player/subtitle_sync_panel.dart (active-cue binary search, sync-to-cue offset, row layout idea)
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../dpad/dpad_traversal.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../l10n/l10n.dart';
import '../../services/player/cue_sync.dart';
import '../../services/subtitles/subtitle_parser.dart';
import '../../services/theme/design_tokens.dart';
import 'follow_hold.dart';
import 'player_glass.dart';
import 'player_panel_kit.dart';

/// The cue-list sync tool: pick the line you are hearing right now and the
/// subtitle delay is set so that line lands on the current position.
class SubtitleCueSyncPanel extends StatefulWidget {
  const SubtitleCueSyncPanel({
    super.key,
    required this.cues,
    required this.position,
    required this.delay,
    required this.onDelayChanged,
    required this.onBack,
    this.backFocusNode,
  });

  final List<SubCue> cues;
  final ValueListenable<Duration> position;
  /// The live subtitle delay in seconds; every change reaches the panel.
  final ValueListenable<double> delay;
  final ValueChanged<double> onDelayChanged;
  final VoidCallback onBack;
  final FocusNode? backFocusNode;

  @override
  State<SubtitleCueSyncPanel> createState() => _SubtitleCueSyncPanelState();
}

class _SubtitleCueSyncPanelState extends State<SubtitleCueSyncPanel> {
  static const double _rowExtent = 52;
  static const double _maxDelay = 600;

  late List<SubCue> _sorted;
  late final ScrollController _scroll;
  final _search = TextEditingController();
  final _searchNode = FocusNode(debugLabel: 'cueSyncSearch');
  final _initialRowNode = FocusNode(debugLabel: 'cueSyncInitialRow');
  FocusNode? _ownBack;
  Timer? _debounce;

  int _active = -1;
  int _highlight = -1;
  int _initialIndex = -1;
  late final ValueNotifier<double> _chipPos;
  final _nudgeNode = FocusNode(debugLabel: 'cueSyncNudge');
  List<int>? _shown;
  bool _follow = true;

  /// Keys and scrolling in the list: the follow leaves it alone for a while.
  late final FollowHold _hold = FollowHold(onResume: _followScroll);

  /// The row that had focus the last time the list followed; focus on another row means the
  /// remote is browsing.
  int? _restRow;
  double? _undoDelay;
  bool _confirm = false;

  FocusNode get _backNode =>
      widget.backFocusNode ?? (_ownBack ??= FocusNode(debugLabel: 'cueSyncBack'));

  double get _delaySec => widget.delay.value;

  double get _posSec => widget.position.value.inMilliseconds / 1000.0;

  @override
  void initState() {
    super.initState();
    _sorted = sortedCues(widget.cues);
    _recompute();
    _initialIndex = _highlight;
    _restRow = _highlight < 0 ? null : _highlight;
    _chipPos = ValueNotifier(_posSec);
    _scroll = ScrollController(
      initialScrollOffset: _highlight < 0
          ? 0
          : math.max(0, (_highlight - 2) * _rowExtent),
    );
    widget.position.addListener(_onPosition);
    widget.delay.addListener(_onDelay);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      Dpad.giveFocus(_highlight >= 0 ? _initialRowNode : _backNode);
    });
  }

  @override
  void didUpdateWidget(SubtitleCueSyncPanel old) {
    super.didUpdateWidget(old);
    if (old.position != widget.position) {
      old.position.removeListener(_onPosition);
      widget.position.addListener(_onPosition);
    }
    if (old.delay != widget.delay) {
      old.delay.removeListener(_onDelay);
      widget.delay.addListener(_onDelay);
    }
    if (!identical(old.cues, widget.cues)) {
      _sorted = sortedCues(widget.cues);
      _shown = null;
      _search.clear();
      _confirm = false;
      _undoDelay = null;
      _follow = true;
      _recompute();
      _chipPos.value = _posSec;
      _followScroll();
    }
  }

  @override
  void dispose() {
    widget.position.removeListener(_onPosition);
    widget.delay.removeListener(_onDelay);
    _chipPos.dispose();
    _nudgeNode.dispose();
    _debounce?.cancel();
    _hold.dispose();
    _scroll.dispose();
    _search.dispose();
    _searchNode.dispose();
    _initialRowNode.dispose();
    _ownBack?.dispose();
    super.dispose();
  }

  void _recompute() {
    final t = _posSec - _delaySec;
    _active = cueIndexAt(_sorted, t);
    _highlight = _active >= 0 ? _active : nearestCueIndex(_sorted, t);
  }

  void _onPosition() {
    // Chips follow the position about once a second, without a list rebuild.
    if ((_posSec - _chipPos.value).abs() >= 1) _chipPos.value = _posSec;
    final before = _highlight;
    final beforeActive = _active;
    _recompute();
    if (before == _highlight && beforeActive == _active) return;
    setState(() {});
    _followScroll();
  }

  void _onDelay() {
    _chipPos.value = _posSec;
    _recompute();
    setState(() {});
    _followScroll();
  }

  /// The cue row that holds focus, if any.
  int? _focusedRow() {
    final ctx = FocusManager.instance.primaryFocus?.context;
    if (ctx == null) return null;
    int? row;
    ctx.visitAncestorElements((e) {
      final k = e.widget.key;
      if (k is ValueKey<String> && k.value.startsWith('cue-')) {
        row = int.tryParse(k.value.substring(4));
        return false;
      }
      return true;
    });
    return row;
  }

  /// The remote is on a row other than the one focus rested on, or a key or the wheel touched
  /// the list a moment ago: the spoken line is not chased.
  bool get _browsing {
    if (_hold.held) return true;
    final row = _focusedRow();
    return row != null && row != _restRow;
  }

  void _followScroll() {
    if (!mounted || !_follow || _shown != null || _highlight < 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients || _browsing) return;
      _restRow = _focusedRow();
      final p = _scroll.position;
      final target =
          (_highlight * _rowExtent - (p.viewportDimension - _rowExtent) / 2)
              .clamp(0.0, p.maxScrollExtent);
      final d = ZplayMotion.of(context, const Duration(milliseconds: 220));
      if (d == Duration.zero) {
        _scroll.jumpTo(target);
      } else {
        _scroll.animateTo(target, duration: d, curve: Curves.easeOut);
      }
    });
  }

  void _onQuery(String q) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 200), () {
      if (!mounted) return;
      setState(() {
        _follow = false;
        _shown = q.trim().isEmpty ? null : searchCues(_sorted, q);
      });
      if (_scroll.hasClients) _scroll.jumpTo(0);
    });
  }

  void _pick(SubCue cue) {
    _undoDelay = _delaySec;
    setState(() => _confirm = true);
    widget.onDelayChanged(delayToSyncCue(cue, _posSec, maxAbsSec: _maxDelay));
  }

  void _nudge(double by) {
    // A nudge supersedes the pick, so Undo would silently drop it.
    if (_confirm) setState(() => _confirm = false);
    _undoDelay = null;
    final v = ((_delaySec + by) * 10).round() / 10;
    widget.onDelayChanged(v.clamp(-_maxDelay, _maxDelay).toDouble());
  }

  void _undo() {
    final prev = _undoDelay;
    setState(() => _confirm = false);
    if (prev != null) widget.onDelayChanged(prev);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Dpad.giveFocus(_nudgeNode);
    });
  }

  static String _clock(double s) {
    final t = s.isFinite ? s.floor().abs() : 0;
    final h = t ~/ 3600, m = (t % 3600) ~/ 60, sec = t % 60;
    final mm = h > 0 ? m.toString().padLeft(2, '0') : '$m';
    final ss = sec.toString().padLeft(2, '0');
    return h > 0 ? '$h:$mm:$ss' : '$mm:$ss';
  }

  static String _signed(double v) {
    final r = (v * 10).round() / 10;
    return '${r > 0 ? '+' : ''}${r.toStringAsFixed(1)}';
  }

  @override
  Widget build(BuildContext context) {
    final l10n = l10nOf(context);
    final tokens = context.tokens;
    final shown = _shown;
    final count = shown?.length ?? _sorted.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PanelRow(
          icon: Icons.arrow_back_rounded,
          label: l10n.playerSyncToLine,
          focusNode: _backNode,
          onTap: widget.onBack,
        ),
        if (_sorted.isEmpty)
          Padding(
            padding: const EdgeInsets.all(ZplaySpacing.s16),
            child: Text(
              l10n.playerSyncToLineNoCues,
              style: ZplayType.bodySmall.toStyle(color: PlayerTheme.inkMuted),
            ),
          )
        else ...[
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(
              ZplaySpacing.s12,
              ZplaySpacing.s4,
              ZplaySpacing.s12,
              ZplaySpacing.s8,
            ),
            child: Text(
              l10n.playerSyncToLineHint,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: ZplayType.bodySmall.toStyle(color: PlayerTheme.inkMuted),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: ZplaySpacing.s12),
            child: TextField(
              controller: _search,
              focusNode: _searchNode,
              onChanged: _onQuery,
              textInputAction: TextInputAction.search,
              style: ZplayType.label.toStyle(color: PlayerTheme.ink),
              decoration: InputDecoration(
                isDense: true,
                filled: true,
                fillColor: tokens.fill,
                hintText: l10n.playerSyncToLineSearch,
                prefixIcon: const Icon(Icons.search_rounded, size: 18),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: ZplaySpacing.s12,
                  vertical: ZplaySpacing.s8,
                ),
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
                  borderSide: BorderSide(color: PlayerTheme.accent),
                ),
              ),
            ),
          ),
          const SizedBox(height: ZplaySpacing.s8),
          Expanded(
            child: count == 0
                ? Padding(
                    padding: const EdgeInsets.all(ZplaySpacing.s16),
                    child: Text(
                      l10n.playerSyncToLineNoMatch,
                      style: ZplayType.bodySmall
                          .toStyle(color: PlayerTheme.inkMuted),
                    ),
                  )
                : _hold.watch(
                    child: ListView.builder(
                      controller: _scroll,
                      itemExtent: _rowExtent,
                      itemCount: count,
                      itemBuilder: (context, i) =>
                          _row(context, shown?[i] ?? i, l10n),
                    ),
                  ),
          ),
          _confirmLine(context, l10n),
          _nudgeRow(context, l10n),
        ],
      ],
    );
  }

  Widget _row(BuildContext context, int index, AppLocalizations l10n) {
    final cue = _sorted[index];
    final isNow = index == _active;
    final isHi = index == _highlight;
    final text = cueDisplayText(cue);
    return FocusableInkWell(
      key: ValueKey('cue-$index'),
      focusNode: index == _initialIndex ? _initialRowNode : null,
      borderRadius: BorderRadius.circular(ZplayLookRadius.control),
      onTap: () => _pick(cue),
      child: Container(
        decoration: BoxDecoration(
          color: isHi ? context.tokens.fillStrong : Colors.transparent,
          borderRadius: BorderRadius.circular(ZplayLookRadius.control),
        ),
        padding: const EdgeInsetsDirectional.symmetric(
          horizontal: ZplaySpacing.s12,
        ),
        child: Row(
          children: [
            SizedBox(
              width: 56,
              child: Text(
                _clock(cue.start),
                maxLines: 1,
                style: ZplayType.caption.toStyle(
                  color: PlayerTheme.inkSubtle,
                  tabular: true,
                ),
              ),
            ),
            Expanded(
              child: Text(
                text.isEmpty ? l10n.playerSyncEmptyLine : text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: ZplayType.label.toStyle(
                  color: isHi ? PlayerTheme.ink : PlayerTheme.inkMuted,
                ),
              ),
            ),
            const SizedBox(width: ZplaySpacing.s8),
            ListenableBuilder(
              listenable: _chipPos,
              builder: (context, _) => Text(
                isNow
                    ? l10n.playerSyncToLineNow
                    : _signed(
                        delayToSyncCue(cue, _chipPos.value,
                                maxAbsSec: _maxDelay) -
                            _delaySec,
                      ),
                maxLines: 1,
                style: ZplayType.caption.toStyle(
                  color: isNow ? PlayerTheme.accent : PlayerTheme.inkSubtle,
                  tabular: true,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _confirmLine(BuildContext context, AppLocalizations l10n) {
    return AnimatedSwitcher(
      duration: ZplayMotion.of(context, const Duration(milliseconds: 160)),
      child: !_confirm
          ? const SizedBox.shrink(key: ValueKey('no-confirm'))
          : Padding(
              key: const ValueKey('confirm'),
              padding: const EdgeInsetsDirectional.only(
                start: ZplaySpacing.s12,
                end: ZplaySpacing.s4,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      l10n.playerSyncToLineDone,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: ZplayType.caption
                          .toStyle(color: PlayerTheme.inkMuted),
                    ),
                  ),
                  FocusableInkWell(
                    borderRadius: BorderRadius.circular(
                      ZplayLookRadius.control,
                    ),
                    onTap: _undo,
                    child: Container(
                      constraints: const BoxConstraints(
                        minHeight: kPanelTarget,
                        minWidth: kPanelTarget,
                      ),
                      alignment: Alignment.center,
                      padding: const EdgeInsets.symmetric(
                        horizontal: ZplaySpacing.s12,
                      ),
                      child: Text(
                        l10n.playerSyncToLineUndo,
                        style: ZplayType.label
                            .toStyle(color: PlayerTheme.accent),
                      ),
                    ),
                  ),
                ],
              ),
            ),
    );
  }

  Widget _nudgeRow(BuildContext context, AppLocalizations l10n) {
    Widget btn(IconData icon, String label, double by, [FocusNode? node]) =>
        Expanded(
      child: Semantics(
        label: label,
        button: true,
        excludeSemantics: true,
        child: FocusableInkWell(
          focusNode: node,
          borderRadius: BorderRadius.circular(ZplayLookRadius.control),
          onTap: () => _nudge(by),
          child: Container(
            constraints: const BoxConstraints(minHeight: kPanelTarget),
            alignment: Alignment.center,
            child: Icon(icon, size: 22, color: PlayerTheme.ink),
          ),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: ZplaySpacing.s8,
        vertical: ZplaySpacing.s4,
      ),
      child: Row(
        children: [
          btn(Icons.remove_rounded, l10n.playerSyncNudgeEarlier, -0.1, _nudgeNode),
          Expanded(
            flex: 2,
            child: Text(
              l10n.playerSyncOffset(_delaySec.toStringAsFixed(1)),
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: ZplayType.label.toStyle(
                color: PlayerTheme.ink,
                tabular: true,
              ),
            ),
          ),
          btn(Icons.add_rounded, l10n.playerSyncNudgeLater, 0.1),
        ],
      ),
    );
  }
}
