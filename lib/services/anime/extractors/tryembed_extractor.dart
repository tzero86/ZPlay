import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart' as cr;
import 'package:flutter/foundation.dart';
import 'package:pointycastle/export.dart' as pc;

class TryEmbedTrack {
  final String file;
  final String label;
  final String lang;
  final bool isDefault;

  TryEmbedTrack({
    required this.file,
    required this.label,
    required this.lang,
    this.isDefault = false,
  });

  factory TryEmbedTrack.fromJson(Map<String, dynamic> json) {
    return TryEmbedTrack(
      file: json['url']?.toString() ?? json['file']?.toString() ?? '',
      label: json['label']?.toString() ?? 'Subtitles',
      lang: json['lang']?.toString() ?? 'en',
      isDefault: json['default'] == true,
    );
  }
}

class TryEmbedResult {
  final String url;
  final String serverName; // e.g. "Moko", "Beta", "Timi", "Light", "Zen"
  final Map<String, String> headers;
  final List<TryEmbedTrack> tracks;
  final Map<String, dynamic>? intro;
  final Map<String, dynamic>? outro;
  final String category; // 'sub' or 'dub'

  TryEmbedResult({
    required this.url,
    required this.serverName,
    required this.headers,
    this.tracks = const [],
    this.intro,
    this.outro,
    required this.category,
  });
}

class TryEmbedExtractor {
  static final TryEmbedExtractor instance = TryEmbedExtractor._internal();
  TryEmbedExtractor._internal();

  static const String baseUrl = 'https://tryembed.us.cc';
  static const String _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/147.0.0.0 Safari/537.36';

  final HttpClient _httpClient = HttpClient()
    ..connectionTimeout = const Duration(seconds: 10);

