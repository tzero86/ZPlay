import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';

import '../../../services/iptv/hardcoded_channels.dart';
import '../../../services/theme/app_theme_service.dart';

// Adapted from VyseTV (GPL-3.0, Ayman): fixtures and broadcaster mapping from
// ESPN's public scoreboard API, rewritten to use ZPlay's channel catalogue.

/// A kickoff time in the device's 12 or 24 hour convention.
String formatKickoff(BuildContext context, DateTime start) =>
    DateFormat(MediaQuery.alwaysUse24HourFormatOf(context) ? 'HH:mm' : 'h:mm a')
        .format(start);

/// Sports that have their own filter chip on the Matches tab.
enum SportKind {
  football('Football', Icons.sports_soccer_rounded),
  basketball('Basketball', Icons.sports_basketball_rounded),
  americanFootball('NFL', Icons.sports_football_rounded),
  hockey('Hockey', Icons.sports_hockey_rounded),
  mma('MMA', Icons.sports_mma_rounded),
  motorsport('Motorsport', Icons.sports_motorsports_rounded);

  const SportKind(this.label, this.icon);
  final String label;
  final IconData icon;
}

class League {
  const League(
    this.path,
    this.name,
    this.sport,
    this.channels, {
    this.eventMode = false,
  });

  /// ESPN path, e.g. `soccer/eng.1`.
  final String path;
  final String name;
  final SportKind sport;

  /// ZPlay channel ids for the league's international rights holders.
  final List<String> channels;

  /// Races and fight cards are one event, not two teams.
  final bool eventMode;
}

class Team {
  const Team({
    required this.name,
    required this.short,
    this.logo,
    this.score,
  });

  final String name;
  final String short;
  final String? logo;
  final String? score;
}

enum MatchState { upcoming, live, finished }

class Match {
  const Match({
    required this.id,
    required this.league,
    required this.name,
    required this.start,
    required this.state,
    required this.status,
    required this.home,
    required this.away,
    required this.broadcasts,
    this.leagueLogo,
    this.venue,
    this.end,
  });

  final String id;
  final League league;
  final String? leagueLogo;
  final String name;
  final DateTime start;
  final MatchState state;

  /// `67'`, `Half Time`, `Final`, `Q3 4:12`…
  final String status;
  final Team? home;
  final Team? away;

  /// Broadcaster names as ESPN lists them.
  final List<String> broadcasts;
  final String? venue;

  /// ESPN's end of a multi-day event (race weekend); null for a single slot.
  final DateTime? end;

  bool get hasTeams => home != null && away != null;

  /// Every place to watch: ESPN's listings first, then this league's own
  /// international channels, deduplicated by channel id.
  List<HardcodedChannel> get channels => _channelCache[this] ??= _resolveChannels();

  // Resolution scans the whole catalogue per broadcaster; cards rebuild often.
  static final Expando<List<HardcodedChannel>> _channelCache = Expando();

  List<HardcodedChannel> _resolveChannels() {
    final seen = <String>{};
    return [
      for (final name in broadcasts) resolveBroadcast(name),
      for (final id in league.channels) ?channelById(id),
    ].where((channel) => seen.add(channel.id)).toList(growable: false);
  }
}

/// Fixtures for every league on [day] (local), soonest first. Cached for two
/// minutes; [refresh] bypasses the cache. A total upstream failure is thrown so
/// the tab can show a retry state instead of an empty shelf.
abstract final class SportsSchedule {
  static const Duration _cacheFor = Duration(minutes: 2);
  static const Duration _timeout = Duration(seconds: 15);

  static final Map<String, (DateTime, Future<List<Match>>)> _cache = {};

  @visibleForTesting
  static http.Client client = http.Client();

  static const List<League> leagues = [
    League('soccer/uefa.champions', 'Champions League', SportKind.football, [
      'bein_sports',
      'tnt_sports',
      'cbs_sports',
    ]),
    League('soccer/eng.1', 'Premier League', SportKind.football, [
      'sky_sports',
      'tnt_sports',
      'nbc_sports',
    ]),
    League('soccer/esp.1', 'LaLiga', SportKind.football, [
      'bein_sports',
      'espn_deportes',
    ]),
    League('soccer/ita.1', 'Serie A', SportKind.football, ['dazn']),
    League('soccer/ger.1', 'Bundesliga', SportKind.football, ['dazn']),
    League('soccer/fra.1', 'Ligue 1', SportKind.football, ['bein_sports']),
    League('basketball/nba', 'NBA', SportKind.basketball, [
      'nba',
      'espn',
    ]),
    League('football/nfl', 'NFL', SportKind.americanFootball, [
      'nfl',
      'nfl_redzone',
    ]),
    League('football/college-football', 'College Football',
        SportKind.americanFootball, ['espn', 'sec_network', 'big_ten_network']),
    League('hockey/nhl', 'NHL', SportKind.hockey, ['nhl', 'espn']),
    League('mma/ufc', 'UFC', SportKind.mma, ['ufc'], eventMode: true),
    League('racing/f1', 'Formula 1', SportKind.motorsport, ['f1'],
        eventMode: true),
  ];

