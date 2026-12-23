import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:crypto/crypto.dart' as cr;
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:pointycastle/export.dart' as pc;

class VidNestAnimeResult {
  final String url;
  final String server;
  final String quality;
  final Map<String, String> headers;

  VidNestAnimeResult({
    required this.url,
    required this.server,
    required this.quality,
    required this.headers,
  });
}

/// Pure-Dart VidNest Stream Extractor for AnimeScraperService.
///
/// Ported 1-to-1 from Vyla VidNest provider.
/// Custom alphabet substitution deciphering for hianime/anime endpoints.
class VidNestExtractor {
  static final VidNestExtractor instance = VidNestExtractor._internal();
  VidNestExtractor._internal();

  static const _baseUrl = 'https://vidnest.fun';
  // new.vidnest.fun died (Cloudflare 523); the embed page now calls the
  // pro mox host (see vidnest.fun's JS chunks for the current base).
  static const _apiBaseUrl = 'https://promox.vidnest.fun';
  static const _apiSecret = 'K3p8vQ2mX9rL5wZ0fN7bG1sH4tJ6dC9_y8S3wM1nQ5pL2';
  static const _ua =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

  static const _alphabet =
      'RB0fpH8ZEyVLkv7c2i6MAJ5u3IKFDxlS1NTsnGaqmXYdUrtzjwObCgQP94hoeW+/=';
  static final Uint8List _revMap = () {
    final map = Uint8List(256);
    for (var i = 0; i < _alphabet.length; i++) {
      map[_alphabet.codeUnitAt(i)] = i;
    }
    return map;
  }();

  dynamic _decrypt(String payload) {
    try {
      final len = payload.length;
      final bytes = Uint8List(len);
      var j = 0;
      for (var i = 0; i < len; i += 4) {
        final c0 = i < len ? (_revMap[payload.codeUnitAt(i)]) : 64;
        final c1 = (i + 1) < len ? (_revMap[payload.codeUnitAt(i + 1)]) : 64;
        final c2 = (i + 2) < len ? (_revMap[payload.codeUnitAt(i + 2)]) : 64;
        final c3 = (i + 3) < len ? (_revMap[payload.codeUnitAt(i + 3)]) : 64;

        bytes[j++] = (c0 << 2) | (c1 >> 4);
        if (c2 != 64) bytes[j++] = ((c1 & 15) << 4) | (c2 >> 2);
        if (c3 != 64) bytes[j++] = ((c2 & 3) << 6) | c3;
      }
      final jsonStr = utf8.decode(bytes.sublist(0, j));
      return jsonDecode(jsonStr);
    } catch (_) {
      return null;
    }
  }

  // v2 payloads {"d","n","v":2}: key = SHA256("<n>|<secret>"), AES-256-GCM,
  // iv = first 12 bytes of b64url(d), tag = last 16. Secret and host ship in
  // vidnest.fun's public JS chunks; if playback empties again they rotated.
  Map<String, dynamic>? _decryptV2(String d, String n) {
    try {
      final key = Uint8List.fromList(
        cr.sha256.convert(utf8.encode('$n|$_apiSecret')).bytes,
      );
      final padded = d + '=' * ((4 - d.length % 4) % 4);
      final raw = base64Url.decode(padded);
      if (raw.length <= 28) return null;
      final iv = raw.sublist(0, 12);
      final ctTag = Uint8List.fromList(raw.sublist(12));
      final cipher = pc.GCMBlockCipher(pc.AESEngine())
        ..init(
          false,
          pc.AEADParameters(pc.KeyParameter(key), 128, iv, Uint8List(0)),
        );
      final plain = utf8.decode(cipher.process(ctTag));
      final decoded = jsonDecode(plain);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (e) {
      if (kDebugMode) debugPrint('[VidNestExtractor] v2 decrypt failed: $e');
      return null;
    }
  }

  Future<List<VidNestAnimeResult>> extract({
    required int anilistId,
    required int episodeNumber,
    required String category, // 'sub' or 'dub'
  }) async {
    final results = <VidNestAnimeResult>[];
    final client = http.Client();

    try {
      final catParam = category.toLowerCase() == 'dub' ? 'dub' : 'sub';
      // The API demands a random `_n` nonce (base64url of 16 bytes, no
      // signing) or it answers 403 "missing or invalid nonce".
      final secure = Random.secure();
      final nonceBytes = Uint8List.fromList(
        List.generate(16, (_) => secure.nextInt(256)),
      );
      final nonce = base64Url.encode(nonceBytes).replaceAll('=', '');
      final endpoint =
          '$_apiBaseUrl/hianime/anime/$anilistId/$episodeNumber/$catParam/hd-2?_n=$nonce';

      final res = await client
          .get(
            Uri.parse(endpoint),
            headers: {
              'User-Agent': _ua,
              'Accept': 'application/json, text/javascript, */*; q=0.01',
              'Referer': '$_baseUrl/',
              'Origin': _baseUrl,
            },
          )
          .timeout(const Duration(seconds: 15));

      if (res.statusCode == 200) {
        final json = jsonDecode(res.body);
        if (json is Map) {
          final dynamic data;
          if (json['d'] is String && json['n'] is String) {
            data = _decryptV2(json['d'] as String, json['n'] as String);
          } else if (json['encrypted'] == true) {
            data = _decrypt(json['data']?.toString() ?? '');
          } else {
            data = json['data'];
          }

          if (data is Map &&
              data['sources'] is List &&
              (data['sources'] as List).isNotEmpty) {
            final file = data['sources'][0]['file']?.toString();
            if (file != null && file.isNotEmpty) {
              const proxyHeaders = {
                'user-agent':
                    'Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:137.0) Gecko/20100101 Firefox/137.0',
                'accept': '*/*',
                'origin': 'https://megaplay.buzz',
                'referer': 'https://megaplay.buzz/',
              };

              final proxiedUrl =
                  'https://megacloud.animanga.fun/proxy?url=${Uri.encodeComponent(file)}&headers=${Uri.encodeComponent(jsonEncode(proxyHeaders))}';

              results.add(
                VidNestAnimeResult(
                  url: proxiedUrl,
                  server: 'VidNest (HiAnime)',
                  quality: '1080p',
                  headers: {
                    'User-Agent': _ua,
                    'Referer': '$_baseUrl/',
                    'Origin': _baseUrl,
                  },
                ),
              );
            }
          }
        }
      }
    } catch (e) {
      if (kDebugMode) debugPrint('[VidNestExtractor] error: $e');
    } finally {
      client.close();
    }

    return results;
  }
}
