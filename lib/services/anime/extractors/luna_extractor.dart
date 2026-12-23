import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

class LunaAnimeResult {
  final String url;
  final String server;
  final String quality;
  final String type;
  final Map<String, String> headers;

  LunaAnimeResult({
    required this.url,
    required this.server,
    required this.quality,
    required this.type,
    required this.headers,
  });
}

/// Pure-Dart Luna Stream Extractor for AnimeScraperService.
///
/// Originally ported from Vyla Luna (Next.js Server Actions on
/// luna-stream.me — that route is dead: the site 503s in maintenance and
/// the action POST 405s). The same backend now serves a keyless-for-luna
/// -origins API at api.luna-stream.me; only its megaplay route currently
/// answers for AniList ids.
class LunaExtractor {
  static final LunaExtractor instance = LunaExtractor._internal();
  LunaExtractor._internal();

  static const _apiBase = 'https://api.luna-stream.me';
  static const _ua =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

  String _cleanUrl(String rawUrl) {
    if (rawUrl.isEmpty) return '';
    return rawUrl.replaceFirst(
      'https://api.luna-stream.mehttps://api.luna-stream.me',
      'https://api.luna-stream.me',
    );
  }

  Future<List<LunaAnimeResult>> extract({
    required int anilistId,
    required int episodeNumber,
    required String category, // 'sub' or 'dub'
  }) async {
    final results = <LunaAnimeResult>[];
    final client = http.Client();

    try {
      final subtype = category.toLowerCase() == 'dub' ? 'dub' : 'sub';
      final uri = Uri.parse('$_apiBase/anime/megaplay/sources').replace(
        queryParameters: {
          'id': '$anilistId',
          'epNum': '$episodeNumber',
          if (subtype == 'dub') 'dub': 'true',
        },
      );

      final res = await client
          .get(
            uri,
            headers: {
              'User-Agent': _ua,
              // The API is keyless for requests claiming a luna-stream.me
              // origin (ALLOWED_KEYLESS_DOMAINS); without it: 401.
              'Origin': 'https://luna-stream.me',
              'Referer': 'https://luna-stream.me/',
              'Accept': 'application/json',
            },
          )
          .timeout(const Duration(seconds: 15));

      if (res.statusCode == 200) {
        final parsed = jsonDecode(res.body);
        final data = parsed is Map ? parsed['data'] : null;
        final sources = data is Map ? data['sources'] : null;

        if (sources is List) {
          for (final s in sources) {
            if (s is! Map) continue;
            final rawUrl = (s['proxyUrl'] ?? s['url'])?.toString();
            if (rawUrl == null || rawUrl.isEmpty) continue;

            final url = _cleanUrl(rawUrl);
            final format = (s['type']?.toString() ?? '').toLowerCase();
            final isHls =
                format == 'hls' ||
                format == 'm3u8' ||
                url.contains('.m3u8') ||
                url.contains('.txt') ||
                url.contains('/proxy?url=');

            results.add(
              LunaAnimeResult(
                url: url,
                server: 'Luna (Helios)',
                quality: s['quality']?.toString() ?? 'auto',
                type: isHls ? 'hls' : 'mp4',
                headers: {
                  'User-Agent': _ua,
                  'Referer': 'https://luna-stream.me/',
                },
              ),
            );
          }
        }
      }
    } catch (e) {
      if (kDebugMode) debugPrint('[LunaExtractor] extraction error: $e');
    } finally {
      client.close();
    }

    return results;
  }
}
