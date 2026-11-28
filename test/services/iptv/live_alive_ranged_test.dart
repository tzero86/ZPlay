library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zplay/services/iptv/iptv_network.dart';

void main() {
  late HttpServer server;

  setUp(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      // A ranged MPEG-TS slice: the shape a real Xtream portal answers.
      final bytes = List<int>.filled(188 * 100, 0x47);
      request.response.statusCode = HttpStatus.partialContent;
      request.response.headers.contentType = ContentType('video', 'mp2t');
      request.response.headers.add(
        'Content-Range',
        'bytes 0-${bytes.length - 1}/1000000',
      );
      request.response.headers.contentLength = bytes.length;
      request.response.add(bytes);
      await request.response.close();
    });
  });

  tearDown(() async {
    IptvAliveChecker.probeOverride = null;
    await server.close();
  });

  test('a ranged stream with a small Content-Length is alive', () async {
    final url = 'http://${server.address.host}:${server.port}/live.ts';
    final verdicts = <String, bool>{};

    await IptvAliveChecker.launchCheck(
      streams: [MapEntry(url, url)],
      onResult: (id, alive) async => verdicts[id] = alive,
      onProgress: (_) async {},
      onDone: () async {},
    );

    expect(verdicts[url], isTrue);
  });
}