  /// Scrapes the video stream and subtitles from TryEmbed for an Anilist Anime ID and Episode.
  Future<List<TryEmbedResult>> extractAll({
    required int anilistId,
    required int episodeNumber,
    required String category, // 'sub' or 'dub'
  }) async {
    final results = <TryEmbedResult>[];
    try {
      final cat = category.toLowerCase() == 'dub' ? 'dub' : 'sub';
      final embedUrl =
          '$baseUrl/embed/anime/$anilistId/$episodeNumber/$cat?autoSkip=true';

      final embedReq = await _httpClient.getUrl(Uri.parse(embedUrl));
      embedReq.headers.set('User-Agent', _userAgent);
      embedReq.headers.set(
        'Accept',
        'text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,image/webp,image/apng,*/*;q=0.8',
      );
      embedReq.headers.set('Accept-Language', 'en-US,en;q=0.9');
      embedReq.headers.set('Referer', 'https://google.com/');

      final embedRes = await embedReq.close().timeout(
        const Duration(seconds: 10),
      );
      if (embedRes.statusCode != 200) {
        if (kDebugMode) {
          debugPrint('[TryEmbed] Embed request failed: ${embedRes.statusCode}');
        }
        return results;
      }

      final cookieMap = <String, String>{};
      for (final cookie in embedRes.cookies) {
        cookieMap[cookie.name] = cookie.value;
      }

      final body = await embedRes.transform(utf8.decoder).join();

      String buildCookieHeader() =>
          cookieMap.entries.map((e) => '${e.key}=${e.value}').join('; ');

      // The embed page no longer carries a usable nonce (EMBED_NONCE is
      // empty; the "410 Gone" splash is only an anti-top-level cloak). The
      // live flow is a proof-of-work bootstrap: solve POW_PRE from the
      // page, POST it with the ticket, get the encrypted stream payload.
      final ticket =
          RegExp(
            r'''BOOTSTRAP_TICKET\s*=\s*"([^"]+)"''',
          ).firstMatch(body)?.group(1) ??
          '';
      final powBits =
          int.tryParse(
            RegExp(r'POW_BITS\s*=\s*(\d+)').firstMatch(body)?.group(1) ?? '',
          ) ??
          10;
      final powBody = _extractPowBody(body);
      if (ticket.isEmpty || powBody == null) {
        if (kDebugMode) {
          debugPrint('[TryEmbed] bootstrap ticket/POW_PRE not found');
        }
        return results;
      }
      final solution = _solvePow(powBody, powBits);
      if (solution == null) {
        if (kDebugMode) debugPrint('[TryEmbed] PoW unsolved');
        return results;
      }

      // Browser parity matters here: no Content-Type, empty body.
      final bootReq = await _httpClient.postUrl(
        Uri.parse('$baseUrl/api/bootstrap'),
      );
      bootReq.headers.set('User-Agent', _userAgent);
      bootReq.headers.set('Accept', '*/*');
      bootReq.headers.set('Referer', embedUrl);
      bootReq.headers.set('Origin', baseUrl);
      bootReq.headers.set('Sec-Fetch-Dest', 'empty');
      bootReq.headers.set('Sec-Fetch-Mode', 'cors');
      bootReq.headers.set('Sec-Fetch-Site', 'same-origin');
      bootReq.headers.set('X-TryEmbed-Bootstrap', ticket);
      bootReq.headers.set('X-TryEmbed-Pow', '$solution');
      bootReq.headers.set(
        'X-TryEmbed-Env',
        '{"wd":false,"pl":5,"lg":2,"hc":8}',
      );
      if (cookieMap.isNotEmpty) {
        bootReq.headers.set('Cookie', buildCookieHeader());
      }

      final bootRes = await bootReq.close().timeout(
        const Duration(seconds: 15),
      );
      if (bootRes.statusCode != 200) {
        if (kDebugMode) {
          debugPrint(
            '[TryEmbed] Bootstrap request failed: ${bootRes.statusCode}',
          );
        }
        return results;
      }

      for (final cookie in bootRes.cookies) {
        cookieMap[cookie.name] = cookie.value;
      }

      final bootBody = await bootRes.transform(utf8.decoder).join();
      final payload = jsonDecode(bootBody) as Map<String, dynamic>;
      final data = _decryptBootstrap(payload, ticket);
      if (data == null) {
        if (kDebugMode) debugPrint('[TryEmbed] bootstrap decrypt failed');
        return results;
      }
      final providers = data['providers'] as List? ?? [];

      // Parse global captions/subtitles
      final globalTracks = <TryEmbedTrack>[];
      if (data['captions'] is List) {
        for (final item in data['captions']) {
          if (item is Map<String, dynamic>) {
            final trackUrl =
                item['url']?.toString() ?? item['file']?.toString() ?? '';
            if (trackUrl.isNotEmpty) {
              globalTracks.add(TryEmbedTrack.fromJson(item));
            }
          }
        }
      }

      // Parse intro/outro
      Map<String, dynamic>? intro;
      if (data['intro'] is Map<String, dynamic>) {
        final start = data['intro']['start'];
        final end = data['intro']['end'];
        if (start != null && end != null && (end as num) > (start as num)) {
          intro = {'start': start, 'end': end};
        }
      }

      Map<String, dynamic>? outro;
      if (data['outro'] is Map<String, dynamic>) {
        final start = data['outro']['start'];
        final end = data['outro']['end'];
        if (start != null && end != null && (end as num) > (start as num)) {
          outro = {'start': start, 'end': end};
        }
      }

      final cookieString = buildCookieHeader();

      for (final provider in providers) {
        if (provider is! Map<String, dynamic>) continue;
        final serverName =
            provider['name']?.toString() ??
            provider['id']?.toString() ??
            'Server';
        final qualities = provider['qualities'] as List? ?? [];
        if (qualities.isEmpty) continue;

        String? streamUrl;
        for (final q in qualities) {
          if (q is! Map<String, dynamic>) continue;
          final directUrl = q['directUrl']?.toString();
          final token = q['token']?.toString();
          final fallbackToken = q['fallbackToken']?.toString();

          if (directUrl != null && directUrl.isNotEmpty) {
            streamUrl = directUrl;
            break;
          } else if (token != null && token.isNotEmpty) {
            streamUrl = '$baseUrl/s/$token.m3u8';
            break;
          } else if (fallbackToken != null && fallbackToken.isNotEmpty) {
            streamUrl = '$baseUrl/s/$fallbackToken.m3u8';
            break;
          }
        }

        if (streamUrl != null && streamUrl.isNotEmpty) {
          final tracks = List<TryEmbedTrack>.from(globalTracks);
          if (provider['captions'] is List) {
            for (final item in provider['captions']) {
              if (item is Map<String, dynamic>) {
                final trackUrl =
                    item['url']?.toString() ?? item['file']?.toString() ?? '';
                if (trackUrl.isNotEmpty &&
                    !tracks.any((t) => t.file == trackUrl)) {
                  tracks.add(TryEmbedTrack.fromJson(item));
                }
              }
            }
          }

          results.add(
            TryEmbedResult(
              url: streamUrl,
              serverName: serverName,
              headers: {
                'Referer': embedUrl,
                'Origin': baseUrl,
                'User-Agent': _userAgent,
                if (cookieString.isNotEmpty) 'Cookie': cookieString,
              },
              tracks: tracks,
              intro: intro,
              outro: outro,
              category: cat,
            ),
          );
        }
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[TryEmbed] Extraction error: $e');
      }
    }
    return results;
  }

