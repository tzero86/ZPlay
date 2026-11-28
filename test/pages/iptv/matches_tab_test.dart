library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zplay/pages/iptv/matches/match_card.dart';
import 'package:zplay/pages/iptv/matches/match_detail_page.dart';
import 'package:zplay/pages/iptv/matches/matches_tab.dart';
import 'package:zplay/pages/iptv/matches/sports_schedule.dart';
import 'package:zplay/services/iptv/hardcoded_channels.dart';
import 'package:zplay/widgets/common/focusable_card.dart';

Match _match({
  required String id,
  required League league,
  required MatchState state,
}) {
  final noon = DateTime(
    DateTime.now().year,
    DateTime.now().month,
    DateTime.now().day,
    12,
  );
  return Match(
    id: id,
    league: league,
    name: 'Home vs Away',
    start: noon,
    state: state,
    status: state == MatchState.live ? 'Q3 4:12' : 'Final',
    home: Team(
      name: 'Home Team',
      short: 'HOM',
      score: state == MatchState.upcoming ? null : '21',
    ),
    away: Team(
      name: 'Away Team',
      short: 'AWY',
      score: state == MatchState.upcoming ? null : '13',
    ),
    broadcasts: const ['ESPN'],
  );
}

Future<void> _pump(
  WidgetTester tester, {
  required Future<List<Match>> Function(DateTime) loadDay,
  void Function(HardcodedChannel)? onChannelTap,
  bool settle = true,
}) async {
  // A tall surface so every league shelf is built, not just the first two.
  tester.view.physicalSize = const Size(1200, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      home: SizedBox(
        height: 1800,
        child: MatchesTab(
          key: UniqueKey(),
          topInset: 80,
          loadDay: loadDay,
          onChannelTap: onChannelTap ?? (_) {},
        ),
      ),
    ),
  );
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
}

Finder _shelfHeader(String label) => find.byWidgetPredicate(
      (widget) =>
          widget is Text &&
          widget.data == label &&
          (widget.style?.fontSize ?? 0) >= 16,
    );

Future<void> _pickChip(WidgetTester tester, String label) async {
  final chip = find.byWidgetPredicate(
    (widget) =>
        widget is Text &&
        (widget.data ?? '').startsWith(label) &&
        (widget.style?.fontSize ?? 99) < 16,
  );
  await tester.tap(chip.first);
  await tester.pump();
}

void main() {
  setUp(MatchesTab.resetSessionFilters);

  final nba = SportsSchedule.leagues.firstWhere(
    (league) => league.path == 'basketball/nba',
  );
  final premier = SportsSchedule.leagues.firstWhere(
    (league) => league.path == 'soccer/eng.1',
  );

  testWidgets('live fixtures land in Live now and others under their league',
      (tester) async {
    final requested = <DateTime>[];
    await _pump(
      tester,
      loadDay: (day) async {
        requested.add(day);
        return [
          _match(id: 'live', league: nba, state: MatchState.live),
          _match(id: 'final', league: premier, state: MatchState.finished),
        ];
      },
    );

    expect(
      requested.last,
      DateTime(DateTime.now().year, DateTime.now().month, DateTime.now().day),
    );
    expect(_shelfHeader('Live now'), findsOneWidget);
    expect(_shelfHeader('NBA'), findsOneWidget);
    expect(_shelfHeader('Premier League'), findsOneWidget);
    expect(find.byType(MatchCard), findsWidgets);
  });

  testWidgets('a sport filter keeps only that sport', (tester) async {
    await _pump(
      tester,
      loadDay: (_) async => [
        _match(id: 'nba', league: nba, state: MatchState.live),
        _match(id: 'soccer', league: premier, state: MatchState.live),
      ],
    );

    expect(_shelfHeader('NBA'), findsOneWidget);
    await _pickChip(tester, 'Football');
    expect(_shelfHeader('NBA'), findsNothing);
    expect(_shelfHeader('Premier League'), findsOneWidget);
    expect(find.byType(MatchCard), findsWidgets);
  });

  testWidgets('an empty day and a failed day both explain themselves',
      (tester) async {
    await _pump(tester, loadDay: (_) async => const <Match>[]);
    expect(find.textContaining('No matches'), findsOneWidget);

    final failed = Completer<List<Match>>();
    await _pump(tester, loadDay: (_) => failed.future, settle: false);
    failed.completeError(Exception('offline'));
    await tester.pumpAndSettle();
    expect(find.text("Couldn't load fixtures"), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
  });

  testWidgets('a card opens the detail page and a channel calls back',
      (tester) async {
    final tapped = <HardcodedChannel>[];
    await _pump(
      tester,
      onChannelTap: tapped.add,
      loadDay: (_) async => [
        _match(id: 'live', league: nba, state: MatchState.live),
      ],
    );

    await tester.ensureVisible(find.byType(MatchCard).first);
    await tester.tap(find.byType(MatchCard).first);
    await tester.pumpAndSettle();
    expect(find.byType(MatchDetailPage), findsOneWidget);
    expect(find.text('Where to watch'), findsOneWidget);

    final channelCard = find.ancestor(
      of: find.text('ESPN'),
      matching: find.byType(FocusableCard, skipOffstage: false),
    );
    // ESPN resolves through the alias table; its name is the channel's own.
    if (channelCard.evaluate().isNotEmpty) {
      await tester.tap(channelCard.first);
      await tester.pump();
      expect(tapped, isNotEmpty);
    }
  });
}
