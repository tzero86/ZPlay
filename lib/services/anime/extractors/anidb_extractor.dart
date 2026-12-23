import 'dart:convert';
import 'dart:math';
import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

class AniDbEpisode {
  final int number;
  final String id;

  AniDbEpisode({required this.number, required this.id});
}

class AniDbResult {
  final String url;
  final String quality;
  final Map<String, String> headers;
  final String category; // 'sub' or 'dub'

  AniDbResult({
    required this.url,
    this.quality = 'auto',
    required this.headers,
    required this.category,
  });
}

class AniDbExtractor {
  static final AniDbExtractor instance = AniDbExtractor._internal();
  AniDbExtractor._internal();

  static const String _catalogBase = 'https://anilab2.amdapi.click';
  static const String _playBase = 'https://api.kyotoplayer.com';
  static const String _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36';

  // Kyoto signing (public values from the official client / open extension).
  static const String _appId = 'com.kyotoplayer';
  static const String _appVersion = '137';
  static const String _osVersion = '36';
  static const String _certHash =
      '482a900b2906766b2e8d3cf19fcf6d06d0b6c9569cb6305c9c43200a8e20979e';
  static const String _dataTableHex =
      '38559dcba97914a033bd00064d1a7cd3e3b61ca81d7fdd1656587a0d80015afd';
  static const List<String> _deviceModels = [
    'Google Pixel 8',
    'Google Pixel 8 Pro',
    'Google Pixel 9',
    'Google Pixel 9 Pro',
    'samsung SM-S921B',
    'samsung SM-S928B',
    'samsung SM-S931B',
    'OnePlus CPH2581',
  ];

  final http.Client _client = http.Client();
  final Random _rng = Random.secure();
  String? _deviceModel;
  Uint8List? _signingKey;

  // Cache: title/id -> post id
  final Map<String, int> _postIdCache = {};
  // Cache: postId -> list of episodes
  final Map<int, List<AniDbEpisode>> _episodesCache = {};

