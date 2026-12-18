import 'dart:async';

import 'package:flutter/material.dart';

import '../../../services/iptv/hardcoded_channels.dart';
import '../../../services/layout/form_factor.dart';
import '../../../services/theme/design_tokens.dart';
import '../../../widgets/common/hover_scroll_rail.dart';
import '../../../widgets/common/section_header.dart';
import '../../../widgets/common/tab_strip.dart';
import '../widgets/iptv_empty_state.dart';
import 'match_card.dart';
import 'match_detail_page.dart';
import 'sports_schedule.dart';

/// Live TV → Matches: pick a day and a sport, then see every fixture by league
/// with the channels carrying it. Adapted from VyseTV (GPL-3.0, Ayman).
class MatchesTab extends StatefulWidget {
  const MatchesTab({
    super.key,
    required this.topInset,
    required this.onChannelTap,
    this.active = true,
    this.loadDay = SportsSchedule.day,
  });

  /// Space the pinned chrome spends above this tab's content.
  final double topInset;

  /// Where a "where to watch" channel goes: the page's existing channel sheet.
  final void Function(HardcodedChannel channel) onChannelTap;

  /// False while another Live TV tab is showing; the live refresh pauses.
  final bool active;

  /// Injectable so widget tests never touch the network.
  final Future<List<Match>> Function(DateTime day) loadDay;

  /// The day and sport are session state; tests clear them between cases.
  @visibleForTesting
  static void resetSessionFilters() => _MatchesTabState.resetSession();

  @override
  State<MatchesTab> createState() => _MatchesTabState();
}

class _MatchesTabState extends State<MatchesTab> {
  static int _lastOffset = 0;
  static SportKind? _lastSport;

  static void resetSession() {
    _lastOffset = 0;
    _lastSport = null;
  }

  late int _offset = _lastOffset;
  late SportKind? _sport = _lastSport;
  late Future<List<Match>> _future = _load();
  Timer? _tick;

  /// A live-score refresh keeps the shelves on screen; a day change or retry
  /// shows the loading line instead of the previous day's fixtures.
  bool _softRefresh = false;

  static const _weekdays = [
    'Mon',
    'Tue',
    'Wed',
    'Thu',
    'Fri',
    'Sat',
    'Sun',
  ];

  DateTime get _day {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day + _offset);
  }

  @override
  void initState() {
    super.initState();
    // Scores move; refresh only while something on screen is live.
    _tick = Timer.periodic(const Duration(seconds: 60), (_) async {
      if (!widget.active) return;
      try {
        final list = await _future;
        if (mounted && list.any((match) => match.state == MatchState.live)) {
          setState(() {
            _softRefresh = true;
            _future = _load();
          });
        }
      } catch (_) {
        // A failed load already shows its retry state.
      }
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Future<List<Match>> _load() => widget.loadDay(_day);

  void _pickDay(int offset) {
    setState(() {
      _offset = _lastOffset = offset;
      _softRefresh = false;
      _future = _load();
    });
  }

  String _dayLabel(int offset) {
    if (offset == -1) return 'Yesterday';
    if (offset == 0) return 'Today';
    if (offset == 1) return 'Tomorrow';
    final now = DateTime.now();
    final day = DateTime(now.year, now.month, now.day + offset);
    return '${_weekdays[day.weekday - 1]} ${day.day}';
  }

  @override
  Widget build(BuildContext context) {
    final television =
        FormFactorService.of(context) == FormFactor.television;
    final stripHeight = television ? ZplaySpacing.s48 : 44.0;

    return FutureBuilder<List<Match>>(
      future: _future,
      builder: (context, snapshot) {
        final stale = snapshot.connectionState == ConnectionState.waiting &&
            !_softRefresh;
        final all = stale ? const <Match>[] : snapshot.data ?? const <Match>[];
        final sports = {for (final match in all) match.league.sport};
        final visible = [
          for (final match in all)
            if (_sport == null || match.league.sport == _sport) match,
        ];
        final live = [
          for (final match in visible) if (match.state == MatchState.live) match,
        ];

        return ListView(
          padding: EdgeInsets.only(top: widget.topInset),
          children: [
            SizedBox(
              height: stripHeight,
              child: TabStrip<int>(
                options: [
                  for (var offset = -1; offset <= 6; offset++)
                    TabStripOption<int>(
                      value: offset,
                      label: _dayLabel(offset),
                    ),
                ],
                selected: _offset,
                onSelected: _pickDay,
                semanticsLabel: 'Fixture days',
                height: stripHeight,
              ),
            ),
            if (sports.length > 1) ...[
              const SizedBox(height: ZplaySpacing.s8),
              SizedBox(
                height: stripHeight,
                child: TabStrip<SportKind?>(
                  options: [
                    const TabStripOption<SportKind?>(
                      value: null,
                      label: 'All sports',
                      icon: Icons.sports_rounded,
                    ),
                    for (final sport in SportKind.values)
                      if (sports.contains(sport))
                        TabStripOption<SportKind?>(
                          value: sport,
                          label: sport.label,
                          icon: sport.icon,
                        ),
                  ],
                  selected: _sport,
                  onSelected: (sport) =>
                      setState(() => _sport = _lastSport = sport),
                  semanticsLabel: 'Sports',
                  height: stripHeight,
                ),
              ),
            ],
            const SizedBox(height: ZplaySpacing.s24),
            if (snapshot.connectionState == ConnectionState.waiting &&
                all.isEmpty)
              const IptvStatusLine(
                text: 'Loading fixtures…',
                busy: true,
              )
            else if (snapshot.hasError)
              IptvEmptyState(
                icon: Icons.wifi_off_rounded,
                title: "Couldn't load fixtures",
                body: 'Check your connection and try again.',
                actionLabel: 'Retry',
                onAction: () => setState(() {
                  _softRefresh = false;
                  _future = _load();
                }),
              )
            else if (visible.isEmpty)
              IptvEmptyState(
                icon: Icons.event_busy_rounded,
                title: 'No matches ${_dayLabel(_offset).toLowerCase()}',
                body: 'Try another day or sport.',
              )
            else ...[
              if (live.isNotEmpty) _shelf('Live now', live),
              for (final league in SportsSchedule.leagues)
                _shelfForLeague(league, visible),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  ZplaySpacing.s24,
                  ZplaySpacing.s16,
                  ZplaySpacing.s24,
                  0,
                ),
                child: Text(
                  'Fixtures and US listings from ESPN. International channels '
                  'added by ZPlay.',
                  style: ZplayType.caption.toStyle(
                    color: context.tokens.textMuted,
                  ),
                ),
              ),
            ],
            const SizedBox(height: ZplaySpacing.s40),
          ],
        );
      },
    );
  }

  Widget _shelfForLeague(League league, List<Match> matches) {
    final inLeague = [
      for (final match in matches)
        if (match.league.path == league.path) match,
    ];
    return inLeague.isEmpty ? const SizedBox.shrink() : _shelf(league.name, inLeague);
  }

  Widget _shelf(String title, List<Match> matches) {
    return Padding(
      padding: const EdgeInsets.only(bottom: ZplaySpacing.s24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHeader(title: title, count: matches.length),
          const SizedBox(height: ZplaySpacing.s8),
          HoverScrollRail(
            height: 184,
            itemCount: matches.length,
            padding: const EdgeInsets.symmetric(horizontal: ZplaySpacing.s16),
            spacing: ZplaySpacing.s12,
            itemBuilder: (context, index) => MatchCard(
              match: matches[index],
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => MatchDetailPage(
                    match: matches[index],
                    onChannelTap: widget.onChannelTap,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