  // --- PoW bootstrap -------------------------------------------------------
  // POW_PRE(n) is a per-request randomized 32-bit scramble (assign x, mix
  // with <<, >>>, ^, +, Math.imul, then string-concat). The ops vary per
  // page, so evaluate the function body instead of hardcoding one shape.

  String? _extractPowBody(String html) {
    final powIdx = html.indexOf('POW_PRE');
    if (powIdx < 0) return null;
    final fnIdx = html.indexOf('function(n){', powIdx);
    if (fnIdx < 0) return null;
    final start = fnIdx + 'function(n){'.length;
    final end = html.indexOf('}', start);
    if (end < 0) return null;
    return html.substring(start, end);
  }

  int? _solvePow(String fnBody, int bits) {
    for (var counter = 0; counter < 200000; counter++) {
      final pre = _evalPowPre(fnBody, counter);
      if (pre == null) return null;
      final digest = cr.sha256.convert(utf8.encode(pre)).bytes;
      var leading = 0;
      for (final b in digest) {
        if (b == 0) {
          leading += 8;
          continue;
        }
        var v = b;
        while ((v & 0x80) == 0) {
          leading++;
          v <<= 1;
        }
        break;
      }
      if (leading >= bits) return counter;
    }
    return null;
  }

  String? _evalPowPre(String fnBody, int n) {
    try {
      final stmts = fnBody
          .split(';')
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList();
      var x = 0;
      String? result;
      for (final st in stmts) {
        if (st.startsWith('return ')) {
          result = _evalPowReturn(st.substring(7).trim(), x, n);
        } else {
          final eq = st.indexOf('=');
          if (eq < 0) continue;
          x = _evalPowExpr(st.substring(eq + 1).trim(), x, n) & 0xFFFFFFFF;
        }
      }
      return result;
    } catch (_) {
      return null;
    }
  }

  String _evalPowReturn(String expr, int x, int n) {
    final parts = <String>[];
    final cur = StringBuffer();
    var inStr = false;
    var strCh = '';
    for (var i = 0; i < expr.length; i++) {
      final c = expr[i];
      if (inStr) {
        cur.write(c);
        if (c == strCh) inStr = false;
        continue;
      }
      if (c == '"' || c == "'") {
        inStr = true;
        strCh = c;
        cur.write(c);
        continue;
      }
      if (c == '+') {
        parts.add(cur.toString());
        cur.clear();
        continue;
      }
      cur.write(c);
    }
    parts.add(cur.toString());

    final buf = StringBuffer();
    for (final p in parts) {
      final t = p.trim();
      if (t.length >= 2 &&
          ((t.startsWith('"') && t.endsWith('"')) ||
              (t.startsWith("'") && t.endsWith("'")))) {
        buf.write(t.substring(1, t.length - 1));
      } else if (t == 'x') {
        buf.write(x & 0xFFFFFFFF);
      } else if (t == 'n') {
        buf.write(n);
      } else {
        buf.write(_evalPowExpr(t, x, n) & 0xFFFFFFFF);
      }
    }
    return buf.toString();
  }

  static int _applyPowOp(String op, int a, int b) {
    const mask = 0xFFFFFFFF;
    switch (op) {
      case '|':
        return (a | b) & mask;
      case '^':
        return (a ^ b) & mask;
      case '&':
        return (a & b) & mask;
      case '<<':
        return (a << (b & 31)) & mask;
      case '>>':
        final sa = (a & mask) >= 0x80000000
            ? (a & mask) - 0x100000000
            : a & mask;
        return (sa >> (b & 31)) & mask;
      case '>>>':
        return (a & mask) >> (b & 31);
      case '+':
        return (a + b) & mask;
      case '-':
        return (a - b) & mask;
      case '*':
        return (a * b) & mask;
      default:
        throw FormatException('bad op $op');
    }
  }

  static String _substImul(String expr, int x, int n) {
    final re = RegExp(r'Math\.imul\(([^()]*)\)');
    var cur = expr;
    while (true) {
      final m = re.firstMatch(cur);
      if (m == null) break;
      final args = m.group(1)!.split(',');
      if (args.length != 2) break;
      final a = _evalPowExpr(args[0].trim(), x, n);
      final b = _evalPowExpr(args[1].trim(), x, n);
      cur = cur.replaceRange(m.start, m.end, '${(a * b) & 0xFFFFFFFF}');
    }
    return cur;
  }