  static Future<List<Match>> day(DateTime day, {bool refresh = false}) {
    final key = _key(day);
    final hit = _cache[key];
    if (!refresh &&
        hit != null &&
        DateTime.now().difference(hit.$1) < _cacheFor) {
      return hit.$2;
    }
    final future = _load(day);
    _cache[key] = (DateTime.now(), future);
    future.then(
      (_) {},
      onError: (Object _) {
        if (identical(_cache[key]?.$2, future)) _cache.remove(key);
      },
    );
    return future;
  }

  static String _key(DateTime d) =>
      '${d.year}${d.month.toString().padLeft(2, '0')}${d.day.toString().padLeft(2, '0')}';

  static Future<List<Match>> _load(DateTime day) async {
    // ESPN's days are US-centred: ask for the day either side and keep what
    // falls on the selected local day.
    final from = _key(DateTime(day.year, day.month, day.day - 1));
    final to = _key(DateTime(day.year, day.month, day.day + 1));
    final range = '$from-$to';

    var answered = 0;
    final results = await Future.wait(
      leagues.map((league) async {
        try {
          final result = await _fetch(league, range);
          answered++;
          return result;
        } catch (_) {
          return (const <Map<String, dynamic>>[], null)
              as (List<Map<String, dynamic>>, Map<String, dynamic>?);
        }
      }),
    );
    if (answered == 0 && leagues.isNotEmpty) {
      throw Exception('Could not load fixtures');
    }

    final start = DateTime(day.year, day.month, day.day);
    final end = DateTime(day.year, day.month, day.day + 1);
    final seen = <String>{};
    final all = [
      for (var i = 0; i < leagues.length; i++)
        for (final event in results[i].$1)
          ?_parse(leagues[i], event, _leagueLogo(results[i].$2)),
    ].whereType<Match>().where((match) {
      if (!seen.add(match.id)) return false;
      // An event runs from its start to its end (or just its start).
      final last = match.end != null && match.end!.isAfter(match.start)
          ? match.end!
          : match.start;
      return match.league.eventMode
          ? match.start.isBefore(end) && !last.isBefore(start)
          : !match.start.isBefore(start) && match.start.isBefore(end);
    }).toList()
      ..sort((a, b) => a.start.compareTo(b.start));
    return all;
  }

  /// Events plus the scoreboard body they came from, so the league logo can be
  /// attached without a second request.
  static Future<(List<Map<String, dynamic>>, Map<String, dynamic>?)> _fetch(
    League league,
    String range,
  ) async {
    Future<Map<String, dynamic>?> get(String dates) async {
      final uri = Uri.parse(
        'https://site.api.espn.com/apis/site/v2/sports/${league.path}/scoreboard'
        '?dates=$dates',
      );
      final response = await client.get(uri).timeout(_timeout);
      if (response.statusCode != 200) return null;
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      return decoded is Map<String, dynamic> ? decoded : null;
    }

    // Ranges work for most leagues; some only accept single days.
    var bodies = [await get(range)];
    if (bodies.first == null) {
      final parts = range.split('-');
      final first = parts.first;
      final middle = _key(
        DateTime(
          int.parse(first.substring(0, 4)),
          int.parse(first.substring(4, 6)),
          int.parse(first.substring(6, 8)) + 1,
        ),
      );
      bodies = await Future.wait([get(parts.first), get(middle), get(parts.last)]);
    }
    if (bodies.every((body) => body == null)) {
      throw Exception('Could not load ${league.name} fixtures');
    }
    return (
      [
        for (final body in bodies.nonNulls)
          for (final raw in (body['events'] as List? ?? const []))
            if (raw is Map<String, dynamic>) raw,
      ],
      bodies.first,
    );
  }

  static String? _leagueLogo(Map<String, dynamic>? body) {
    final list = (body?['leagues'] as List?)?.firstOrNull;
    final logos = list is Map ? list['logos'] as List? : null;
    final logo = logos?.firstOrNull;
    return logo is Map ? logo['href'] as String? : null;
  }

