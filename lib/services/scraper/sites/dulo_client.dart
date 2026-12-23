import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../stream_scraper.dart';

/// Represents a single video stream extracted from Dulo.
class DuloStream {
  final String url;
  final String title;
  final String type;
  final String quality;

  DuloStream({
    required this.url,
    required this.title,
    required this.type,
    required this.quality,
  });

  factory DuloStream.fromJson(Map<String, dynamic> json) {
    return DuloStream(
      url: json['url']?.toString() ?? '',
      title: json['title']?.toString() ?? 'Source',
      type: json['type']?.toString() ?? 'hls',
      quality: json['quality']?.toString() ?? 'Auto',
    );
  }
}

/// Core client managing session handshake and stream extraction across Dulo.
///
/// The service moved under /dulo/api and now requires the public baked API
/// key (from dulo.gd's player bundle) plus a session cookie and Origin.
class DuloClient {
  static final DuloClient instance = DuloClient._internal();
  DuloClient._internal();

  static const List<String> _domains = [
    'https://dulo.gd',
  ];

  static const String _ua = kZplayUserAgent;
  static const String _apiKey = 'WDNUNBUB3HR983Y9ISBADK4O82';

  String? _cachedSessionCookie;
  DateTime? _sessionExpiry;
  String _activeDomain = _domains.first;

  String get activeDomain => _activeDomain;

  Map<String, String> get playbackHeaders => {
        'User-Agent': _ua,
        'Referer': 'https://d.dulo.gd/',
        'Origin': 'https://d.dulo.gd',
      };

  Map<String, String> _apiHeaders(String domain, {String? cookie}) => {
        'User-Agent': _ua,
        'Accept': 'application/json',
        'Content-Type': 'application/json',
        'Referer': '$domain/dulo/',
        'Origin': domain,
        'X-API-Key': _apiKey,
        'Authorization': 'Bearer $_apiKey',
        if (cookie != null && cookie.isNotEmpty) 'Cookie': cookie,
      };

  /// Obtains or reuses an active `__Host-amri_session` cookie from Dulo.
  Future<String?> _getSessionCookie(String domain) async {
    if (_cachedSessionCookie != null &&
        _sessionExpiry != null &&
        DateTime.now().isBefore(_sessionExpiry!)) {
      return _cachedSessionCookie;
    }

    try {
      final uri = Uri.parse('$domain/dulo/api/session');
      final res = await http
          .get(uri, headers: _apiHeaders(domain))
          .timeout(const Duration(seconds: 10));

      if (res.statusCode == 200) {
        final setCookie = res.headers['set-cookie'];
        if (setCookie != null && setCookie.isNotEmpty) {
          final match =
              RegExp(r'(__Host-amri_session=[^;]+)').firstMatch(setCookie);
          final cookieVal =
              match != null ? match.group(1) : setCookie.split(';').first;
          _cachedSessionCookie = cookieVal;
          _sessionExpiry = DateTime.now().add(const Duration(hours: 6));
          return _cachedSessionCookie;
        }
        // Session may be accepted without an explicit cookie in some envs.
        _sessionExpiry = DateTime.now().add(const Duration(hours: 1));
        return _cachedSessionCookie;
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[DuloClient] Session fetch error ($domain): $e');
      }
    }

    return null;
  }

  void _yieldSources(
    dynamic data,
    Set<String> seenUrls,
    void Function(DuloStream) emit,
  ) {
    if (data is! Map) return;
    final rawSources = data['sources'];
    if (rawSources is! List) return;
    for (final item in rawSources) {
      if (item is! Map<String, dynamic>) continue;
      final stream = DuloStream.fromJson(item);
      if (stream.url.isNotEmpty &&
          stream.url.startsWith('http') &&
          seenUrls.add(stream.url)) {
        emit(stream);
      }
    }
  }

  /// Extracts streams from `/dulo/api/sources/...` (JSON; legacy SSE tolerated).
  Stream<DuloStream> fetchSourcesStream(Map<String, dynamic> payload) async* {
    final seenUrls = <String>{};
    final type = payload['type']?.toString();

    for (final domain in _domains) {
      final client = http.Client();
      var receivedAny = false;

      try {
        final cookie = await _getSessionCookie(domain);

        Uri uri;
        if (type == 'anime') {
          uri = Uri.parse('$domain/dulo/api/sources/anime').replace(
            queryParameters: {
              'anilist': '${payload['anilistId']}',
              'episode': '${payload['episode']}',
            },
          );
        } else {
          final qp = <String, String>{
            'tmdb': '${payload['tmdbId']}',
            'smart': '1',
          };
          if (payload['season'] != null) qp['season'] = '${payload['season']}';
          if (payload['episode'] != null) {
            qp['episode'] = '${payload['episode']}';
          }
          uri = Uri.parse('$domain/dulo/api/sources').replace(
            queryParameters: qp,
          );
        }

        final res = await client
            .get(uri, headers: _apiHeaders(domain, cookie: cookie))
            .timeout(const Duration(seconds: 15));

        if (res.statusCode == 200) {
          _activeDomain = domain;
          final body = res.body.trim();
          if (body.startsWith('{')) {
            final data = jsonDecode(body);
            final out = <DuloStream>[];
            _yieldSources(data, seenUrls, out.add);
            for (final s in out) {
              receivedAny = true;
              yield s;
            }
          } else {
            // Legacy SSE fallback.
            for (final line in const LineSplitter().convert(body)) {
              final trimmed = line.trim();
              if (!trimmed.startsWith('data:')) continue;
              final jsonPart = trimmed.substring(5).trim();
              if (jsonPart.isEmpty || !jsonPart.startsWith('{')) continue;
              try {
                final data = jsonDecode(jsonPart);
                final out = <DuloStream>[];
                _yieldSources(data, seenUrls, out.add);
                for (final s in out) {
                  receivedAny = true;
                  yield s;
                }
              } catch (_) {}
            }
          }

          if (receivedAny) {
            client.close();
            return;
          }
        } else if (res.statusCode == 401 || res.statusCode == 403) {
          _cachedSessionCookie = null;
          _sessionExpiry = null;
          if (kDebugMode) {
            debugPrint(
                '[DuloClient] ${res.statusCode} $uri body=${res.body}');
          }
        }
      } catch (e) {
        if (kDebugMode) {
          debugPrint('[DuloClient] extraction error ($domain): $e');
        }
      } finally {
        client.close();
      }

      if (receivedAny) return;
    }
  }

  /// Helper for Movies.
  Stream<DuloStream> getMovieStreams(int tmdbId) {
    return fetchSourcesStream({
      'type': 'movie',
      'tmdbId': tmdbId,
    });
  }

  /// Helper for TV series.
  Stream<DuloStream> getTvStreams(int tmdbId, int season, int episode) {
    return fetchSourcesStream({
      'type': 'tv',
      'tmdbId': tmdbId,
      'season': season,
      'episode': episode,
    });
  }

  /// Helper for Anime.
  Stream<DuloStream> getAnimeStreams(int anilistId, int episode) {
    return fetchSourcesStream({
      'type': 'anime',
      'anilistId': anilistId,
      'episode': episode,
    });
  }
}
