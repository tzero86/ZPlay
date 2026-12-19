import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;

import '../../storage/secret_keys.dart';
import '../models/debrid_error.dart';
import '../models/debrid_file.dart';
import '../utils/debrid_failure_mapper.dart';
import '../utils/debrid_media_matcher.dart';
import 'debrid_provider.dart';

class TorBoxService extends DebridProvider {
  @override
  String get name => 'TorBox';

  @override
  String get secretKey => SecretKeys.torboxApiKey;

  @override
  String? accountLabel(Map<String, dynamic>? payload) =>
      (payload?['email'] ?? payload?['username']) as String?;

  @override
  Future<DebridKeyCheck> checkKey(String key) async {
    final trimmed = key.trim();
    if (trimmed.isEmpty) return const DebridKeyCheck.unknown();
    try {
      final res = await http
          .get(
            Uri.parse('https://api.torbox.app/v1/api/user/me'),
            headers: {'Authorization': 'Bearer $trimmed'},
          )
          .timeout(const Duration(seconds: 8));
      if (res.statusCode == 401 || res.statusCode == 403) {
        return const DebridKeyCheck.expired();
      }
      if (res.statusCode >= 200 && res.statusCode < 300) {
        final decoded = json.decode(res.body);
        if (decoded is Map<String, dynamic>) {
          if (decoded['success'] == false) {
            return const DebridKeyCheck.expired();
          }
          if (decoded['success'] == true) {
            final data = decoded['data'];
            if (data is Map<String, dynamic>) {
              return debridAccountLapsed('TorBox', data) == true
                  ? const DebridKeyCheck.expired()
                  : DebridKeyCheck.ok(data);
            }
          }
        }
      }
    } catch (_) {}
    return const DebridKeyCheck.unknown();
  }

  @override
  Future<List<DebridFile>> resolveMagnet(
    String magnet, {
    int? fileIndex,
    String? filename,
    int? season,
    int? episode,
    String? episodeTitle,
  }) async {
    final apiKey = await getKey();
    if (apiKey == null || apiKey.isEmpty) {
      throw DebridResolutionException.account(
        service: 'TorBox',
        message: 'TorBox API Key is missing. Please configure it in Settings.',
      );
    }

    final headers = {'Authorization': 'Bearer $apiKey'};

    // 1. Create Torrent
    final createRes = await http.post(
      Uri.parse('https://api.torbox.app/v1/api/torrents/createtorrent'),
      headers: headers,
      body: {'magnet': magnet},
    );

    final createData = json.decode(createRes.body);
    if (createData['success'] == false) {
      throw classifyHttpFailure(
        service: 'TorBox',
        statusCode: createRes.statusCode,
        body: createRes.body,
      );
    }

    final torrentId = createData['data']['torrent_id'];

    // 2. Poll status
    Map<String, dynamic>? info;
    int attempts = 0;
    while (attempts < 25) {
      final infoRes = await http.get(
        Uri.parse(
          'https://api.torbox.app/v1/api/torrents/mylist?id=$torrentId&bypass_cache=true',
        ),
        headers: headers,
      );
      if (infoRes.statusCode == 200) {
        final mylist = json.decode(infoRes.body)['data'];
        info = mylist is Map ? mylist.cast<String, dynamic>() : null;
        if (info != null) {
          if (info['download_finished'] == true ||
              info['download_state'] == 'cached') {
            break;
          }
          if (info['download_state'] == 'error') {
            throw classifyTorrentStatus(service: 'TorBox', status: 'error');
          }
        }
      }
      await Future.delayed(const Duration(seconds: 3));
      attempts++;
    }

    if (info == null) {
      throw DebridResolutionException.notCached(
        service: 'TorBox',
        message:
            'TorBox did not report back on this torrent, try again shortly.',
        detail:
            'TorBox failed to retrieve torrent info for torrent $torrentId.',
      );
    }

    final List rawFiles = (info['files'] as List?) ?? const [];
    if (rawFiles.isEmpty) {
      throw DebridResolutionException.notCached(
        service: 'TorBox',
        message: 'TorBox has no files for this torrent yet, try again shortly.',
        detail: 'TorBox returned no files for torrent $torrentId.',
      );
    }

    // 3. Pick file
    final picked = DebridMediaMatcher.pickMediaFile<dynamic>(
      rawFiles,
      fileIndex: fileIndex,
      filename: filename,
      season: season,
      episode: episode,
      episodeTitle: episodeTitle,
      name: (f) => (f['name'] as String?) ?? '',
      size: (f) => (f['size'] as num?)?.toInt() ?? 0,
    );

    if (picked == null) {
      throw DebridResolutionException.sourceRejected(
        service: 'TorBox',
        message: 'No file in this torrent matches what you asked for.',
        detail: 'No suitable media file found in TorBox torrent.',
        rememberUnusable: false,
      );
    }

    final permalink =
        'https://api.torbox.app/v1/api/torrents/requestdl?token=$apiKey'
        '&torrent_id=$torrentId&file_id=${picked['id']}&redirect=true';

    return [
      DebridFile(
        filename: (picked['name'] as String?) ?? 'media',
        filesize: (picked['size'] as num?)?.toInt() ?? 0,
        downloadUrl: permalink,
      ),
    ];
  }
}
