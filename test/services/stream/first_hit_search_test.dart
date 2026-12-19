import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zplay/models/stream/stream_model.dart';
import 'package:zplay/services/debrid/debrid_key_health.dart';
import 'package:zplay/services/debrid/debrid_service.dart';
import 'package:zplay/services/playback/last_source.dart';
import 'package:zplay/services/scraper/provider_health.dart';
import 'package:zplay/services/stream/first_hit_search.dart';

StreamSource _src(
  String? url, {
  String? providerId,
  String addonName = 'TestAddon',
  String? name,
  String? title,
  String? infoHash,
  int? fileIdx,
  String? externalUrl,
}) {
  return StreamSource(
    url: url,
    infoHash: infoHash,
    fileIdx: fileIdx,
    externalUrl: externalUrl,
    name: name,
    title: title,
    addonName: addonName,
    providerId: providerId,
  );
}

Future<void> _pump() => Future<void>.delayed(Duration.zero);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await _pump();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await ProviderHealth.load();
    DebridKeyHealth.debugReset();
    DebridService.isDebridReady.value = false;
  });

  tearDown(() async {
    await _pump();
    DebridKeyHealth.debugReset();
    DebridKeyHealth.debugSetVerifier(null);
    DebridKeyHealth.debugSetClock(null);
    DebridService.isDebridReady.value = false;
  });

  test('first passing direct link wins after dead ones are probed', () async {
    final dead = _src('https://h/dead.mp4', providerId: 'p1');
    final alive = _src('https://h/alive.mp4', providerId: 'p2');
    final probed = <String>[];

    final search = FirstHitSearch(
      probe: (s) async {
        probed.add(s.url!);
        return s.url == alive.url;
      },
      budget: const Duration(seconds: 2),
    );
    final hit = await search.start(Stream.fromIterable(<StreamSource>[dead, alive]));

    expect(hit, isNotNull);
    expect(hit!.source.url, alive.url);
    expect(probed, containsAll(<String>[dead.url!, alive.url!]));
    search.dispose();
  });

  test('debrid streams are dropped while the key is expired', () async {
    DebridKeyHealth.reportAuthFailure();
    final debrid = _src(
      'https://real-debrid.com/d/abc',
      providerId: 'deb',
      name: '[RD+] 1080p',
    );
    final direct = _src('https://h/direct.mp4', providerId: 'dir');
    final probed = <String>[];
    final allEvents = <List<StreamSource>>[];

    final search = FirstHitSearch(
      probe: (s) async {
        probed.add(s.url!);
        return s.url == direct.url;
      },
      budget: const Duration(seconds: 2),
    );
    final sub = search.all.listen(allEvents.add);
    final hit = await search.start(Stream.fromIterable(<StreamSource>[debrid, direct]));
    await _pump();

    expect(hit?.source.url, direct.url);
    expect(probed, <String>[direct.url!]);
    expect(allEvents.last.map((s) => s.url), <String?>[direct.url]);
    await sub.cancel();
    search.dispose();
  });

  test('sources from a benched provider are skipped', () async {
    for (var i = 0; i < 5; i++) {
      ProviderHealth.recordResult('benched', foundStreams: true, playable: false);
    }
    expect(ProviderHealth.isBenched('benched'), isTrue);

    final benched = _src('https://h/benched.mp4', providerId: 'benched');
    final good = _src('https://h/good.mp4', providerId: 'good');
    final probed = <String>[];
    final allEvents = <List<StreamSource>>[];

    final search = FirstHitSearch(
      probe: (s) async {
        probed.add(s.url!);
        return true;
      },
      budget: const Duration(seconds: 2),
    );
    final sub = search.all.listen(allEvents.add);
    final hit = await search.start(Stream.fromIterable(<StreamSource>[benched, good]));
    await _pump();

    expect(hit?.source.url, good.url);
    expect(probed, <String>[good.url!]);
    expect(allEvents.last.map((s) => s.url), <String?>[good.url]);
    await sub.cancel();
    search.dispose();
  });

  test('at most 3 candidates per provider are probed, all stay in all', () async {
    final sources = <StreamSource>[
      for (var i = 0; i < 5; i++) _src('https://h/$i.mp4', providerId: 'cap'),
    ];
    final probed = <String>[];
    final allEvents = <List<StreamSource>>[];

    final search = FirstHitSearch(
      probe: (s) async {
        probed.add(s.url!);
        return false;
      },
      budget: const Duration(seconds: 2),
    );
    final sub = search.all.listen(allEvents.add);
    final hit = await search.start(Stream.fromIterable(sources));
    await _pump();

    expect(hit, isNull);
    expect(probed, <String>['https://h/0.mp4', 'https://h/1.mp4', 'https://h/2.mp4']);
    expect(allEvents.last.length, 5);
    await sub.cancel();
    search.dispose();
  });

  test('never probes more than maxConcurrentProbes at once', () async {
    final sources = <StreamSource>[
      for (var i = 0; i < 10; i++) _src('https://h/c$i.mp4', providerId: 'p$i'),
    ];
    var active = 0;
    var maxActive = 0;
    var calls = 0;

    final search = FirstHitSearch(
      probe: (s) async {
        calls++;
        active++;
        if (active > maxActive) maxActive = active;
        await Future<void>.delayed(const Duration(milliseconds: 15));
        active--;
        return false;
      },
      budget: const Duration(seconds: 3),
    );
    final hit = await search.start(Stream.fromIterable(sources));

    expect(hit, isNull);
    expect(calls, 10);
    expect(maxActive, lessThanOrEqualTo(6));
    expect(maxActive, 6);
    search.dispose();
  });

  test('the remembered last source is probed first and bypasses the provider cap', () async {
    final others = <StreamSource>[
      for (var i = 0; i < 4; i++)
        _src('https://h/other$i.mp4', providerId: 'p1', addonName: 'AddonA', name: 'Other $i'),
    ];
    final last = _src('https://h/last.mp4', providerId: 'p1', addonName: 'AddonA', name: 'Last');
    final remembered = LastSource.fromStream(last);
    final probed = <String>[];

    final search = FirstHitSearch(
      probe: (s) async {
        probed.add(s.url!);
        if (s.url == last.url) return true;
        await Future<void>.delayed(const Duration(milliseconds: 20));
        return true;
      },
      budget: const Duration(seconds: 2),
    );
    final hit = await search.start(
      Stream.fromIterable(<StreamSource>[...others, last]),
      lastSource: remembered,
    );

    expect(probed.first, last.url);
    expect(hit?.source.url, last.url);
    search.dispose();
  });

  test('budget expiry returns null when a probe never completes', () async {
    final never = Completer<bool>();
    final source = _src('https://h/hang.mp4', providerId: 'hang');

    final search = FirstHitSearch(
      probe: (_) => never.future,
      budget: const Duration(milliseconds: 80),
      probeTimeout: const Duration(seconds: 5),
    );
    final sw = Stopwatch()..start();
    final hit = await search.start(Stream<StreamSource>.value(source));
    sw.stop();

    expect(hit, isNull);
    expect(sw.elapsedMilliseconds, lessThan(2000));
    search.dispose();
  });

  test('quality mode picks the best resolution passing within the gather window', () async {
    final s720 = _src('https://h/720.mp4', providerId: 'a', name: '720p');
    final s4k = _src('https://h/4k.mp4', providerId: 'b', name: '4K');
    final s1080 = _src('https://h/1080.mp4', providerId: 'c', name: '1080p');
    final controller = StreamController<StreamSource>();

    final search = FirstHitSearch(
      probe: (s) async {
        await Future<void>.delayed(
          Duration(milliseconds: s.url == s4k.url ? 30 : 10),
        );
        return true;
      },
      preferQuality: true,
      gatherWindow: const Duration(milliseconds: 90),
      budget: const Duration(seconds: 2),
    );
    final future = search.start(controller.stream);
    controller
      ..add(s720)
      ..add(s4k)
      ..add(s1080);
    final hit = await future;

    expect(hit?.source.url, s4k.url);
    expect(hit?.source.qualityRank, 4);
    await controller.close();
    search.dispose();
  });

  test('quality mode finishes as soon as gatherEnough links pass', () async {
    final s480 = _src('https://h/480.mp4', providerId: 'a', name: '480p');
    final s1080 = _src('https://h/1080.mp4', providerId: 'b', name: '1080p');
    final s4k = _src('https://h/4k.mp4', providerId: 'c', name: '4K');
    final controller = StreamController<StreamSource>();

    final search = FirstHitSearch(
      probe: (s) async {
        if (s.url == s4k.url) {
          await Future<void>.delayed(const Duration(milliseconds: 200));
        }
        return true;
      },
      preferQuality: true,
      gatherWindow: const Duration(seconds: 5),
      gatherEnough: 2,
      budget: const Duration(seconds: 2),
    );
    final sw = Stopwatch()..start();
    final future = search.start(controller.stream);
    controller
      ..add(s480)
      ..add(s1080)
      ..add(s4k);
    final hit = await future;
    sw.stop();

    expect(hit?.source.url, s1080.url);
    expect(sw.elapsedMilliseconds, lessThan(1500));
    await controller.close();
    search.dispose();
  });

  test('quality mode waits for the first pass after an empty gather window', () async {
    final slow = _src('https://h/slow.mp4', providerId: 'a', name: '480p');
    final controller = StreamController<StreamSource>();

    final search = FirstHitSearch(
      probe: (_) async {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        return true;
      },
      preferQuality: true,
      gatherWindow: const Duration(milliseconds: 30),
      budget: const Duration(seconds: 2),
    );
    final future = search.start(controller.stream);
    controller.add(slow);
    final hit = await future;

    expect(hit?.source.url, slow.url);
    await controller.close();
    search.dispose();
  });

  test('torrents are never probed and rank after a passing direct link', () async {
    final torrent = _src(null, providerId: 'tor', infoHash: 'ABC123', name: 'Torrent 1080p');
    final directAlive = _src('https://h/alive.mp4', providerId: 'dir', name: '720p');
    final probed = <String>[];

    final search = FirstHitSearch(
      probe: (s) async {
        probed.add(s.url!);
        return true;
      },
      budget: const Duration(seconds: 2),
    );
    final hit = await search.start(Stream.fromIterable(<StreamSource>[torrent, directAlive]));

    expect(hit?.source.url, directAlive.url);
    expect(probed, <String>[directAlive.url!]);
    search.dispose();
  });

  test('a torrent is returned when the stream closes and no direct link passed', () async {
    final dead = _src('https://h/dead.mp4', providerId: 'dir');
    final torrent = _src(null, providerId: 'tor', infoHash: 'ABC123', name: 'Torrent');
    final probed = <String>[];

    final search = FirstHitSearch(
      probe: (s) async {
        probed.add(s.url!);
        return false;
      },
      budget: const Duration(seconds: 2),
    );
    final hit = await search.start(Stream.fromIterable(<StreamSource>[dead, torrent]));

    expect(hit?.source.infoHash, 'ABC123');
    expect(probed, <String>[dead.url!]);
    search.dispose();
  });

  test('all streams found sources after start resolves and closes with the input', () async {
    final first = _src('https://h/first.mp4', providerId: 'a');
    final second = _src(
      'https://h/second.mp4',
      providerId: 'b',
      externalUrl: 'https://ext/second',
    );
    final controller = StreamController<StreamSource>();
    final events = <List<StreamSource>>[];
    var closed = false;

    final search = FirstHitSearch(
      probe: (_) async => true,
      budget: const Duration(seconds: 2),
    );
    final sub = search.all.listen(events.add, onDone: () => closed = true);
    final future = search.start(controller.stream);
    controller.add(first);
    final hit = await future;
    expect(hit?.source.url, first.url);

    final late = <List<StreamSource>>[];
    final lateSub = search.all.listen(late.add);
    await _pump();
    expect(late.first.map((s) => s.url), <String?>[first.url]);

    controller.add(second);
    await _pump();
    expect(events.last.length, 2);
    expect(events.last[1].url, second.url);
    expect(late.last.length, 2);

    await controller.close();
    await _pump();
    expect(closed, isTrue);
    await lateSub.cancel();
    await sub.cancel();
    search.dispose();
  });

  test('giveUp then next returns the next passed candidate', () async {
    final a = _src('https://h/a.mp4', providerId: 'pa');
    final b = _src('https://h/b.mp4', providerId: 'pb');

    final search = FirstHitSearch(
      probe: (_) async => true,
      budget: const Duration(seconds: 2),
    );
    final hit = await search.start(Stream.fromIterable(<StreamSource>[a, b]));
    expect(hit?.source.url, a.url);

    search.giveUp(hit!.source);
    final nextHit = await search.next();
    expect(nextHit?.source.url, b.url);
    search.dispose();
  });

  test('giveUp wholeProvider skips remaining and future candidates from it', () async {
    final p1a = _src('https://h/p1a.mp4', providerId: 'p1');
    final p1b = _src('https://h/p1b.mp4', providerId: 'p1');
    final q1 = _src('https://h/q1.mp4', providerId: 'q1');
    final p1late = _src('https://h/p1late.mp4', providerId: 'p1');
    final controller = StreamController<StreamSource>();
    final probed = <String>[];
    final allEvents = <List<StreamSource>>[];

    final search = FirstHitSearch(
      probe: (s) async {
        probed.add(s.url!);
        return true;
      },
      budget: const Duration(seconds: 2),
    );
    final sub = search.all.listen(allEvents.add);
    final future = search.start(controller.stream);
    controller
      ..add(p1a)
      ..add(p1b)
      ..add(q1);
    final hit = await future;
    expect(hit?.source.url, p1a.url);

    search.giveUp(hit!.source, wholeProvider: true);
    controller.add(p1late);
    final nextHit = await search.next();
    await _pump();

    expect(nextHit?.source.url, q1.url);
    expect(probed, isNot(contains(p1late.url)));
    expect(allEvents.last.map((s) => s.url), contains(p1late.url));
    await sub.cancel();
    await controller.close();
    search.dispose();
  });

  test('next in quality mode picks the best remaining passed, auto picks earliest', () async {
    final s720 = _src('https://h/720.mp4', providerId: 'a', name: '720p');
    final s4k = _src('https://h/4k.mp4', providerId: 'b', name: '4K');
    final s1080 = _src('https://h/1080.mp4', providerId: 'c', name: '1080p');

    final search = FirstHitSearch(
      probe: (_) async => true,
      preferQuality: true,
      gatherWindow: const Duration(seconds: 5),
      gatherEnough: 3,
      budget: const Duration(seconds: 2),
    );
    final hit = await search.start(Stream.fromIterable(<StreamSource>[s720, s4k, s1080]));
    expect(hit?.source.url, s4k.url);

    search.giveUp(hit!.source);
    final second = await search.next(preferQuality: true);
    expect(second?.source.url, s1080.url);

    search.giveUp(second!.source);
    final third = await search.next(preferQuality: false);
    expect(third?.source.url, s720.url);
    search.dispose();
  });

  test('five failed searches bench the provider, then its sources are skipped', () async {
    for (var i = 0; i < 5; i++) {
      final source = _src('https://h/dead$i.mp4', providerId: 'flaky');
      final search = FirstHitSearch(
        probe: (_) async => false,
        budget: const Duration(seconds: 2),
      );
      final hit = await search.start(Stream<StreamSource>.value(source));
      expect(hit, isNull);
      search.dispose();
    }
    expect(ProviderHealth.isBenched('flaky'), isTrue);

    final probed = <String>[];
    final skipped = _src('https://h/after.mp4', providerId: 'flaky');
    final allEvents = <List<StreamSource>>[];
    final search = FirstHitSearch(
      probe: (s) async {
        probed.add(s.url!);
        return true;
      },
      budget: const Duration(seconds: 2),
    );
    final sub = search.all.listen(allEvents.add);
    final hit = await search.start(Stream<StreamSource>.value(skipped));
    await _pump();

    expect(hit, isNull);
    expect(probed, isEmpty);
    expect(allEvents, isEmpty);
    await sub.cancel();
    search.dispose();
  });

  test('next before start returns null', () async {
    final search = FirstHitSearch(probe: (_) async => true);
    expect(await search.next(), isNull);
    search.dispose();
  });

  test('isCancelled resolves start with null and ignores a late pass', () async {
    final release = Completer<bool>();
    var cancelled = false;
    final source = _src('https://h/c.mp4', providerId: 'c');

    final search = FirstHitSearch(
      probe: (_) => release.future,
      isCancelled: () => cancelled,
      budget: const Duration(seconds: 2),
    );
    final future = search.start(Stream<StreamSource>.value(source));
    await _pump();
    cancelled = true;
    release.complete(true);

    expect(await future, isNull);
    expect(await search.next(), isNull);
    search.dispose();
  });

  test('dispose completes a pending search with null and is idempotent', () async {
    final controller = StreamController<StreamSource>();
    final never = Completer<bool>();

    final search = FirstHitSearch(
      probe: (_) => never.future,
      budget: const Duration(seconds: 5),
    );
    final future = search.start(controller.stream);
    controller.add(_src('https://h/x.mp4', providerId: 'x'));
    await _pump();
    search.dispose();
    search.dispose();

    expect(await future, isNull);
    await controller.close();
  });
}