  Uint8List _hexDecode(String hex) {
    final out = Uint8List(hex.length ~/ 2);
    for (var i = 0; i < out.length; i++) {
      out[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return out;
  }

  String _hexEncode(List<int> bytes) {
    final sb = StringBuffer();
    for (final b in bytes) {
      sb.write(b.toRadixString(16).padLeft(2, '0'));
    }
    return sb.toString();
  }

  Uint8List _hmacSha256(List<int> key, List<int> message) {
    final hmac = crypto.Hmac(crypto.sha256, key);
    return Uint8List.fromList(hmac.convert(message).bytes);
  }

  Uint8List _signingKeyBytes() {
    return _signingKey ??= _hmacSha256(
      _hexDecode(_dataTableHex),
      _hexDecode(_certHash),
    );
  }

  String _nonce() {
    final bytes = List<int>.generate(16, (_) => _rng.nextInt(256));
    return base64Url.encode(bytes).replaceAll('=', '');
  }

  String _device() {
    return _deviceModel ??= _deviceModels[_rng.nextInt(_deviceModels.length)];
  }

  Future<Map<String, String>> _signedHeaders({
    required String method,
    required String path,
    required List<int> bodyBytes,
  }) async {
    final timestamp = (DateTime.now().millisecondsSinceEpoch ~/ 1000)
        .toString();
    final nonce = _nonce();
    final bodyHash = _hexEncode(crypto.sha256.convert(bodyBytes).bytes);
    final canonical = [
      method,
      path,
      bodyHash,
      timestamp,
      nonce,
      _appVersion,
    ].join('\n');
    final sig = _hexEncode(
      _hmacSha256(_signingKeyBytes(), utf8.encode(canonical)),
    );
    return {
      'Accept': 'application/json',
      'Content-Type': 'application/x-www-form-urlencoded',
      'User-Agent': _userAgent,
      'os-version': _osVersion,
      'app-id': _appId,
      'app-version': _appVersion,
      'device-model': _device(),
      'X-Kyoto-Ts': timestamp,
      'X-Kyoto-Nonce': nonce,
      'X-Kyoto-Sig': sig,
      'X-Kyoto-Cert': _certHash,
    };
  }

  Future<http.Response> _postSigned(
    String path,
    Map<String, String> fields,
  ) async {
    final body = fields.entries
        .map(
          (e) =>
              '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}',
        )
        .join('&');
    final bodyBytes = utf8.encode(body);
    final headers = await _signedHeaders(
      method: 'POST',
      path: path,
      bodyBytes: bodyBytes,
    );
    return _client
        .post(Uri.parse('$_playBase$path'), headers: headers, body: body)
        .timeout(const Duration(seconds: 15));
  }

  String _norm(String s) => s
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9\s]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  /// Searches AniLab catalog and returns a post id.
  Future<int?> mapAnime({required List<String> titleCandidates}) async {
    final uniqueTitles = <String>[];
    final seen = <String>{};

    for (final t in titleCandidates) {
      final clean = t.trim().toLowerCase();
      if (clean.isNotEmpty && seen.add(clean)) {
        uniqueTitles.add(t.trim());
      }
    }

    if (uniqueTitles.isEmpty) return null;

    final cacheKey = uniqueTitles.first.toLowerCase();
    if (_postIdCache.containsKey(cacheKey)) {
      return _postIdCache[cacheKey];
    }

    for (final title in uniqueTitles) {
      try {
        final uri = Uri.parse(
          '$_catalogBase/api/search',
        ).replace(queryParameters: {'query': title, 'page': '1'});
        final res = await _client
            .get(
              uri,
              headers: {'User-Agent': _userAgent, 'Accept': 'application/json'},
            )
            .timeout(const Duration(seconds: 12));
        if (res.statusCode != 200) continue;
        final data = jsonDecode(res.body);
        final posts = (data is Map && data['posts'] is List)
            ? (data['posts'] as List)
            : const [];
        if (posts.isEmpty) continue;

        final wanted = _norm(title);
        Map? best;
        var bestScore = -1;
        for (final p in posts) {
          if (p is! Map) continue;
          final t = _norm((p['title'] ?? '').toString());
          if (t.isEmpty) continue;
          var score = 0;
          if (t == wanted) {
            score = 100;
          } else if (t.contains(wanted) || wanted.contains(t)) {
            score = 50;
          } else {
            final a = t.split(' ').toSet();
            final b = wanted.split(' ').toSet();
            score = a.intersection(b).length;
          }
          if (score > bestScore) {
            bestScore = score;
            best = p;
          }
        }
        final chosen = best ?? (posts.first is Map ? posts.first as Map : null);
        final id = (chosen?['id'] as num?)?.toInt();
        if (id != null && id > 0) {
          _postIdCache[cacheKey] = id;
          return id;
        }
      } catch (e) {
        if (kDebugMode) debugPrint('[AniDb] Error searching for $title: $e');
      }
    }

    return null;
  }

  /// Gets episode list for an AniLab post id.
  Future<List<AniDbEpisode>?> getEpisodesByPostId(int postId) async {
    if (postId <= 0) return null;
    if (_episodesCache.containsKey(postId)) {
      return _episodesCache[postId];
    }

    try {
      final res = await _postSigned('/episodes', {'id': '$postId'});
      if (res.statusCode != 200) return null;
      final data = jsonDecode(res.body);
      final listRaw = (data is Map && data['list'] is List)
          ? (data['list'] as List)
          : const [];
      final list = <AniDbEpisode>[];
      for (final ep in listRaw) {
        if (ep is! Map) continue;
        final numVal = ep['number'];
        final num = numVal is int
            ? numVal
            : int.tryParse(numVal?.toString() ?? '') ?? 0;
        final id = ep['id']?.toString() ?? '';
        if (id.isEmpty) continue;
        list.add(
          AniDbEpisode(number: num == 0 ? list.length + 1 : num, id: id),
        );
      }
      if (list.isEmpty) return null;
      list.sort((a, b) => a.number.compareTo(b.number));
      _episodesCache[postId] = list;
      return list;
    } catch (e) {
      if (kDebugMode) debugPrint('[AniDb] Error fetching episodes: $e');
    }

    return null;
  }

  // Back-compat: old code passed a slug/id string.
  Future<List<AniDbEpisode>?> getEpisodes(Object providerId) async {
    final raw = providerId.toString();
    final n = int.tryParse(raw.split('-').last);
    if (n == null) return null;
    final postId = n < 1000000000 ? n + 1000000000 : n;
    return getEpisodesByPostId(postId);
  }

  /// Scrapes the video stream for an episode in SUB or DUB category.
  Future<AniDbResult?> scrapeEpisodeStream({
    required int postId,
    required int episodeNumber,
    required String category, // 'sub' or 'dub'
  }) async {
    try {
      final episodes = await getEpisodesByPostId(postId);
      if (episodes == null || episodes.isEmpty) return null;

      final ep = episodes.firstWhere(
        (e) => e.number == episodeNumber,
        orElse: () => episodes.first,
      );
      if (ep.number != episodeNumber &&
          episodes.any((e) => e.number == episodeNumber)) {
        return null;
      }

      final serversRes = await _postSigned('/servers', {
        'id': '$postId',
        'episode': ep.id,
      });
      if (serversRes.statusCode != 200) return null;
      final serversData = jsonDecode(serversRes.body);
      final servers = (serversData is Map && serversData['list'] is List)
          ? (serversData['list'] as List)
          : const [];
      if (servers.isEmpty) return null;

      final wantDub = category.toLowerCase() == 'dub';
      // Server ids look like "<episodeId>/<langCode>" (e.g. 123/jpn, 123/eng)
      Map? chosen;
      for (final s in servers) {
        if (s is! Map) continue;
        final sid = s['id']?.toString() ?? '';
        final lang = sid.contains('/') ? sid.split('/').last.toLowerCase() : '';
        final isDubLang = lang == 'eng' || lang == 'en';
        final isSubLang = lang == 'jpn' || lang == 'ja';
        if (wantDub && isDubLang) {
          chosen = s;
          break;
        }
        if (!wantDub && isSubLang) {
          chosen = s;
          break;
        }
      }
      chosen ??= servers.first is Map ? servers.first as Map : null;
      final serverId = chosen?['id']?.toString();
      if (serverId == null || serverId.isEmpty) return null;

      final streamRes = await _postSigned('/stream', {
        'id': '$postId',
        'server': serverId,
      });
      if (streamRes.statusCode != 200) return null;
      final streamData = jsonDecode(streamRes.body);
      final link = (streamData is Map ? streamData['link'] : null)?.toString();
      if (link == null || link.isEmpty) return null;

      return AniDbResult(
        url: link,
        quality: 'auto',
        category: wantDub ? 'dub' : 'sub',
        headers: {'User-Agent': _userAgent, 'Accept': '*/*'},
      );
    } catch (e) {
      if (kDebugMode) debugPrint('[AniDb] Scrape error: $e');
      return null;
    }
  }

  /// Convenience extractor integrating title mapping, episode lookup, and scraping.
  Future<AniDbResult?> extract({
    required List<String> titleCandidates,
    required int episodeNumber,
    required String category, // 'sub' or 'dub'
  }) async {
    final postId = await mapAnime(titleCandidates: titleCandidates);
    if (postId == null) return null;
    return scrapeEpisodeStream(
      postId: postId,
      episodeNumber: episodeNumber,
      category: category,
    );
  }
}
