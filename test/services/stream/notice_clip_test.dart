import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:zplay/models/stream/stream_model.dart';
import 'package:zplay/services/stream/notice_clip.dart';
import 'package:zplay/services/stream/stream_health_checker.dart';

List<int> _mp4(int length) {
  final bytes = List<int>.filled(length, 0);
  bytes.setRange(4, 8, 'ftyp'.codeUnits);
  return bytes;
}

StreamSource _src(String url, {String? title, String addon = 'Some Addon'}) =>
    StreamSource(name: 'x', title: title, url: url, addonName: addon);

void main() {
  group('NoticeClip.totalSize', () {
    test('reads the total from Content-Range', () {
      expect(
        NoticeClip.totalSize(206, {'content-range': 'bytes 0-1023/149660'}),
        149660,
      );
    });

    test('unknown total in Content-Range is null', () {
      expect(NoticeClip.totalSize(206, {'content-range': 'bytes 0-1023/*'}), isNull);
    });

    test('a 200 uses Content-Length', () {
      expect(NoticeClip.totalSize(200, {'content-length': '5000'}), 5000);
    });

    test('a 206 without Content-Range is unknown', () {
      expect(NoticeClip.totalSize(206, {'content-length': '1024'}), isNull);
    });

    test('25 MB is the line', () {
      expect(NoticeClip.isTooSmall(25 * 1024 * 1024 - 1), isTrue);
      expect(NoticeClip.isTooSmall(25 * 1024 * 1024), isFalse);
      expect(NoticeClip.isTooSmall(null), isFalse);
    });
  });

  group('NoticeClip rules', () {
    test('preflight applies to addon http streams only', () {
      expect(NoticeClip.shouldPreflight(_src('https://a/b.mp4')), isTrue);
      expect(NoticeClip.shouldPreflight(_src('https://a/b.mp4', addon: 'ZPlayHTTP')), isFalse);
      expect(NoticeClip.shouldPreflight(_src('magnet:?xt=urn:btih:abc')), isFalse);
      expect(NoticeClip.shouldPreflight(_src('/storage/a.mp4')), isFalse);
      expect(NoticeClip.shouldPreflight(_src('https://a/b.mp4', title: 'Official Trailer')), isFalse);
    });

    test('runtime strings parse', () {
      expect(NoticeClip.parseRuntimeMinutes('148'), 148);
      expect(NoticeClip.parseRuntimeMinutes('148 min'), 148);
      expect(NoticeClip.parseRuntimeMinutes('2h 28m'), 148);
      expect(NoticeClip.parseRuntimeMinutes('2h'), 120);
      expect(NoticeClip.parseRuntimeMinutes(null), isNull);
      expect(NoticeClip.parseRuntimeMinutes('n/a'), isNull);
    });

    bool clip(
      int seconds, {
      bool movie = true,
      bool live = false,
      bool local = false,
      bool trailer = false,
      int? runtime,
    }) => NoticeClip.durationLooksLikeClip(
      duration: Duration(seconds: seconds),
      isMovieOrEpisode: movie,
      isLive: live,
      isLocal: local,
      isTrailer: trailer,
      runtimeMinutes: runtime,
    );

    test('a short movie or episode is a clip', () {
      expect(clip(11), isTrue);
      expect(clip(119, runtime: 95), isTrue);
    });

    test('long enough, unknown or exempt items are not', () {
      expect(clip(120), isFalse);
      expect(clip(0), isFalse);
      expect(clip(11, movie: false), isFalse);
      expect(clip(11, live: true), isFalse);
      expect(clip(11, local: true), isFalse);
      expect(clip(11, trailer: true), isFalse);
      expect(clip(90, runtime: 8), isFalse);
    });
  });

  group('StreamHealthChecker.probe size rule', () {
    tearDown(() => StreamHealthChecker.clientFactory = http.Client.new);

    void serve({required int status, required Map<String, String> headers}) {
      StreamHealthChecker.clientFactory = () => MockClient((req) async {
        expect(req.headers['Range'], startsWith('bytes=0-'));
        return http.Response.bytes(_mp4(1024), status, headers: headers);
      });
    }

    test('a small Content-Range total is a notice clip', () async {
      serve(status: 206, headers: {
        'content-type': 'video/mp4',
        'content-range': 'bytes 0-1023/149660',
      });
      final result = await StreamHealthChecker.probe(_src('https://cdn/v.mp4'));
      expect(result.alive, isFalse);
      expect(result.isNoticeClip, isTrue);
      expect(result.reason, 'notice clip');
      expect(await StreamHealthChecker.isAlive(_src('https://cdn/v.mp4')), isFalse);
    });

    test('a large Content-Range total is alive', () async {
      serve(status: 206, headers: {
        'content-type': 'video/mp4',
        'content-range': 'bytes 0-1023/2000000000',
      });
      final result = await StreamHealthChecker.probe(_src('https://cdn/v.mp4'));
      expect(result.alive, isTrue);
      expect(result.reason, isNull);
    });

    test('a missing size does not block', () async {
      serve(status: 206, headers: {'content-type': 'video/mp4'});
      expect((await StreamHealthChecker.probe(_src('https://cdn/v.mp4'))).alive, isTrue);
    });

    test('a 200 with a small Content-Length is a notice clip', () async {
      serve(status: 200, headers: {
        'content-type': 'video/mp4',
        'content-length': '149660',
      });
      final result = await StreamHealthChecker.probe(_src('https://cdn/v.mp4'));
      expect(result.isNoticeClip, isTrue);
    });

    test('trailers are exempt from the size rule', () async {
      serve(status: 206, headers: {
        'content-type': 'video/mp4',
        'content-range': 'bytes 0-1023/149660',
      });
      final result = await StreamHealthChecker.probe(
        _src('https://cdn/v.mp4', title: 'Official Trailer'),
      );
      expect(result.alive, isTrue);
    });

    test('torrents stay alive without a request', () async {
      StreamHealthChecker.clientFactory = () => MockClient((_) async => throw Exception('no'));
      final torrent = StreamSource(addonName: 'a', infoHash: 'abc');
      expect((await StreamHealthChecker.probe(torrent)).alive, isTrue);
    });
  });
}