  static int _evalPowExpr(String expr, int x, int n) {
    final s = _substImul(expr, x, n);
    const mask = 0xFFFFFFFF;
    var pos = 0;

    void skipSpaces() {
      while (pos < s.length && s[pos] == ' ') {
        pos++;
      }
    }

    late int Function(int) parseExpr;

    int parsePrimary() {
      skipSpaces();
      if (pos >= s.length) throw const FormatException('eof');
      final c = s[pos];
      if (c == '(') {
        pos++;
        final v = parseExpr(0);
        skipSpaces();
        if (pos < s.length && s[pos] == ')') pos++;
        return v;
      }
      if (c.compareTo('0') >= 0 && c.compareTo('9') <= 0) {
        final start = pos;
        while (pos < s.length &&
            s[pos].compareTo('0') >= 0 &&
            s[pos].compareTo('9') <= 0) {
          pos++;
        }
        return int.parse(s.substring(start, pos)) & mask;
      }
      final start = pos;
      while (pos < s.length) {
        final ch = s[pos];
        final isAlpha =
            (ch.compareTo('a') >= 0 && ch.compareTo('z') <= 0) ||
            (ch.compareTo('A') >= 0 && ch.compareTo('Z') <= 0) ||
            ch == '_';
        if (!isAlpha) break;
        pos++;
      }
      final name = s.substring(start, pos);
      if (name == 'x') return x & mask;
      if (name == 'n') return n & mask;
      throw FormatException('bad ident $name');
    }

    int parseUnary() {
      skipSpaces();
      if (pos < s.length && s[pos] == '~') {
        pos++;
        return (~parseUnary()) & mask;
      }
      if (pos < s.length && s[pos] == '-') {
        pos++;
        return (-parseUnary()) & mask;
      }
      if (pos < s.length && s[pos] == '+') {
        pos++;
        return parseUnary();
      }
      return parsePrimary();
    }

    parseExpr = (int minPrec) {
      var lhs = parseUnary();
      while (true) {
        skipSpaces();
        if (pos >= s.length) break;
        String? op;
        int prec;
        if (s.startsWith('>>>', pos)) {
          op = '>>>';
          prec = 4;
        } else if (s.startsWith('<<', pos)) {
          op = '<<';
          prec = 4;
        } else if (s.startsWith('>>', pos)) {
          op = '>>';
          prec = 4;
        } else {
          final c = s[pos];
          if (c == '|') {
            op = '|';
            prec = 1;
          } else if (c == '^') {
            op = '^';
            prec = 2;
          } else if (c == '&') {
            op = '&';
            prec = 3;
          } else if (c == '+') {
            op = '+';
            prec = 5;
          } else if (c == '-') {
            op = '-';
            prec = 5;
          } else if (c == '*') {
            op = '*';
            prec = 6;
          } else {
            break;
          }
        }
        if (prec < minPrec) break;
        pos += op.length;
        final rhs = parseExpr(prec + 1);
        lhs = _applyPowOp(op, lhs, rhs);
      }
      return lhs;
    };

    final v = parseExpr(0);
    return v & mask;
  }

  Map<String, dynamic>? _decryptBootstrap(
    Map<String, dynamic> payload,
    String ticket,
  ) {
    try {
      final dataB64 = payload['data']?.toString() ?? '';
      final ivB64 = payload['iv']?.toString() ?? '';
      if (dataB64.isEmpty || ivB64.isEmpty) return null;

      Uint8List decodeB64(String value) {
        final padded = value + '=' * ((4 - value.length % 4) % 4);
        try {
          return base64Url.decode(padded);
        } catch (_) {
          return base64.decode(padded);
        }
      }

      final key = Uint8List.fromList(
        cr.sha256.convert(utf8.encode(ticket)).bytes,
      );
      final iv = decodeB64(ivB64);
      final ct = decodeB64(dataB64);
      final params =
          pc.PaddedBlockCipherParameters<
            pc.ParametersWithIV<pc.KeyParameter>,
            Null
          >(pc.ParametersWithIV(pc.KeyParameter(key), iv.sublist(0, 16)), null);
      final cipher = pc.PaddedBlockCipher('AES/CBC/PKCS7')..init(false, params);
      final plain = utf8.decode(cipher.process(ct));
      final decoded = jsonDecode(plain);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (e) {
      if (kDebugMode) debugPrint('[TryEmbed] bootstrap decrypt error: $e');
      return null;
    }
  }
}
