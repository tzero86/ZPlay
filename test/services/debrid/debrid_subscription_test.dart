import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:zplay/services/debrid/debrid_preflight.dart';
import 'package:zplay/services/debrid/providers/debrid_provider.dart';

void main() {
  final now = DateTime(2026, 12, 19);

  group('debridAccountLapsed', () {
    test('Real-Debrid: a free account behind a working key is lapsed', () {
      expect(debridAccountLapsed('Real-Debrid', {'type': 'free', 'premium': 0}), isTrue);
      expect(debridAccountLapsed('Real-Debrid', {'type': 'premium', 'premium': 86400}), isFalse);
      expect(debridAccountLapsed('Real-Debrid', {'type': 'premium', 'premium': 0}), isTrue);
      expect(debridAccountLapsed('Real-Debrid', {'username': 'x'}), isNull);
    });

    test('TorBox, AllDebrid, Premiumize, Debrid-Link', () {
      expect(debridAccountLapsed('TorBox', {'is_subscribed': false}), isTrue);
      expect(debridAccountLapsed('TorBox', {'plan': 2}), isFalse);
      expect(debridAccountLapsed('AllDebrid', {'isPremium': false}), isTrue);
      expect(debridAccountLapsed('AllDebrid', {'isPremium': true}), isFalse);
      final past = DateTime(2026, 1, 1).millisecondsSinceEpoch ~/ 1000;
      final future = DateTime(2027, 6, 1).millisecondsSinceEpoch ~/ 1000;
      expect(debridAccountLapsed('Premiumize', {'premium_until': past}, now: now), isTrue);
      expect(debridAccountLapsed('Premiumize', {'premium_until': future}, now: now), isFalse);
      expect(debridAccountLapsed('Premiumize', {'premium_until': false}, now: now), isTrue);
      expect(debridAccountLapsed('Debrid-Link', {'accountType': 0}), isTrue);
      expect(debridAccountLapsed('Debrid-Link', {'accountType': 1}), isFalse);
    });
  });

  group('DebridPreflight', () {
    tearDown(() => DebridPreflight.clientFactory = http.Client.new);

    test("Torrentio's access-denied redirect is recognised", () async {
      DebridPreflight.clientFactory = () => MockClient((req) async {
        expect(req.followRedirects, isFalse);
        return http.Response('', 302, headers: {
          'location': 'https://torrentio.strem.fun/videos/failed_access_v3.mp4',
        });
      });
      expect(
        await DebridPreflight.leadsToNoticeClip(
          'https://torrentio.strem.fun/resolve/realdebrid/K/hash/null/0/a.mkv',
        ),
        isTrue,
      );
    });

    test('a redirect to the real file, a 200 and a network error all pass', () async {
      DebridPreflight.clientFactory = () => MockClient((_) async => http.Response(
            '',
            302,
            headers: {'location': 'https://abc.download.real-debrid.com/d/XYZ/a.mkv'},
          ));
      expect(await DebridPreflight.leadsToNoticeClip('https://torrentio.strem.fun/resolve/x'), isFalse);
      DebridPreflight.clientFactory = () => MockClient((_) async => http.Response('', 200));
      expect(await DebridPreflight.leadsToNoticeClip('https://cdn.example/a.mp4'), isFalse);
      DebridPreflight.clientFactory = () => MockClient((_) async => throw Exception('offline'));
      expect(await DebridPreflight.leadsToNoticeClip('https://cdn.example/a.mp4'), isFalse);
    });
  });
}
