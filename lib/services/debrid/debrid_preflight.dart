import 'dart:async';

import 'package:http/http.dart' as http;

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

  /// Whether [url] itself is one of those clips.
  static bool isNoticeClip(String url) => _noticeClip.hasMatch(url);
}
