import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zplay/models/addon/addon.dart';
import 'package:zplay/services/addon/addon_manager.dart';
import 'package:zplay/services/addon/keyless_addons.dart';
import 'package:zplay/services/debrid/debrid_key_health.dart';
import 'package:zplay/widgets/debrid/use_free_torrentio_action.dart';

const _cinemeta = 'https://v3-cinemeta.strem.io';

Map<String, dynamic> _record(String baseUrl, String id, String name) => {
      'baseUrl': baseUrl,
      'manifest': {
        'id': id,
        'name': name,
        'version': '1.0.0',
        'resources': ['stream'],
        'types': ['movie'],
      },
      'enabled': true,
      'enableCatalogs': false,
      'enableSearch': false,
      'enableSubtitles': false,
      'enableStreams': true,
      'adultRating': 'sfw',
    };

AddonManifest _manifestFor(String baseUrl) {
  String id;
  if (baseUrl.contains('torrentio')) {
    id = 'com.stremio.torrentio.addon';
  } else if (baseUrl.contains('publicdomain')) {
    id = 'org.test.publicdomain';
  } else if (baseUrl.contains('archive')) {
    id = 'org.test.archive';
  } else {
    id = 'com.linvo.cinemeta';
  }
  return AddonManifest.fromJson({
    'id': id,
    'name': id,
    'version': '1.0.0',
    'resources': ['stream'],
    'types': ['movie'],
  });
}

