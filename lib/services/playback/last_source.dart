// Idea from VyseTV (GPL-3.0, Ayman): lib/data/sources/last_source.dart, rewritten against
// ZPlay's stream models.

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../models/stream/stream_model.dart';

/// The source a title was last watched on, kept so resuming it can skip the
/// source list. Stable identity only: a torrent is its infoHash + file, an HTTP
/// stream is its addon + provider + the labels it came with, never its url
/// (which expires).
class LastSource {
  final String addonName;
  final String? providerId;
  final String? infoHash;
  final int? fileIdx;
  final String? name;
  final String? title;
  final String? quality;

  const LastSource({
    required this.addonName,
    this.providerId,
    this.infoHash,
    this.fileIdx,
    this.name,
    this.title,
    this.quality,
  });

  factory LastSource.fromStream(StreamSource s) {
    final hash = s.infoHash?.trim().toLowerCase();
    return LastSource(
      addonName: s.addonName,
      providerId: s.providerId,
      infoHash: (hash == null || hash.isEmpty) ? null : hash,
      fileIdx: s.fileIdx,
      name: s.name,
      title: s.title,
      quality: s.quality,
    );
  }

  /// What the resume notice calls it: "Torrentio · 1080p".
  String get label => [
    if (addonName.isNotEmpty) addonName,
    if (quality != null && quality!.isNotEmpty) quality!,
  ].join(' · ');

  Map<String, dynamic> toJson() => {
    'addon': addonName,
    'provider': ?providerId,
    'hash': ?infoHash,
    'fileIdx': ?fileIdx,
    'name': ?name,
    'title': ?title,
    'quality': ?quality,
  };

  static LastSource? fromJson(Object? j) {
    if (j is! Map) return null;
    final addon = j['addon'];
    if (addon is! String) return null;
    return LastSource(
      addonName: addon,
      providerId: j['provider'] as String?,
      infoHash: j['hash'] as String?,
      fileIdx: (j['fileIdx'] as num?)?.toInt(),
      name: j['name'] as String?,
      title: j['title'] as String?,
      quality: j['quality'] as String?,
    );
  }

  /// The store key: a film is its id, an episode is id plus season and episode.
  static String keyFor(String id, {int? season, int? episode}) =>
      (season != null && episode != null) ? '$id:$season:$episode' : id;

  /// The stream in [streams] that is this source again, or null.
  ///
  /// A torrent matches on infoHash and file index. Anything else matches on the
  /// same addon (and provider) with the same name and title, since those are
  /// what an addon says about a release; a looser match could resume on a
  /// different quality than the one watched.
  StreamSource? findIn(List<StreamSource> streams) {
    final hash = infoHash;
    if (hash != null) {
      for (final s in streams) {
        if (s.infoHash?.trim().toLowerCase() == hash && s.fileIdx == fileIdx) {
          return s;
        }
      }
      return null;
    }
    for (final s in streams) {
      final h = s.infoHash;
      if (h != null && h.trim().isNotEmpty) continue;
      if (s.addonName == addonName &&
          s.providerId == providerId &&
          s.name == name &&
          s.title == title) {
        return s;
      }
    }
    return null;
  }
}

/// Persists a [LastSource] per title in SharedPreferences, newest kept.
abstract final class LastSourceStore {
  static const _key = 'last_sources_v1';
  static const int maxEntries = 100;

  /// [all] with [source] stored under [key], trimmed to [maxEntries] by age.
  static Map<String, dynamic> insert(
    Map<String, dynamic> all,
    String key,
    LastSource source,
    int nowMs,
  ) {
    final next = Map<String, dynamic>.of(all)
      ..[key] = {...source.toJson(), 'at': nowMs};
    if (next.length > maxEntries) {
      final byAge = next.entries.toList()
        ..sort(
          (a, b) => _at(a.value).compareTo(_at(b.value)),
        );
      for (final e in byAge.take(next.length - maxEntries)) {
        next.remove(e.key);
      }
    }
    return next;
  }

  static int _at(Object? v) => v is Map ? (v['at'] as num?)?.toInt() ?? 0 : 0;

  static Future<Map<String, dynamic>> _read(SharedPreferences prefs) async {
    try {
      final j = json.decode(prefs.getString(_key) ?? '{}');
      return j is Map<String, dynamic> ? j : {};
    } catch (_) {
      return {};
    }
  }

  static Future<void> remember(String key, LastSource source) async {
    final prefs = await SharedPreferences.getInstance();
    final all = insert(
      await _read(prefs),
      key,
      source,
      DateTime.now().millisecondsSinceEpoch,
    );
    await prefs.setString(_key, json.encode(all));
  }

  static Future<LastSource?> lookup(String key) async {
    final prefs = await SharedPreferences.getInstance();
    return LastSource.fromJson((await _read(prefs))[key]);
  }
}
