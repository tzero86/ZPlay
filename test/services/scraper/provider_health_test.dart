import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zplay/services/scraper/provider_health.dart';

const String _prefsKey = 'provider_health_v1';

void _fail(String id, {Duration? latency}) {
  ProviderHealth.recordResult(
    id,
    foundStreams: false,
    playable: false,
    latency: latency,
  );
}

void _succeed(String id, {Duration? latency}) {
  ProviderHealth.recordResult(
    id,
    foundStreams: true,
    playable: true,
    latency: latency,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    // Let any scheduled microtask save from a prior test finish before the
    // mock prefs are replaced, so tests cannot leak state into each other.
    await Future<void>.delayed(Duration.zero);
    SharedPreferences.setMockInitialValues({});
    await ProviderHealth.load();
  });

  test('four consecutive failures do not bench, the fifth does', () async {
    var now = DateTime.utc(2026, 1, 15, 12);
    await withClock(Clock(() => now), () async {
      for (var i = 0; i < 4; i++) {
        _fail('cinesrc');
        expect(ProviderHealth.isBenched('cinesrc'), isFalse);
      }
      _fail('cinesrc');
      expect(ProviderHealth.isBenched('cinesrc'), isTrue);
    });
  });

  test('found streams that are not playable count as failures', () async {
    var now = DateTime.utc(2026, 1, 15, 12);
    await withClock(Clock(() => now), () async {
      for (var i = 0; i < 4; i++) {
        ProviderHealth.recordResult(
          'vidfast',
          foundStreams: true,
          playable: false,
        );
        expect(ProviderHealth.isBenched('vidfast'), isFalse);
      }
      // foundStreams false with playable true is still a failure.
      ProviderHealth.recordResult(
        'vidfast',
        foundStreams: false,
        playable: true,
      );
      expect(ProviderHealth.isBenched('vidfast'), isTrue);
    });
  });

  test('a success resets the failure streak', () async {
    var now = DateTime.utc(2026, 1, 15, 12);
    await withClock(Clock(() => now), () async {
      for (var i = 0; i < 4; i++) {
        _fail('movy');
      }
      expect(ProviderHealth.isBenched('movy'), isFalse);

      _succeed('movy');

      for (var i = 0; i < 4; i++) {
        _fail('movy');
        expect(ProviderHealth.isBenched('movy'), isFalse);
      }
      _fail('movy');
      expect(ProviderHealth.isBenched('movy'), isTrue);
    });
  });

  test(
    'bench expires at exactly 24h and failures after expiry re-bench immediately',
    () async {
      final t0 = DateTime.utc(2026, 1, 15, 12);
      var now = t0;
      await withClock(Clock(() => now), () async {
        for (var i = 0; i < 5; i++) {
          _fail('cinesrc');
        }
        expect(ProviderHealth.isBenched('cinesrc'), isTrue);

        now = t0.add(const Duration(hours: 23, minutes: 59));
        expect(ProviderHealth.isBenched('cinesrc'), isTrue);

        now = t0.add(const Duration(hours: 24));
        expect(ProviderHealth.isBenched('cinesrc'), isFalse);

        // The streak is still >= 5, so one failure after expiry re-benches.
        _fail('cinesrc');
        expect(ProviderHealth.isBenched('cinesrc'), isTrue);

        now = t0.add(const Duration(hours: 47, minutes: 59));
        expect(ProviderHealth.isBenched('cinesrc'), isTrue);

        now = t0.add(const Duration(hours: 48));
        expect(ProviderHealth.isBenched('cinesrc'), isFalse);
      });
    },
  );

  test('a success after bench expiry clears the streak', () async {
    final t0 = DateTime.utc(2026, 1, 15, 12);
    var now = t0;
    await withClock(Clock(() => now), () async {
      for (var i = 0; i < 5; i++) {
        _fail('vidnest');
      }
      expect(ProviderHealth.isBenched('vidnest'), isTrue);

      now = t0.add(const Duration(hours: 24));
      expect(ProviderHealth.isBenched('vidnest'), isFalse);

      _succeed('vidnest');
      expect(ProviderHealth.isBenched('vidnest'), isFalse);

      for (var i = 0; i < 4; i++) {
        _fail('vidnest');
        expect(ProviderHealth.isBenched('vidnest'), isFalse);
      }
      _fail('vidnest');
      expect(ProviderHealth.isBenched('vidnest'), isTrue);
    });
  });

  test('clearBench resets the bench and failure streak', () async {
    var now = DateTime.utc(2026, 1, 15, 12);
    await withClock(Clock(() => now), () async {
      for (var i = 0; i < 7; i++) {
        _fail('cinesrc');
      }
      expect(ProviderHealth.isBenched('cinesrc'), isTrue);

      ProviderHealth.clearBench('cinesrc');
      expect(ProviderHealth.isBenched('cinesrc'), isFalse);

      // It takes 5 fresh consecutive failures to bench again.
      for (var i = 0; i < 4; i++) {
        _fail('cinesrc');
        expect(ProviderHealth.isBenched('cinesrc'), isFalse);
      }
      _fail('cinesrc');
      expect(ProviderHealth.isBenched('cinesrc'), isTrue);
    });
  });

  test('forced providers are never benched until forced is turned off', () async {
    final t0 = DateTime.utc(2026, 1, 15, 12);
    var now = t0;
    await withClock(Clock(() => now), () async {
      for (var i = 0; i < 5; i++) {
        _fail('cinesrc');
      }
      expect(ProviderHealth.isBenched('cinesrc'), isTrue);

      ProviderHealth.setForced('cinesrc', true);
      expect(ProviderHealth.isForced('cinesrc'), isTrue);
      expect(ProviderHealth.isBenched('cinesrc'), isFalse);

      for (var i = 0; i < 5; i++) {
        _fail('cinesrc');
      }
      expect(ProviderHealth.isBenched('cinesrc'), isFalse);

      now = t0.add(const Duration(hours: 1));
      ProviderHealth.setForced('cinesrc', false);
      expect(ProviderHealth.isForced('cinesrc'), isFalse);
      expect(ProviderHealth.isBenched('cinesrc'), isTrue);

      now = t0.add(const Duration(hours: 24));
      expect(ProviderHealth.isBenched('cinesrc'), isFalse);
    });
  });

  test(
    'rankedProviders puts benched providers last even with a higher success rate',
    () async {
      var now = DateTime.utc(2026, 1, 15, 12);
      await withClock(Clock(() => now), () async {
        // 10 successes followed by 5 failures: 10/15 success rate, but benched.
        for (var i = 0; i < 10; i++) {
          _succeed('benched');
        }
        for (var i = 0; i < 5; i++) {
          _fail('benched');
        }
        expect(ProviderHealth.isBenched('benched'), isTrue);

        // 2/10 success rate, never 5 failures in a row, so not benched.
        for (var round = 0; round < 2; round++) {
          _succeed('weak');
          for (var i = 0; i < 4; i++) {
            _fail('weak');
          }
        }
        expect(ProviderHealth.isBenched('weak'), isFalse);

        _succeed('good');

        expect(
          ProviderHealth.rankedProviders(['benched', 'weak', 'good']),
          ['good', 'weak', 'benched'],
        );
      });
    },
  );

  test('rankedProviders orders by success rate descending', () async {
    var now = DateTime.utc(2026, 1, 15, 12);
    await withClock(Clock(() => now), () async {
      _succeed('half');
      _fail('half');

      for (var i = 0; i < 3; i++) {
        _succeed('most');
      }
      _fail('most');

      _succeed('all');

      expect(
        ProviderHealth.rankedProviders(['half', 'most', 'all']),
        ['all', 'most', 'half'],
      );
    });
  });

  test(
    'rankedProviders breaks equal success rates by median latency ascending',
    () async {
      var now = DateTime.utc(2026, 1, 15, 12);
      await withClock(Clock(() => now), () async {
        // Even sample count: sorted [100, 500] => median 300ms.
        _succeed('even', latency: const Duration(milliseconds: 500));
        _succeed('even', latency: const Duration(milliseconds: 100));

        // Odd sample count: sorted [100, 200, 900] => median 200ms
        // (the mean would be 400ms, which would sort after 'even').
        _succeed('odd', latency: const Duration(milliseconds: 900));
        _succeed('odd', latency: const Duration(milliseconds: 100));
        _succeed('odd', latency: const Duration(milliseconds: 200));

        expect(
          ProviderHealth.rankedProviders(['even', 'odd']),
          ['odd', 'even'],
        );
      });
    },
  );

  test(
    'rankedProviders sorts providers without latency samples after those with a median',
    () async {
      var now = DateTime.utc(2026, 1, 15, 12);
      await withClock(Clock(() => now), () async {
        _succeed('noLatency');
        _succeed('withLatency', latency: const Duration(seconds: 5));

        expect(
          ProviderHealth.rankedProviders(['noLatency', 'withLatency']),
          ['withLatency', 'noLatency'],
        );
      });
    },
  );

  test('rankedProviders keeps input order on ties', () async {
    var now = DateTime.utc(2026, 1, 15, 12);
    await withClock(Clock(() => now), () async {
      _succeed('a', latency: const Duration(milliseconds: 100));
      _succeed('b', latency: const Duration(milliseconds: 100));
      _succeed('c', latency: const Duration(milliseconds: 100));

      expect(ProviderHealth.rankedProviders(['c', 'a', 'b']), ['c', 'a', 'b']);

      // Also ties with no latency samples at all.
      _succeed('x');
      _succeed('y');
      _succeed('z');
      expect(ProviderHealth.rankedProviders(['z', 'x', 'y']), ['z', 'x', 'y']);
    });
  });

  test(
    'rankedProviders treats untested providers as neutral and keeps exact input ids',
    () async {
      var now = DateTime.utc(2026, 1, 15, 12);
      await withClock(Clock(() => now), () async {
        _succeed('good');
        for (var i = 0; i < 4; i++) {
          _fail('bad');
        }
        // 'neutral' has no history (implemented as 1/2).

        expect(
          ProviderHealth.rankedProviders(['bad', 'neutral', 'good']),
          ['good', 'neutral', 'bad'],
        );

        _succeed('cinesrc', latency: const Duration(milliseconds: 100));
        _succeed('vidfast', latency: const Duration(milliseconds: 300));
        _succeed('vidnest', latency: const Duration(milliseconds: 200));

        expect(
          ProviderHealth.rankedProviders(['CineSrc', 'VIDFAST', 'VidNest']),
          ['CineSrc', 'VidNest', 'VIDFAST'],
        );
      });
    },
  );

  test('rankedProviders benches according to fake time', () async {
    final t0 = DateTime.utc(2026, 1, 15, 12);
    var now = t0;
    await withClock(Clock(() => now), () async {
      for (var i = 0; i < 5; i++) {
        _fail('a'); // benched until t0 + 24h
      }
      for (var i = 0; i < 4; i++) {
        _fail('c'); // 0% but not benched
      }

      // While 'a' is benched it sorts after 'c' despite earlier input order.
      expect(ProviderHealth.rankedProviders(['a', 'c']), ['c', 'a']);

      now = t0.add(const Duration(hours: 23, minutes: 59));
      expect(ProviderHealth.rankedProviders(['a', 'c']), ['c', 'a']);

      // At exactly 24h 'a' is unbenched; both are 0% with no latency, so the
      // caller's input order decides.
      now = t0.add(const Duration(hours: 24));
      expect(ProviderHealth.rankedProviders(['a', 'c']), ['a', 'c']);
    });
  });

  test(
    'save and load persist bench, latency ranking and forced flags, replacing memory',
    () async {
      final t0 = DateTime.utc(2026, 1, 15, 12);
      var now = t0;
      await withClock(Clock(() => now), () async {
        for (var i = 0; i < 5; i++) {
          _fail('CineSrc');
        }
        _succeed('vidfast', latency: const Duration(milliseconds: 100));
        _succeed('movy', latency: const Duration(milliseconds: 500));
        _succeed('vidnest', latency: const Duration(milliseconds: 100));
        _succeed('vidnest', latency: const Duration(milliseconds: 300));
        ProviderHealth.setForced('Gamma', true);

        await ProviderHealth.save();
        final raw = (await SharedPreferences.getInstance()).getString(_prefsKey);
        expect(raw, isNotNull);

        const ids = ['CineSrc', 'movy', 'vidnest', 'vidfast'];
        expect(ProviderHealth.rankedProviders(ids), [
          'vidfast',
          'vidnest',
          'movy',
          'CineSrc',
        ]);
        expect(ProviderHealth.isBenched('cinesrc'), isTrue);
        expect(ProviderHealth.isForced('gamma'), isTrue);

        // Change in-memory state so load() has something to replace.
        for (var i = 0; i < 5; i++) {
          _fail('ghost');
        }
        ProviderHealth.clearBench('CineSrc');
        ProviderHealth.setForced('gamma', false);
        await Future<void>.delayed(Duration.zero);

        expect(ProviderHealth.isBenched('ghost'), isTrue);
        expect(ProviderHealth.isBenched('cinesrc'), isFalse);
        expect(ProviderHealth.isForced('gamma'), isFalse);

        // Restore the saved snapshot, then load: memory must match it.
        SharedPreferences.setMockInitialValues({_prefsKey: raw!});
        await ProviderHealth.load();

        expect(ProviderHealth.isBenched('ghost'), isFalse);
        expect(ProviderHealth.isBenched('cinesrc'), isTrue);
        expect(ProviderHealth.isForced('gamma'), isTrue);
        expect(
          ProviderHealth.rankedProviders(ids),
          ['vidfast', 'vidnest', 'movy', 'CineSrc'],
        );
      });
    },
  );

  test('load ignores corrupt JSON without throwing', () async {
    SharedPreferences.setMockInitialValues({_prefsKey: '{not valid json'});
    await expectLater(ProviderHealth.load(), completes);
    expect(ProviderHealth.isBenched('cinesrc'), isFalse);
    expect(ProviderHealth.isForced('cinesrc'), isFalse);
    expect(ProviderHealth.rankedProviders(['a', 'b']), ['a', 'b']);

    SharedPreferences.setMockInitialValues({
      _prefsKey: jsonEncode({'providers': 'not a map', 'forced': 42}),
    });
    await expectLater(ProviderHealth.load(), completes);
    expect(ProviderHealth.isBenched('cinesrc'), isFalse);
    expect(ProviderHealth.isForced('cinesrc'), isFalse);
    expect(ProviderHealth.rankedProviders(['a', 'b']), ['a', 'b']);

    // Malformed provider entries are skipped while valid ones still load.
    SharedPreferences.setMockInitialValues({
      _prefsKey: jsonEncode({
        'providers': {
          'bad': 'not a map',
          'nullish': null,
          'ok': {
            'recent': [true],
            'latencies': [],
            'streak': 0,
            'lastAt': 1,
          },
        },
        'forced': ['ForcedOne', 7, ''],
      }),
    });
    await expectLater(ProviderHealth.load(), completes);
    expect(ProviderHealth.isForced('forcedone'), isTrue);
    expect(ProviderHealth.isForced('7'), isFalse);
    expect(ProviderHealth.rankedProviders(['new', 'ok']), ['ok', 'new']);
  });

  test(
    'save caps persisted providers at 100, keeping the most recently active',
    () async {
      final base = DateTime.utc(2026, 1, 15, 12);
      var now = base;
      await withClock(Clock(() => now), () async {
        for (var i = 0; i < 150; i++) {
          now = base.add(Duration(seconds: i));
          _succeed('p$i');
        }
        await ProviderHealth.save();
      });

      final raw = (await SharedPreferences.getInstance()).getString(_prefsKey);
      expect(raw, isNotNull);
      final decoded = jsonDecode(raw!) as Map<String, dynamic>;
      final providers = decoded['providers'] as Map<String, dynamic>;

      expect(providers.length, 100);
      final expectedIds = {for (var i = 50; i < 150; i++) 'p$i'};
      expect(providers.keys.toSet(), expectedIds);
    },
  );

  test('provider ids are case-insensitive', () async {
    var now = DateTime.utc(2026, 1, 15, 12);
    await withClock(Clock(() => now), () async {
      for (var i = 0; i < 5; i++) {
        ProviderHealth.recordResult(
          'CineSrc',
          foundStreams: true,
          playable: false,
        );
      }
      expect(ProviderHealth.isBenched('cinesrc'), isTrue);
      expect(ProviderHealth.isBenched('CINESRC'), isTrue);
      expect(ProviderHealth.isBenched(' CineSrc '), isTrue);

      ProviderHealth.setForced('CINESRC', true);
      expect(ProviderHealth.isForced('cinesrc'), isTrue);
      expect(ProviderHealth.isBenched('CineSrc'), isFalse);

      ProviderHealth.setForced(' cinesrc ', false);
      expect(ProviderHealth.isBenched('CINESRC'), isTrue);

      ProviderHealth.clearBench('cInEsRc');
      expect(ProviderHealth.isBenched('cinesrc'), isFalse);

      ProviderHealth.recordResult(
        'CINESRC',
        foundStreams: true,
        playable: true,
      );
      // Recorded against the same normalized entry (1/7), so an untested
      // provider's neutral 1/2 outranks it.
      expect(
        ProviderHealth.rankedProviders(['other', 'CineSrc']),
        ['other', 'CineSrc'],
      );
    });
  });
}