InstalledAddon _addon(String baseUrl, {String id = 'x.addon'}) =>
    InstalledAddon.fromJson(_record(baseUrl, id, id));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<String> fetched;
  var offline = false;

  Future<void> boot(List<Map<String, dynamic>> stored) async {
    AddonManager.readStoredForTesting = () async => jsonEncode(stored);
    await AddonManager.instance.reload();
    // An existing install migrates in the background.
    await AddonManager.instance.runKeylessMigration();
  }

  setUp(() {
    fetched = [];
    offline = false;
    AddonManager.manifestFetcherForTesting = (url) async {
      fetched.add(url);
      if (offline) throw Exception('offline');
      return _manifestFor(url);
    };
  });

  tearDown(() {
    AddonManager.readStoredForTesting = null;
    AddonManager.manifestFetcherForTesting = null;
  });

  List<String> hosts() => AddonManager.instance.addons
      .map((a) => Uri.parse(a.baseUrl).host)
      .toList();

  group('migration', () {
    test('a fresh install gets all three, enabled', () async {
      SharedPreferences.setMockInitialValues({});
      await boot([]);
      final addons = AddonManager.instance.addons;
      for (final def in KeylessAddons.defaults) {
        final match = addons.where(def.matches).toList();
        expect(match, hasLength(1), reason: def.key);
        expect(match.single.enabled, isTrue);
      }
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt(KeylessAddons.versionPrefsKey), 1);
    });

    test('an existing install gets only the missing ones, others untouched',
        () async {
      SharedPreferences.setMockInitialValues({});
      await boot([
        _record(_cinemeta, 'com.linvo.cinemeta', 'Cinemeta'),
        _record('https://my.custom.addon', 'my.custom', 'Custom'),
        // Already has a Torrentio (debrid configured): it counts as installed.
        _record(
          'https://torrentio.strem.fun/realdebrid={realdebrid}',
          'com.stremio.torrentio.addon',
          'Torrentio',
        ),
      ]);
      final addons = AddonManager.instance.addons;
      expect(addons.where(KeylessAddons.torrentio.matches), hasLength(1));
      expect(
        addons.singleWhere(KeylessAddons.torrentio.matches).baseUrl,
        contains('realdebrid'),
      );
      expect(addons.where(KeylessAddons.publicDomain.matches), hasLength(1));
      expect(addons.where(KeylessAddons.archiveCinema.matches), hasLength(1));
      expect(hosts(), contains('my.custom.addon'));
      expect(hosts(), contains('v3-cinemeta.strem.io'));
      expect(fetched, hasLength(2), reason: 'only the two missing were fetched');
    });

    test('an addon the user removed is never re-added', () async {
      SharedPreferences.setMockInitialValues({});
      await boot([
        _record(_cinemeta, 'com.linvo.cinemeta', 'Cinemeta'),
      ]);
      expect(
        AddonManager.instance.addons.where(KeylessAddons.archiveCinema.matches),
        hasLength(1),
      );
      final id = AddonManager.instance.addons
          .singleWhere(KeylessAddons.archiveCinema.matches)
          .manifest
          .id;
      await AddonManager.instance.removeAddon(id);
      expect(await KeylessAddons.removedKeys(), {'archivecinema'});

      // A later version of the migration must still respect the removal.
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(KeylessAddons.versionPrefsKey);
      await AddonManager.instance.runKeylessMigration();
      expect(
        AddonManager.instance.addons.where(KeylessAddons.archiveCinema.matches),
        isEmpty,
      );
    });

    test('offline leaves the version unset and retries next launch', () async {
      SharedPreferences.setMockInitialValues({});
      offline = true;
      await boot([_record(_cinemeta, 'com.linvo.cinemeta', 'Cinemeta')]);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt(KeylessAddons.versionPrefsKey), isNull);
      expect(AddonManager.instance.addons.where(KeylessAddons.torrentio.matches),
          isEmpty);

      offline = false;
      await AddonManager.instance.runKeylessMigration();
      expect(AddonManager.instance.addons.where(KeylessAddons.torrentio.matches),
          hasLength(1));
      expect(prefs.getInt(KeylessAddons.versionPrefsKey), 1);
    });

    test('once done it does not run again', () async {
      SharedPreferences.setMockInitialValues({
        KeylessAddons.versionPrefsKey: 1,
      });
      await boot([_record(_cinemeta, 'com.linvo.cinemeta', 'Cinemeta')]);
      expect(fetched, isEmpty);
    });
  });

  group('swap offer', () {
    final placeholder = _addon(
      'https://torrentio.strem.fun/realdebrid={realdebrid}',
      id: 'com.stremio.torrentio.addon',
    );
    final embedded = _addon(
      'https://torrentio.strem.fun/realdebrid=ABCDEF123',
      id: 'com.stremio.torrentio.addon',
    );
    final keyless = _addon(
      KeylessAddons.torrentio.manifestUrl
          .replaceAll('/manifest.json', ''),
      id: 'com.stremio.torrentio.addon',
    );
    final other = _addon('https://example.com', id: 'other');

    bool offer(
      DebridKeyState app,
      List<InstalledAddon> addons, {
      DebridKeyState addonState = DebridKeyState.ok,
    }) => KeylessAddons.shouldOfferSwap(
      appKey: app,
      addons: addons,
      addonKeyState: (_) => addonState,
    );

    test('shown when the app key expired and Torrentio uses a placeholder', () {
      expect(offer(DebridKeyState.expired, [placeholder, other]), isTrue);
    });
    test('shown when an embedded key expired', () {
      expect(
        offer(DebridKeyState.ok, [embedded], addonState: DebridKeyState.expired),
        isTrue,
      );
    });
    test('hidden when the key is fine', () {
      expect(offer(DebridKeyState.ok, [placeholder, embedded]), isFalse);
    });
    test('hidden when Torrentio is already keyless or absent', () {
      expect(offer(DebridKeyState.expired, [keyless, other]), isFalse);
      expect(offer(DebridKeyState.expired, [other]), isFalse);
    });
    test('an expired app key does not matter to an addon with its own good key',
        () {
      expect(offer(DebridKeyState.expired, [embedded]), isFalse);
    });

    test('the swap replaces the debrid Torrentio with the keyless one',
        () async {
      SharedPreferences.setMockInitialValues({
        KeylessAddons.versionPrefsKey: 1,
      });
      await boot([
        _record(_cinemeta, 'com.linvo.cinemeta', 'Cinemeta'),
        _record(
          'https://torrentio.strem.fun/realdebrid={realdebrid}',
          'com.stremio.torrentio.addon',
          'Torrentio',
        ),
      ]);
      final result = await AddonManager.instance.useKeylessTorrentio();
      expect(result, isNotNull);
      final torrentio = AddonManager.instance.addons.where(
        KeylessAddons.torrentio.matches,
      );
      expect(torrentio, hasLength(1));
      expect(torrentio.single.baseUrl, isNot(contains('realdebrid')));
      expect(torrentio.single.enabled, isTrue);
      expect(hosts(), contains('v3-cinemeta.strem.io'));
      expect(await AddonManager.instance.useKeylessTorrentio(), isNull);
    });

    testWidgets('the button only exists when the offer applies', (tester) async {
      DebridKeyHealth.debugReset();
      var swapped = 0;
      Widget host(List<InstalledAddon> addons) => MaterialApp(
        home: Scaffold(
          body: UseFreeTorrentioAction(
            addons: () => addons,
            onSwap: () async => swapped++,
          ),
        ),
      );

      await tester.pumpWidget(host([placeholder]));
      expect(find.text('Use free Torrentio instead'), findsNothing);

      DebridKeyHealth.reportAuthFailure();
      await tester.pumpWidget(host([placeholder]));
      await tester.pump();
      expect(find.text('Use free Torrentio instead'), findsOneWidget);

      await tester.tap(find.text('Use free Torrentio instead'));
      await tester.pump();
      expect(swapped, 1);
      expect(find.text('Use free Torrentio instead'), findsNothing);
      DebridKeyHealth.debugReset();
    });
  });
}
