import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zplay/models/stream/stream_model.dart';
import 'package:zplay/services/addon/addon_manager.dart';
import 'package:zplay/services/debrid/debrid_key_health.dart';
import 'package:zplay/services/debrid/debrid_service.dart';
import 'package:zplay/services/debrid/providers/debrid_provider.dart';

import 'package:zplay/services/storage/secret_keys.dart';

Map<String, dynamic> _addonEntry(String baseUrl, String id, String name) =>
    <String, dynamic>{
      'baseUrl': baseUrl,
      'enabled': true,
      'enableCatalogs': false,
      'enableSearch': false,
      'enableStreams': true,
      'enableSubtitles': false,
      'manifest': <String, dynamic>{
        'id': id,
        'name': name,
        'version': '1.0.0',
        'resources': <String>['stream'],
        'types': <String>['movie'],
        'idPrefixes': <String>['tt'],
        'catalogs': <Object>[],
      },
    };

Future<void> _configure({
  Map<String, Object> prefs = const <String, Object>{},
  List<Map<String, dynamic>> addons = const <Map<String, dynamic>>[],
}) async {
  SharedPreferences.setMockInitialValues(<String, Object>{
    ...prefs,
    'installed_addons_v5': jsonEncode(<Object>[
      _addonEntry('builtin:zplay', 'builtin.zplay', 'ZPlay'),
      _addonEntry('builtin:zplayhttp', 'builtin.zplayhttp', 'ZPlayHTTP'),
      ...addons,
    ]),
  });
  await AddonManager.instance.reload();
}

Future<void> _configureApp({
  String service = 'Real-Debrid',
  String? key = 'APPKEY123',
  String keyPref = SecretKeys.realDebridToken,
  List<Map<String, dynamic>> addons = const <Map<String, dynamic>>[],
}) {
  return _configure(
    prefs: <String, Object>{
      'debrid_service': service,
      if (key != null) keyPref: key,
    },
    addons: addons,
  );
}