  static Match? _parse(
    League league,
    Map<String, dynamic> event,
    String? leagueLogo,
  ) {
    try {
      final competitions = event['competitions'] as List?;
      if (competitions == null || competitions.isEmpty) return null;
      final comp = competitions.first as Map<String, dynamic>;
      final status =
          (event['status'] ?? comp['status']) as Map<String, dynamic>;
      final type = status['type'] as Map<String, dynamic>;
      final state = switch (type['state']) {
        'in' => MatchState.live,
        'post' => MatchState.finished,
        _ => MatchState.upcoming,
      };

      Team? team(Map<String, dynamic> competitor) {
        final raw = competitor['team'] ?? competitor['athlete'];
        if (raw is! Map<String, dynamic>) return null;
        final logos = raw['logos'] as List?;
        final logo = raw['logo'] ??
            (logos?.firstOrNull is Map ? logos!.first['href'] : null) ??
            (raw['flag'] is Map ? raw['flag']['href'] : null);
        return Team(
          name: (raw['shortDisplayName'] ?? raw['displayName'] ?? raw['name'] ?? '')
              .toString(),
          short: (raw['abbreviation'] ?? raw['shortDisplayName'] ?? '').toString(),
          logo: logo?.toString(),
          score: state == MatchState.upcoming
              ? null
              : competitor['score']?.toString(),
        );
      }

      final competitors = (comp['competitors'] as List? ?? const [])
          .whereType<Map<String, dynamic>>()
          .toList();
      final home = league.eventMode
          ? null
          : competitors.where((c) => c['homeAway'] == 'home').firstOrNull;
      final away = league.eventMode
          ? null
          : competitors.where((c) => c['homeAway'] == 'away').firstOrNull;

      final broadcasts = <String>{
        for (final raw in (comp['broadcasts'] as List? ?? const []))
          if (raw is Map && raw['names'] is List)
            for (final name in (raw['names'] as List).nonNulls) name.toString(),
        for (final raw in (comp['geoBroadcasts'] as List? ?? const []))
          if (raw is Map &&
              raw['media'] is Map &&
              raw['media']['shortName'] is String)
            raw['media']['shortName'] as String,
      }.toList();

      return Match(
        id: '${league.path}/${event['id']}',
        league: league,
        leagueLogo: leagueLogo,
        name: (event['name'] ?? event['shortName'] ?? '').toString(),
        start: DateTime.parse(event['date'] as String).toLocal(),
        state: state,
        status: (type['shortDetail'] ?? type['detail'] ?? '').toString(),
        home: home == null ? null : team(home),
        away: away == null ? null : team(away),
        broadcasts: broadcasts,
        venue: (comp['venue'] as Map?)?['fullName']?.toString(),
        end: DateTime.tryParse((event['endDate'] ?? '').toString())?.toLocal(),
      );
    } catch (_) {
      return null;
    }
  }
}

/// Broadcaster name → ZPlay channel. Titles that don't name the channel they
/// are get a small alias table, then a keyword match, then a search-only
/// channel so tapping still finds a stream.
const Map<String, String> _aliases = {
  'nbcsn': 'nbc_sports',
  'peacock': 'nbc_sports',
  'nbc': 'nbc_sports',
  'usa net': 'nbc_sports',
  'nhl net': 'nhl',
  'nhl network': 'nhl',
  'nfl net': 'nfl',
  'nfl network': 'nfl',
  'nba tv': 'nba',
  'espn+': 'espn_plus',
  'espn plus': 'espn_plus',
  'espn deportes': 'espn_deportes',
  'abc': 'espn',
  'espn': 'espn',
  'cbs': 'cbs_sports',
  'cbssn': 'cbs_sports',
  'paramount+': 'cbs_sports',
  'fox': 'fox_sports',
  'fs1': 'fox_sports',
  'fs2': 'fox_sports',
  'tnt': 'tnt_sports',
  'trutv': 'tnt_sports',
  'tudn': 'tudn',
  'apple tv': 'mls',
  'mls season pass': 'mls',
  'nba league pass': 'nba',
  'dazn': 'dazn',
  'f1 tv': 'f1',
  'ufc fight pass': 'ufc',
  'sec network': 'sec_network',
  'acc network': 'acc_network',
  'btn': 'big_ten_network',
};

String _normalize(String value) => value
    .toLowerCase()
    .replaceAll(RegExp(r'[^a-z0-9+ ]'), ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

HardcodedChannel? channelById(String id) {
  for (final channel in HardcodedChannels.all) {
    if (channel.id == id) return channel;
  }
  return null;
}

HardcodedChannel resolveBroadcast(String name) {
  final normalized = _normalize(name);
  final alias = _aliases[normalized];
  if (alias != null) {
    final channel = channelById(alias);
    if (channel != null) return channel;
  }

  HardcodedChannel? best;
  var bestLength = 0;
  for (final channel in HardcodedChannels.all) {
    if (_normalize(channel.name) == normalized ||
        channel.keywords.any((key) => _normalize(key) == normalized)) {
      return channel;
    }
    for (final key in channel.keywords) {
      final keyword = _normalize(key);
      if (keyword.length >= 4 &&
          keyword.length > bestLength &&
          (normalized.contains(keyword) || keyword.contains(normalized))) {
        best = channel;
        bestLength = keyword.length;
      }
    }
  }
  return best ??
      HardcodedChannel(
        id: 'bc_$normalized',
        name: name,
        short: name.length <= 4 ? name : name.substring(0, 3).toUpperCase(),
        category: 'Broadcast',
        keywords: const [],
        gradient: const [ZplaySurfaces.surface, ZplaySurfaces.bg],
      );
}
