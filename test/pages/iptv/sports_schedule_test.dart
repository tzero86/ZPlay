library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:zplay/pages/iptv/matches/sports_schedule.dart';

Map<String, dynamic> _body(List<Map<String, dynamic>> events) => {
      'leagues': [
        {'logos': [{'href': 'https://images.example/nba.png'}]},
      ],
      'events': events,
    };

Map<String, dynamic> _event({
  required String id,
  required DateTime start,
  required String state,
  String? homeScore,
  String? awayScore,
  List<String> broadcasts = const [],
  DateTime? end,
}) {
  return {
    'id': id,
    'name': 'Home vs Away',
    'date': start.toUtc().toIso8601String(),
    if (end != null) 'endDate': end.toUtc().toIso8601String(),
    'status': {
      'type': {'state': state, 'shortDetail': 'Q3 4:12'},
    },
    'competitions': [
      {
        'competitors': [
          {
            'homeAway': 'home',
            'score': homeScore,
            'team': {
              'displayName': 'Home Team',
              'shortDisplayName': 'Home',
              'abbreviation': 'HOM',
              'logo': 'https://images.example/home.png',
            },
          },
          {
            'homeAway': 'away',
            'score': awayScore,
            'team': {
              'displayName': 'Away Team',
              'shortDisplayName': 'Away',
              'abbreviation': 'AWY',
            },
          },
        ],
        'broadcasts': [
          {'names': broadcasts},
        ],
        'venue': {'fullName': 'Arena'},
      },
    ],
  };
}

void main() {
  final originalClient = SportsSchedule.client;

  tearDown(() {
    SportsSchedule.client = originalClient;
  });

  test('parses live, finished and upcoming fixtures with hidden scores',
      () async {
    final day = DateTime(2026, 11, 28);
    final noon = DateTime(day.year, day.month, day.day, 12);
    SportsSchedule.client = MockClient((request) async {
      if (!request.url.path.contains('basketball/nba')) {
        return http.Response(jsonEncode(_body(const [])), 200);
      }
      return http.Response(
        jsonEncode(_body([
          _event(
            id: '1',
            start: noon,
            state: 'in',
            homeScore: '21',
            awayScore: '13',
            broadcasts: const ['ESPN', 'NBA TV'],
          ),
          _event(
            id: '2',
            start: noon.add(const Duration(hours: 2)),
            state: 'post',
            homeScore: '107',
            awayScore: '99',
          ),
          _event(
            id: '3',
            start: noon.add(const Duration(hours: 4)),
            state: 'pre',
          ),
        ])),
        200,
      );
    });

    final matches = await SportsSchedule.day(day, refresh: true);

    expect(matches, hasLength(3));
    expect(matches.map((m) => m.state), [
      MatchState.live,
      MatchState.finished,
      MatchState.upcoming,
    ]);
    expect(matches.first.status, 'Q3 4:12');
    expect(matches.first.home?.score, '21');
    expect(matches.first.leagueLogo, 'https://images.example/nba.png');
    expect(matches.first.broadcasts, ['ESPN', 'NBA TV']);
    expect(matches.first.venue, 'Arena');
    expect(matches.last.home?.score, isNull);
    expect(matches.last.away?.score, isNull);
  });

  test('falls back to three single-day calls when a range is rejected',
      () async {
    final singleDays = <String>[];
    SportsSchedule.client = MockClient((request) async {
      final dates = request.url.queryParameters['dates'] ?? '';
      if (dates.contains('-')) return http.Response('bad range', 400);
      singleDays.add(dates);
      return http.Response(jsonEncode(_body(const [])), 200);
    });

    await SportsSchedule.day(DateTime(2026, 11, 28), refresh: true);

    expect(singleDays, isNotEmpty);
    expect(singleDays.toSet(), {
      '20261127',
      '20261128',
      '20261129',
    });
  });

  test('keeps only the local day, letting multi-day events span their days', () async {
    final day = DateTime(2026, 11, 28);
    final noon = DateTime(day.year, day.month, day.day, 12);
    SportsSchedule.client = MockClient((request) async {
      final path = request.url.path;
      if (path.contains('basketball/nba')) {
        return http.Response(
          jsonEncode(_body([
            _event(id: 'in', start: noon, state: 'pre'),
            _event(
              id: 'out',
              start: noon.add(const Duration(days: 2)),
              state: 'pre',
            ),
          ])),
          200,
        );
      }
      if (path.contains('mma/ufc')) {
        return http.Response(
          jsonEncode(_body([
            _event(
              id: 'fight',
              start: noon.subtract(const Duration(days: 1)),
              end: noon.add(const Duration(days: 1)),
              state: 'pre',
            ),
            _event(
              id: 'later',
              start: noon.add(const Duration(days: 2)),
              state: 'pre',
            ),
          ])),
          200,
        );
      }
      return http.Response(jsonEncode(_body(const [])), 200);
    });

    final matches = await SportsSchedule.day(day, refresh: true);

    expect(matches.map((m) => m.id), contains('basketball/nba/in'));
    expect(matches.map((m) => m.id), isNot(contains('basketball/nba/out')));
    expect(matches.map((m) => m.id), contains('mma/ufc/fight'));
    expect(matches.map((m) => m.id), isNot(contains('mma/ufc/later')));
  });

  test('a match resolves its channels once', () {
    final match = Match(
      id: 'x',
      league: SportsSchedule.leagues.first,
      name: 'A vs B',
      start: DateTime(2026, 11, 28),
      state: MatchState.upcoming,
      status: '',
      home: null,
      away: null,
      broadcasts: const ['ESPN'],
    );
    expect(identical(match.channels, match.channels), isTrue);
  });

  test('broadcaster names resolve to ZPlay channels', () {
    expect(resolveBroadcast('ESPN+').id, 'espn_plus');
    expect(resolveBroadcast('NFL Network').id, 'nfl');
    expect(resolveBroadcast('FS1').id, isNotEmpty);
    expect(resolveBroadcast('Some Unknown Network').id, startsWith('bc_'));
  });

  test('a total upstream failure is surfaced to the caller', () async {
    SportsSchedule.client =
        MockClient((_) async => http.Response('nope', 503));

    await expectLater(
      SportsSchedule.day(DateTime(2026, 11, 28), refresh: true),
      throwsException,
    );
  });
}
