import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:zplay/services/debrid/debrid_preflight.dart';

void main() {
  tearDown(() => DebridPreflight.clientFactory = http.Client.new);

  void serve(http.Response Function(http.Request) handler) {
    DebridPreflight.clientFactory = () => MockClient((req) async {
      expect(req.followRedirects, isFalse);
      return handler(req);
    });
  }

  test('a redirect to a known clip path is caught', () async {
    serve((_) => http.Response('', 302, headers: {
      'location': 'https://t.example/videos/failed_access_v3.mp4',
    }));
    expect(await DebridPreflight.check('https://t.example/resolve/x'), PreflightVerdict.noticeClip);
  });

  test('a redirect chain ending in a small file is too small', () async {
    serve((req) {
      if (req.url.host == 'a.example') {
        return http.Response('', 302, headers: {'location': 'https://b.example/f.mp4'});
      }
      return http.Response('x' * 1024, 206, headers: {'content-range': 'bytes 0-1023/1500000'});
    });
    expect(await DebridPreflight.check('https://a.example/x'), PreflightVerdict.tooSmall);
  });

  test('a big file, unknown size, HLS and errors are all allowed', () async {
    serve((_) => http.Response('x' * 1024, 206, headers: {'content-range': 'bytes 0-1023/9000000000'}));
    expect(await DebridPreflight.check('https://a.example/x'), PreflightVerdict.ok);
    serve((_) => http.Response('x', 206));
    expect(await DebridPreflight.check('https://a.example/x'), PreflightVerdict.ok);
    serve((_) => http.Response('#EXTM3U', 200, headers: {
      'content-type': 'application/vnd.apple.mpegurl',
      'content-length': '7',
    }));
    expect(await DebridPreflight.check('https://a.example/x'), PreflightVerdict.ok);
    expect(await DebridPreflight.check('https://a.example/index.m3u8'), PreflightVerdict.ok);
    serve((_) => http.Response('', 500));
    expect(await DebridPreflight.check('https://a.example/x'), PreflightVerdict.ok);
    DebridPreflight.clientFactory = () => MockClient((_) async => throw Exception('offline'));
    expect(await DebridPreflight.check('https://a.example/x'), PreflightVerdict.ok);
  });
}