const String _embeddedAddonUrl =
    'https://torrentio.strem.fun/realdebrid=ADDONKEY123';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late DateTime now;

  setUp(() async {
    now = DateTime(2026, 1, 1, 12);
    DebridKeyHealth.debugReset();
    DebridService.isDebridReady.value = false;
    DebridKeyHealth.debugSetClock(() => now);
    SharedPreferences.setMockInitialValues(<String, Object>{
      'installed_addons_v5': jsonEncode(<Object>[
        _addonEntry('builtin:zplay', 'builtin.zplay', 'ZPlay'),
        _addonEntry('builtin:zplayhttp', 'builtin.zplayhttp', 'ZPlayHTTP'),
      ]),
    });
    await AddonManager.instance.reload();
  });

  tearDown(() {
    DebridKeyHealth.debugSetVerifier(null);
    DebridKeyHealth.debugSetClock(null);
    DebridService.isDebridReady.value = false;
    DebridKeyHealth.debugReset();
  });

  group('addon URL key extraction', () {
    test('extracts path style keys for every provider alias', () {
      final cases = <String, ({String alias, String key})>{
        'https://torrentio.strem.fun/realdebrid=RDKEY': (
          alias: 'realdebrid',
          key: 'RDKEY',
        ),
        'https://torrentio.strem.fun/torbox=TBKEY/manifest.json': (
          alias: 'torbox',
          key: 'TBKEY',
        ),
        'https://torrentio.strem.fun/alldebrid=ADKEY/manifest.json': (
          alias: 'alldebrid',
          key: 'ADKEY',
        ),
        'https://torrentio.strem.fun/premiumize=PMKEY': (
          alias: 'premiumize',
          key: 'PMKEY',
        ),
        'https://torrentio.strem.fun/debridlink=DLKEY/manifest.json': (
          alias: 'debridlink',
          key: 'DLKEY',
        ),
        'https://torrentio.strem.fun/debrid=GENKEY': (
          alias: 'debrid',
          key: 'GENKEY',
        ),
        'https://torrentio.strem.fun/RealDebrid=UPPERKEY': (
          alias: 'realdebrid',
          key: 'UPPERKEY',
        ),
      };
      cases.forEach((url, expected) {
        expect(
          DebridKeyHealth.debugExtractAddonKey(url),
          expected,
          reason: url,
        );
      });
    });

    test('extracts pipe-separated Torrentio option style keys', () {
      expect(
        DebridKeyHealth.debugExtractAddonKey(
          'https://torrentio.strem.fun/realdebrid=RDKEY|sort=seeders|providers=yts',
        ),
        (alias: 'realdebrid', key: 'RDKEY'),
      );
      expect(
        DebridKeyHealth.debugExtractAddonKey(
          'https://torrentio.strem.fun/providers=yts|torbox=TBKEY',
        ),
        (alias: 'torbox', key: 'TBKEY'),
      );
      expect(
        DebridKeyHealth.debugExtractAddonKey(
          'https://torrentio.strem.fun/providers=yts%7Calldebrid=ADKEY',
        ),
        (alias: 'alldebrid', key: 'ADKEY'),
      );
    });

    test('extracts query parameter keys', () {
      expect(
        DebridKeyHealth.debugExtractAddonKey(
          'https://torrentio.strem.fun/configure?realdebrid=RDKEY&sort=seeders',
        ),
        (alias: 'realdebrid', key: 'RDKEY'),
      );
      expect(
        DebridKeyHealth.debugExtractAddonKey(
          'https://torrentio.strem.fun/configure?sort=seeders&providers=yts',
        ),
        isNull,
      );
    });

    test('key stops at delimiters', () {
      expect(
        DebridKeyHealth.debugExtractAddonKey(
          'https://torrentio.strem.fun/realdebrid=KEY?sort=x',
        ),
        (alias: 'realdebrid', key: 'KEY'),
      );
      expect(
        DebridKeyHealth.debugExtractAddonKey(
          'https://torrentio.strem.fun/realdebrid=KEY#frag',
        ),
        (alias: 'realdebrid', key: 'KEY'),
      );
      expect(
        DebridKeyHealth.debugExtractAddonKey(
          'https://torrentio.strem.fun/realdebrid=KEY sort=seeders',
        ),
        (alias: 'realdebrid', key: 'KEY'),
      );
    });

    test('ignores missing keys and placeholder values', () {
      expect(
        DebridKeyHealth.debugExtractAddonKey('https://torrentio.strem.fun/'),
        isNull,
      );
      expect(
        DebridKeyHealth.debugExtractAddonKey(
          'https://torrentio.strem.fun/configure?sort=seeders&providers=yts',
        ),
        isNull,
      );
      expect(
        DebridKeyHealth.debugExtractAddonKey(
          'https://torrentio.strem.fun/realdebrid={realdebrid}',
        ),
        isNull,
      );
      expect(
        DebridKeyHealth.debugExtractAddonKey(
          'https://torrentio.strem.fun/configure?realdebrid={realdebrid}',
        ),
        isNull,
      );
      expect(
        DebridKeyHealth.debugExtractAddonKey(
          'https://torrentio.strem.fun/realdebrid=%7Brealdebrid%7D',
        ),
        isNull,
      );
    });

    test('addonKeyState returns none for no-key and placeholder URLs', () {
      expect(
        DebridKeyHealth.addonKeyState('https://torrentio.strem.fun/'),
        DebridKeyState.none,
      );
      expect(
        DebridKeyHealth.addonKeyState(
          'https://torrentio.strem.fun/realdebrid={realdebrid}',
        ),
        DebridKeyState.none,
      );
      expect(
        DebridKeyHealth.addonKeyState(
          'https://torrentio.strem.fun/realdebrid=SOMEKEY',
        ),
        DebridKeyState.unknown,
      );
    });
  });

  group('app key state transitions', () {
    test('no selected service, unknown provider or blank key => none', () async {
      var calls = 0;
      DebridKeyHealth.debugSetVerifier((_, __) async {
        calls++;
        return const DebridKeyCheck.ok(<String, dynamic>{'username': 'u'});
      });

      await _configureApp(service: 'None');
      await DebridKeyHealth.refresh(force: true);
      expect(DebridKeyHealth.appKey.value, DebridKeyState.none);

      await _configureApp(service: 'UnknownProvider');
      await DebridKeyHealth.refresh(force: true);
      expect(DebridKeyHealth.appKey.value, DebridKeyState.none);

      await _configureApp(key: null);
      await DebridKeyHealth.refresh(force: true);
      expect(DebridKeyHealth.appKey.value, DebridKeyState.none);

      await _configureApp(key: '   ');
      await DebridKeyHealth.refresh(force: true);
      expect(DebridKeyHealth.appKey.value, DebridKeyState.none);

      expect(calls, 0);
    });

    test('ok, expired and unknown transition correctly', () async {
      await _configureApp(service: 'TorBox', key: 'TBKEY', keyPref: SecretKeys.torboxApiKey);

      String? seenProvider;
      String? seenKey;
      DebridKeyHealth.debugSetVerifier((provider, key) async {
        seenProvider = provider;
        seenKey = key;
        return const DebridKeyCheck.ok(<String, dynamic>{'email': 'a@b.c'});
      });
      await DebridKeyHealth.refresh(force: true);
      expect(DebridKeyHealth.appKey.value, DebridKeyState.ok);
      expect(seenProvider, 'TorBox');
      expect(seenKey, 'TBKEY');

      DebridKeyHealth.debugSetVerifier(
        (_, __) async => const DebridKeyCheck.unknown(),
      );
      await DebridKeyHealth.refresh(force: true);
      expect(DebridKeyHealth.appKey.value, DebridKeyState.unknown);

      DebridKeyHealth.debugSetVerifier(
        (_, __) async => const DebridKeyCheck.expired(),
      );
      await DebridKeyHealth.refresh(force: true);
      expect(DebridKeyHealth.appKey.value, DebridKeyState.expired);

      DebridKeyHealth.debugSetVerifier(
        (_, __) async => const DebridKeyCheck.unknown(),
      );
      await DebridKeyHealth.refresh(force: true);
      expect(
        DebridKeyHealth.appKey.value,
        DebridKeyState.expired,
        reason: 'offline/unknown must not forget an expired key',
      );
    });

    test('a throwing verifier counts as unknown', () async {
      await _configureApp();
      DebridKeyHealth.debugSetVerifier(
        (_, __) async => const DebridKeyCheck.ok(<String, dynamic>{}),
      );
      await DebridKeyHealth.refresh(force: true);
      expect(DebridKeyHealth.appKey.value, DebridKeyState.ok);

      DebridKeyHealth.debugSetVerifier(
        (_, __) async => throw StateError('network down'),
      );
      await DebridKeyHealth.refresh(force: true);
      expect(DebridKeyHealth.appKey.value, DebridKeyState.unknown);
    });
  });

  group('refresh throttle', () {
    test('runs at most once per 6 hours unless forced', () async {
      await _configureApp();
      var calls = 0;
      DebridKeyHealth.debugSetVerifier((_, __) async {
        calls++;
        return const DebridKeyCheck.ok(<String, dynamic>{'username': 'u'});
      });

      await DebridKeyHealth.refresh(force: true);
      expect(calls, 1);

      now = now.add(const Duration(hours: 1));
      await DebridKeyHealth.refresh();
      expect(calls, 1);

      now = now.add(const Duration(hours: 4, minutes: 59));
      await DebridKeyHealth.refresh();
      expect(calls, 1);

      await DebridKeyHealth.refresh(force: true);
      expect(calls, 2);

      now = now.add(const Duration(hours: 7));
      await DebridKeyHealth.refresh();
      expect(calls, 3);
    });

    test('loads persisted state even when throttled', () async {
      await _configureApp();
      DebridKeyHealth.debugSetVerifier(
        (_, __) async => const DebridKeyCheck.expired(),
      );
      await DebridKeyHealth.refresh(force: true);
      expect(DebridKeyHealth.appKey.value, DebridKeyState.expired);

      DebridKeyHealth.debugReset();
      DebridKeyHealth.debugSetClock(() => now);
      var calls = 0;
      DebridKeyHealth.debugSetVerifier((_, __) async {
        calls++;
        return const DebridKeyCheck.ok(<String, dynamic>{});
      });

      now = now.add(const Duration(hours: 1));
      await DebridKeyHealth.refresh();
      expect(calls, 0);
      expect(DebridKeyHealth.appKey.value, DebridKeyState.expired);
    });
  });

  group('streamUsable', () {
    test('direct non-debrid HTTP stream is usable even with expired app key', () async {
      await _configureApp();
      DebridKeyHealth.reportAuthFailure();
      expect(DebridKeyHealth.appKey.value, DebridKeyState.expired);

      final stream = StreamSource(
        addonName: 'ZPlayHTTP',
        url: 'https://cdn.example.test/movie.mp4',
      );
      expect(DebridKeyHealth.streamUsable(stream), isTrue);
    });

    test('debrid title/name tags mark a stream debrid-dependent', () async {
      await _configure(
        prefs: <String, Object>{'debrid_service': 'None'},
        addons: <Map<String, dynamic>>[
          _addonEntry(_embeddedAddonUrl, 'com.stremio.torrentio', 'Torrentio'),
        ],
      );
      DebridKeyHealth.debugSetVerifier(
        (_, __) async => const DebridKeyCheck.expired(),
      );
      await DebridKeyHealth.refresh(force: true);
      expect(
        DebridKeyHealth.streamUsable(
          StreamSource(
            addonName: 'Torrentio',
            name: 'Movie 1080p',
            title: 'Movie [RD download]',
            url: 'https://torrentio.strem.fun/resolve/abc',
          ),
        ),
        isFalse,
      );
      expect(
        DebridKeyHealth.streamUsable(
          StreamSource(
            addonName: 'Torrentio',
            name: 'Movie [TB]',
            url: 'https://torrentio.strem.fun/resolve/def',
          ),
        ),
        isFalse,
      );
    });

    test('debrid stream with embedded addon key follows that key state', () async {
      await _configure(
        prefs: <String, Object>{'debrid_service': 'None'},
        addons: <Map<String, dynamic>>[
          _addonEntry(
            _embeddedAddonUrl,
            'com.stremio.torrentio',
            'Torrentio',
          ),
        ],
      );
      final stream = StreamSource(
        addonName: 'Torrentio',
        name: 'Torrentio [RD+]',
        title: 'Movie 1080p',
        url: 'https://real-debrid.com/d/abc',
      );

      DebridKeyHealth.debugSetVerifier((provider, key) async {
        expect(provider, 'Real-Debrid');
        expect(key, 'ADDONKEY123');
        return const DebridKeyCheck.expired();
      });
      await DebridKeyHealth.refresh(force: true);
      expect(
        DebridKeyHealth.addonKeyState(_embeddedAddonUrl),
        DebridKeyState.expired,
      );
      expect(DebridKeyHealth.streamUsable(stream), isFalse);

      DebridKeyHealth.debugSetVerifier(
        (_, __) async => const DebridKeyCheck.ok(<String, dynamic>{'username': 'u'}),
      );
      await DebridKeyHealth.refresh(force: true);
      expect(
        DebridKeyHealth.addonKeyState(_embeddedAddonUrl),
        DebridKeyState.ok,
      );
      expect(DebridKeyHealth.streamUsable(stream), isTrue);
    });

    test('placeholder addon and unmatched addon use app key state', () async {
      const placeholderUrl =
          'https://torrentio.strem.fun/realdebrid={realdebrid}';
      await _configureApp(
        addons: <Map<String, dynamic>>[
          _addonEntry(placeholderUrl, 'com.stremio.torrentio', 'Torrentio'),
        ],
      );
      final placeholderStream = StreamSource(
        addonName: 'Torrentio',
        name: 'Torrentio [RD+]',
        url: 'https://real-debrid.com/d/abc',
      );
      final unmatchedStream = StreamSource(
        addonName: 'SomeOtherAddon',
        name: 'Other [RD+]',
        url: 'https://real-debrid.com/d/def',
      );

      DebridKeyHealth.debugSetVerifier(
        (_, __) async => const DebridKeyCheck.expired(),
      );
      await DebridKeyHealth.refresh(force: true);
      expect(DebridKeyHealth.appKey.value, DebridKeyState.expired);
      expect(DebridKeyHealth.streamUsable(placeholderStream), isFalse);
      expect(DebridKeyHealth.streamUsable(unmatchedStream), isFalse);

      DebridKeyHealth.debugSetVerifier(
        (_, __) async => const DebridKeyCheck.ok(<String, dynamic>{'username': 'u'}),
      );
      await DebridKeyHealth.refresh(force: true);
      expect(DebridKeyHealth.appKey.value, DebridKeyState.ok);
      expect(DebridKeyHealth.streamUsable(placeholderStream), isTrue);
      expect(DebridKeyHealth.streamUsable(unmatchedStream), isTrue);
    });

    test('app-resolved magnet requires app key when debridReady is true', () async {
      await _configureApp();
      final magnet = StreamSource(
        addonName: 'Torrentio',
        infoHash: 'ABC123',
        title: 'Movie',
      );
      DebridService.isDebridReady.value = true;
      DebridKeyHealth.debugSetVerifier(
        (_, __) async => const DebridKeyCheck.expired(),
      );
      await DebridKeyHealth.refresh(force: true);
      expect(DebridKeyHealth.appKey.value, DebridKeyState.expired);
      expect(DebridKeyHealth.streamUsable(magnet), isFalse);

      DebridService.isDebridReady.value = false;
      expect(DebridKeyHealth.streamUsable(magnet), isTrue);
    });

    test('unknown, none and ok states keep debrid streams usable', () async {
      final stream = StreamSource(
        addonName: 'ZPlayHTTP',
        name: 'Torrentio [RD+]',
        url: 'https://real-debrid.com/d/abc',
      );

      await _configureApp(service: 'None');
      await DebridKeyHealth.refresh(force: true);
      expect(DebridKeyHealth.appKey.value, DebridKeyState.none);
      expect(DebridKeyHealth.streamUsable(stream), isTrue);

      await _configureApp();
      DebridKeyHealth.debugSetVerifier(
        (_, __) async => const DebridKeyCheck.unknown(),
      );
      await DebridKeyHealth.refresh(force: true);
      expect(DebridKeyHealth.appKey.value, DebridKeyState.unknown);
      expect(DebridKeyHealth.streamUsable(stream), isTrue);

      DebridKeyHealth.debugSetVerifier(
        (_, __) async => const DebridKeyCheck.ok(<String, dynamic>{'username': 'u'}),
      );
      await DebridKeyHealth.refresh(force: true);
      expect(DebridKeyHealth.appKey.value, DebridKeyState.ok);
      expect(DebridKeyHealth.streamUsable(stream), isTrue);
    });

    test('matches addon by providerId when addonName differs', () async {
      const addonUrl = 'https://torrentio.strem.fun/torbox=TBKEY';
      await _configure(
        prefs: <String, Object>{'debrid_service': 'None'},
        addons: <Map<String, dynamic>>[
          _addonEntry(addonUrl, 'com.stremio.torrentio', 'Torrentio'),
        ],
      );
      DebridKeyHealth.reportAuthFailure(addonBaseUrl: addonUrl);
      final stream = StreamSource(
        addonName: 'Display Name Only',
        providerId: 'com.stremio.torrentio',
        name: 'Torrentio [TB+]',
        url: 'https://torbox.app/d/abc',
      );
      expect(DebridKeyHealth.streamUsable(stream), isFalse);
    });
  });

  group('persistence', () {
    test('persists expired state hashed, survives offline, stores no raw keys', () async {
      const appKey = 'SECRETAPPKEY';
      const addonKey = 'SECRETADDONKEY';
      const addonUrl = 'https://torrentio.strem.fun/realdebrid=$addonKey';
      await _configureApp(
        key: appKey,
        addons: <Map<String, dynamic>>[
          _addonEntry(addonUrl, 'com.stremio.torrentio', 'Torrentio'),
        ],
      );

      DebridKeyHealth.debugSetVerifier(
        (_, __) async => const DebridKeyCheck.expired(),
      );
      await DebridKeyHealth.refresh(force: true);
      expect(DebridKeyHealth.appKey.value, DebridKeyState.expired);
      expect(DebridKeyHealth.addonKeyState(addonUrl), DebridKeyState.expired);

      DebridKeyHealth.debugReset();
      DebridKeyHealth.debugSetVerifier(
        (_, __) async => const DebridKeyCheck.unknown(),
      );
      await DebridKeyHealth.refresh(force: true);
      expect(
        DebridKeyHealth.appKey.value,
        DebridKeyState.expired,
        reason: 'offline refresh preserves persisted expired app key',
      );
      expect(
        DebridKeyHealth.addonKeyState(addonUrl),
        DebridKeyState.expired,
        reason: 'offline refresh preserves persisted expired addon key',
      );

      final prefs = await SharedPreferences.getInstance();
      final appState = prefs.getString('debrid_key_health_app_state');
      final addonStates = prefs.getString('debrid_key_health_addon_states');
      final lastRefresh = prefs.getInt('debrid_key_health_last_refresh_v2');
      expect(appState, 'expired');
      expect(lastRefresh, isNotNull);
      expect(addonStates, isNotNull);

      final decoded = jsonDecode(addonStates!) as Map<String, dynamic>;
      final hash = sha256.convert(utf8.encode(addonUrl)).toString();
      expect(decoded[hash], 'expired');

      for (final value in <String>[
        appState!,
        addonStates,
        '$lastRefresh',
      ]) {
        expect(value, isNot(contains(appKey)));
        expect(value, isNot(contains(addonKey)));
        expect(value, isNot(contains('torrentio')));
      }
    });
  });

  group('reportAuthFailure', () {
    test('null marks app key expired synchronously and persists', () async {
      await _configureApp();
      var notifications = 0;
      void listener() => notifications++;
      DebridKeyHealth.appKey.addListener(listener);
      addTearDown(() => DebridKeyHealth.appKey.removeListener(listener));

      expect(DebridKeyHealth.appKey.value, DebridKeyState.unknown);
      DebridKeyHealth.reportAuthFailure();
      expect(DebridKeyHealth.appKey.value, DebridKeyState.expired);
      expect(notifications, 1);

      await pumpEventQueue();
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('debrid_key_health_app_state'), 'expired');
    });

    test('addonBaseUrl with embedded key marks addon expired and blocks it', () async {
      await _configure(
        prefs: <String, Object>{'debrid_service': 'None'},
        addons: <Map<String, dynamic>>[
          _addonEntry(_embeddedAddonUrl, 'com.stremio.torrentio', 'Torrentio'),
        ],
      );
      final stream = StreamSource(
        addonName: 'Torrentio',
        name: 'Torrentio [RD+]',
        url: 'https://real-debrid.com/d/abc',
      );
      expect(DebridKeyHealth.streamUsable(stream), isTrue);

      DebridKeyHealth.reportAuthFailure(addonBaseUrl: _embeddedAddonUrl);
      expect(
        DebridKeyHealth.addonKeyState(_embeddedAddonUrl),
        DebridKeyState.expired,
      );
      expect(DebridKeyHealth.appKey.value, DebridKeyState.unknown);
      expect(DebridKeyHealth.streamUsable(stream), isFalse);
    });

    test('placeholder addonBaseUrl marks app key expired', () async {
      const placeholderUrl =
          'https://torrentio.strem.fun/realdebrid={realdebrid}';
      await _configureApp(
        addons: <Map<String, dynamic>>[
          _addonEntry(placeholderUrl, 'com.stremio.torrentio', 'Torrentio'),
        ],
      );
      DebridKeyHealth.reportAuthFailure(addonBaseUrl: placeholderUrl);
      expect(DebridKeyHealth.appKey.value, DebridKeyState.expired);
    });

    test('addonBaseUrl without key or placeholder is a no-op', () async {
      await _configureApp();
      DebridKeyHealth.reportAuthFailure(
        addonBaseUrl: 'https://plain.example.test/configure?sort=seeders',
      );
      expect(DebridKeyHealth.appKey.value, DebridKeyState.unknown);
      expect(
        DebridKeyHealth.addonKeyState(
          'https://plain.example.test/configure?sort=seeders',
        ),
        DebridKeyState.none,
      );
    });
  });
}
