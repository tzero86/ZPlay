import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

class AniPMAnimeResult {
  final String url;
  final String server;
  final String quality;
  final Map<String, String> headers;

  AniPMAnimeResult({
    required this.url,
    required this.server,
    required this.quality,
    required this.headers,
  });
}

/// Pure-Dart AniPM Stream Extractor for AnimeScraperService.
///
/// ani.pm moved to anipm.pk and dropped the old `/api/anime/src/servers`
/// endpoint (404). Playback now flows bootstrap -> settlar session ->
/// embed.settlar.io session -> direct HLS object URL.
class AniPMExtractor {
  static final AniPMExtractor instance = AniPMExtractor._internal();
  AniPMExtractor._internal();

  static const _baseUrl = 'https://anipm.pk';
  static const _embedBase = 'https://embed.settlar.io';
  static const _ua =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

  Future<Map<String, dynamic>?> _getJson(
    http.Client client,
    Uri uri, {
    String? referer,
  }) async {
    final res = await client
        .get(
          uri,
          headers: {
            'User-Agent': _ua,
            'Referer': referer ?? '$_baseUrl/',
            'Accept': 'application/json',
          },
        )
        .timeout(const Duration(seconds: 15));
    if (res.statusCode != 200) {
      if (kDebugMode) debugPrint('[AniPM] ${res.statusCode} $uri');
      return null;
    }
    final decoded = jsonDecode(res.body);
    return decoded is Map<String, dynamic> ? decoded : null;
  }

  Future<List<AniPMAnimeResult>> extract({
    required int anilistId,
    required int episodeNumber,
    required String category, // 'sub' or 'dub'
    String? title,
  }) async {
    final results = <AniPMAnimeResult>[];
    final client = http.Client();

    try {
      final lang = category.toLowerCase() == 'dub' ? 'dub' : 'sub';

      final bootstrap = await _getJson(
        client,
        Uri.parse(
          '$_baseUrl/api/anime/playback-bootstrap/anilist/$anilistId',
        ).replace(
          queryParameters: {
            'ep': '$episodeNumber',
            'lang': lang,
            'backup': '1',
          },
        ),
      );
      final selection = bootstrap?['settlarSelection']?.toString();
      if (selection == null || selection.isEmpty) return results;

      final session = await _getJson(
        client,
        Uri.parse('$_baseUrl/api/anime/settlar/session').replace(
          queryParameters: {
            'selection': selection,
            'provider': 'anipm',
            'ep': '$episodeNumber',
            'channel': lang,
            'telemetry': '0',
          },
        ),
      );
      final embedUrl = session?['embedUrl']?.toString() ?? '';
      final token = Uri.parse(embedUrl).queryParameters['t'];
      if (token == null || token.isEmpty) return results;

      final embedSession = await _getJson(
        client,
        Uri.parse(
          '$_embedBase/api/embed/session',
        ).replace(queryParameters: {'t': token}),
        referer: '$_baseUrl/',
      );
      final source = embedSession?['source']?.toString();
      if (source == null || source.isEmpty) return results;

      results.add(
        AniPMAnimeResult(
          url: source,
          server: 'AniPM (settlar)',
          quality: '1080p',
          headers: {
            'User-Agent': _ua,
            'Referer': '$_embedBase/',
            'Origin': _embedBase,
          },
        ),
      );
    } catch (e) {
      if (kDebugMode) debugPrint('[AniPMExtractor] error: $e');
    } finally {
      client.close();
    }

    return results;
  }
}
