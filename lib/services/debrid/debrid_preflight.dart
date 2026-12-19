import 'dart:async';

import 'package:http/http.dart' as http;

import '../stream/notice_clip.dart';

/// One cheap look at where a debrid stream's link leads, just before it plays.
///
/// An addon that resolves debrid links itself (Torrentio and its forks) does not
/// fail when the key is bad or the subscription has lapsed: it redirects to a
/// short clip of its own that says "Access denied" or similar, which plays
/// perfectly well and so looks like a working stream. Reading the redirect,
/// without following it, tells the two apart. The link is the one about to be
/// played anyway, so this adds nothing to the debrid account a play would not.
abstract final class DebridPreflight {
  /// Paths addons serve their own error clips from.
  static final RegExp _noticeClip = RegExp(
    r'/videos?/[^?#]*(fail|denied|access|expired|premium|limit|error|unavailable|infring|not_?ready|download)[^?#]*\.(mp4|mkv|webm)',
    caseSensitive: false,
  );

  /// Overridden in tests.
  static http.Client Function() clientFactory = http.Client.new;

  /// Whether [url] is (or redirects straight to) an addon's error clip.
  /// False on any doubt: a network error or an unexpected answer never blocks
  /// playback.
  static Future<bool> leadsToNoticeClip(String url) async {
    if (isNoticeClip(url)) return true;
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.scheme.startsWith('http')) return false;
    final client = clientFactory();
    try {
      final request = http.Request('GET', uri)
        ..followRedirects = false
        ..headers['Range'] = 'bytes=0-0';
      final response = await client
          .send(request)
          .timeout(const Duration(seconds: 6));
      unawaited(response.stream.drain<void>().catchError((_) {}));
      if (response.statusCode < 300 || response.statusCode >= 400) return false;
      final location = response.headers['location'];
      if (location == null) return false;
      return isNoticeClip(uri.resolve(location).toString());
    } catch (_) {
      return false;
    } finally {
      client.close();
    }
  }

  /// The pre-play check for any addon http stream: one Range 0-1023 GET that
  /// follows redirects by hand, judged by the notice-clip URL pattern on every
  /// hop and by the size rule on the final answer. Gives up after 6 seconds;
  /// any doubt (error, timeout, unknown size, HLS/DASH) is [PreflightVerdict.ok].
  static Future<PreflightVerdict> check(
    String url, {
    Map<String, String> headers = const <String, String>{},
  }) async {
    if (isNoticeClip(url)) return PreflightVerdict.noticeClip;
    if (NoticeClip.isManifestUrl(url)) return PreflightVerdict.ok;
    final client = clientFactory();
    try {
      return await _follow(client, url, headers).timeout(
        const Duration(seconds: 6),
        onTimeout: () => PreflightVerdict.ok,
      );
    } catch (_) {
      return PreflightVerdict.ok;
    } finally {
      client.close();
    }
  }

  static Future<PreflightVerdict> _follow(
    http.Client client,
    String start,
    Map<String, String> headers,
  ) async {
    var current = Uri.tryParse(start);
    for (var hop = 0; hop <= 5; hop++) {
      if (current == null || !current.scheme.startsWith('http')) {
        return PreflightVerdict.ok;
      }
      final request = http.Request('GET', current)
        ..followRedirects = false
        ..headers.addAll(headers)
        ..headers['Range'] = 'bytes=0-1023';
      final response = await client.send(request);
      unawaited(response.stream.drain<void>().catchError((_) {}));
      final code = response.statusCode;
      if (code >= 300 && code < 400) {
        final location = response.headers['location'];
        if (location == null || location.isEmpty) return PreflightVerdict.ok;
        current = current.resolve(location);
        if (isNoticeClip(current.toString())) return PreflightVerdict.noticeClip;
        if (NoticeClip.isManifestUrl(current.toString())) {
          return PreflightVerdict.ok;
        }
        continue;
      }
      if (code != 200 && code != 206) return PreflightVerdict.ok;
      if (NoticeClip.isManifestContentType(
        response.headers['content-type'] ?? '',
      )) {
        return PreflightVerdict.ok;
      }
      return NoticeClip.isTooSmall(
            NoticeClip.totalSize(code, response.headers),
          )
          ? PreflightVerdict.tooSmall
          : PreflightVerdict.ok;
    }
    return PreflightVerdict.ok;
  }

  /// Whether [url] itself is one of those clips.
  static bool isNoticeClip(String url) => _noticeClip.hasMatch(url);
}

/// What [DebridPreflight.check] found at the end of a stream link.
enum PreflightVerdict {
  /// Nothing wrong, or no way to tell: play it.
  ok,

  /// The link leads to a known error-clip URL.
  noticeClip,

  /// The file behind the link is smaller than any film or episode.
  tooSmall,
}
