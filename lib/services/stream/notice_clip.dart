import '../../models/stream/stream_model.dart';

/// Thrown when a stream turns out to be an addon's error clip, so the player
/// moves on to the next source.
class NoticeClipException implements Exception {
  const NoticeClipException();

  @override
  String toString() => 'Addon sent an error clip instead of the stream';
}

/// Pure rules for spotting the short "error clip" an addon serves in place of a
/// stream when its debrid key is bad or its subscription has lapsed.
///
/// The clip plays fine, so a link check alone calls it alive. Real films and
/// episodes are never this small or this short, which is what gives it away.
abstract final class NoticeClip {
  /// A direct file smaller than this is a clip, not a film.
  static const int minRealFileBytes = 25 * 1024 * 1024;

  /// A movie or episode shorter than this is a clip.
  static const Duration minRealDuration = Duration(seconds: 120);

  /// Metadata runtimes at or below this many minutes are short enough that a
  /// two minute video could be genuine.
  static const int shortRuntimeMinutes = 10;

  /// Reason carried by a failed probe or pre-play check.
  static const String reason = 'notice clip';

  /// Total size of the file behind a response to a `Range: bytes=0-N` request.
  ///
  /// A 206 carries it after the slash of Content-Range ("bytes 0-1023/149660");
  /// a 200 sends the whole file, so Content-Length is the size. Null when the
  /// size is not stated.
  static int? totalSize(int statusCode, Map<String, String> headers) {
    String? header(String name) {
      for (final entry in headers.entries) {
        if (entry.key.toLowerCase() == name) return entry.value;
      }
      return null;
    }

    final range = header('content-range');
    if (range != null) {
      final slash = range.lastIndexOf('/');
      if (slash < 0) return null;
      final total = int.tryParse(range.substring(slash + 1).trim());
      return (total != null && total >= 0) ? total : null;
    }
    if (statusCode == 200) {
      final length = int.tryParse((header('content-length') ?? '').trim());
      return (length != null && length >= 0) ? length : null;
    }
    return null;
  }

  /// Whether a known total size is too small for a film or episode.
  static bool isTooSmall(int? totalBytes) =>
      totalBytes != null && totalBytes < minRealFileBytes;

  /// Whether [url] names an HLS or DASH manifest, which has no file size.
  static bool isManifestUrl(String url) {
    final path = Uri.tryParse(url)?.path.toLowerCase();
    return path != null && (path.endsWith('.m3u8') || path.endsWith('.mpd'));
  }

  /// Whether a response content type is an HLS or DASH manifest.
  static bool isManifestContentType(String contentType) {
    final ct = contentType.toLowerCase();
    return ct.contains('mpegurl') || ct.contains('dash+xml');
  }

  /// Whether [source] says it is a trailer.
  static bool isTrailer(StreamSource source) {
    final hint = source.behaviorHints?['type']?.toString().toLowerCase();
    if (hint == 'trailer') return true;
    final text = '${source.name ?? ''} ${source.title ?? ''}'.toLowerCase();
    return text.contains('trailer');
  }

  /// Whether the pre-play check applies to [source]: an http(s) stream from an
  /// addon. Built-in providers, torrents, local files, live TV and trailers are
  /// left alone.
  static bool shouldPreflight(StreamSource source) {
    final url = (source.url ?? '').trim();
    if (!url.toLowerCase().startsWith('http')) return false;
    if (source.isMagnet) return false;
    if (isTrailer(source)) return false;
    final addon = source.addonName.trim().toLowerCase();
    if (addon == 'zplayhttp' || addon == 'iptv') return false;
    if (source.behaviorHints?['isLive'] == true) return false;
    return true;
  }

  /// Minutes in a metadata runtime such as "148", "148 min" or "2h 28m".
  static int? parseRuntimeMinutes(String? runtime) {
    if (runtime == null) return null;
    final text = runtime.toLowerCase();
    final hours = RegExp(r'(\d+)\s*h').firstMatch(text);
    final minutes = RegExp(r'(\d+)\s*m').firstMatch(text);
    if (hours != null || minutes != null) {
      final total =
          (int.tryParse(hours?.group(1) ?? '') ?? 0) * 60 +
          (int.tryParse(minutes?.group(1) ?? '') ?? 0);
      return total > 0 ? total : null;
    }
    final plain = RegExp(r'\d+').firstMatch(text);
    final value = int.tryParse(plain?.group(0) ?? '');
    return (value != null && value > 0) ? value : null;
  }

  /// Whether a playing item is too short to be the film or episode it claims
  /// to be. [runtimeMinutes] is the metadata runtime, null when unknown.
  static bool durationLooksLikeClip({
    required Duration duration,
    required bool isMovieOrEpisode,
    required bool isLive,
    required bool isLocal,
    required bool isTrailer,
    int? runtimeMinutes,
  }) {
    if (duration <= Duration.zero || duration >= minRealDuration) return false;
    if (!isMovieOrEpisode || isLive || isLocal || isTrailer) return false;
    if (runtimeMinutes != null && runtimeMinutes <= shortRuntimeMinutes) {
      return false;
    }
    return true;
  }
}
