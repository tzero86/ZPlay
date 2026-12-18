// The light behind a page (lib/widgets/common/ambient_light.dart) stays low however bright the
// artwork is, keeps its bakes in an LRU, and is ignored when lent to a TV.
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zplay/services/layout/device_profile.dart';
import 'package:zplay/widgets/common/ambient_light.dart';

/// A small solid-colour picture standing in for a fetched artwork. Disposed by [AmbientBake].
Future<ui.Image> _artImage() async {
  final recorder = ui.PictureRecorder();
  const box = ui.Rect.fromLTWH(0, 0, 64, 64);
  ui.Canvas(recorder, box).drawRect(box, ui.Paint()..color = const Color(0xFF40A0C0));
  final picture = recorder.endRecording();
  try {
    return await picture.toImage(64, 64);
  } finally {
    picture.dispose();
  }
}

void main() {
  test('a bright picture is dimmed more than a dark one, and no page goes grey', () {
    var last = 0.0;
    for (var b = 0.0; b <= 1.0; b += .05) {
      final dim = AmbientBake.dimFor(b);
      expect(dim, hasLength(3));
      expect(dim[0] < dim[1] && dim[1] < dim[2] && dim[2] < 1, isTrue, reason: 'darkest at the foot, at $b');
      expect(b * (1 - dim[0]), lessThanOrEqualTo(.1501), reason: 'what is left of it at the top, at $b');
      expect(dim[0], greaterThanOrEqualTo(last));
      last = dim[0];
    }
  });

  group('AmbientBake', () {
    setUp(() {
      AmbientBake.debugReset();
    });

    tearDown(() {
      AmbientBake.debugFetch = null;
      AmbientBake.debugReset();
    });

    test('held() returns a finished bake, and the cache is keyed by url and base colour', () async {
      var fetches = 0;
      AmbientBake.debugFetch = (url) async {
        fetches++;
        return _artImage();
      };
      const url = 'https://example.invalid/a.jpg';
      const base = Color(0xFF000000);
      const otherBase = Color(0xFF101010);

      final image = await AmbientBake.of(url, base);
      expect(image, isNotNull);
      expect(AmbientBake.held(url, base), same(image));
      expect(AmbientBake.held(url, otherBase), isNull);

      final again = await AmbientBake.of(url, base);
      expect(again, same(image));
      expect(fetches, 1, reason: 'a cached bake is not fetched again');
      expect(AmbientBake.debugKeptCount, 1);

      final withOtherBase = await AmbientBake.of(url, otherBase);
      expect(withOtherBase, isNotNull);
      expect(withOtherBase, isNot(same(image)));
      expect(fetches, 2, reason: 'a different base colour is a different key');
      expect(AmbientBake.held(url, base), same(image));
      expect(AmbientBake.held(url, otherBase), same(withOtherBase));
      expect(AmbientBake.debugKeptCount, 2);
    });

    test('the oldest bake is evicted past 40, and a failed fetch is not held', () async {
      AmbientBake.debugFetch = (url) async => _artImage();
      const base = Color(0xFF000000);
      final urls = [for (var i = 0; i < 45; i++) 'https://example.invalid/$i.jpg'];

      for (final url in urls) {
        expect(await AmbientBake.of(url, base), isNotNull);
      }

      expect(AmbientBake.debugKeptCount, 40);
      for (final url in urls.take(5)) {
        expect(AmbientBake.held(url, base), isNull, reason: 'evicted: $url');
      }
      for (final url in urls.skip(5)) {
        expect(AmbientBake.held(url, base), isNotNull, reason: 'kept: $url');
      }

      AmbientBake.debugFetch = (url) async => null;
      expect(await AmbientBake.of('https://example.invalid/bad.jpg', base), isNull);
      expect(AmbientBake.held('https://example.invalid/bad.jpg', base), isNull);

      AmbientBake.debugFetch = (url) => throw StateError('sync failure');
      expect(await AmbientBake.of('https://example.invalid/throws.jpg', base), isNull);
      expect(AmbientBake.held('https://example.invalid/throws.jpg', base), isNull);
    });
  });

  testWidgets('a TV ignores Ambient.lend entirely', (tester) async {
    var fetches = 0;
    AmbientBake.debugFetch = (url) async {
      fetches++;
      return null;
    };
    DeviceProfile.debugSetTelevision(value: true);
    addTearDown(() {
      DeviceProfile.debugSetTelevision(value: false);
      AmbientBake.debugFetch = null;
      AmbientBake.debugReset();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Ambient(
          child: Builder(
            builder: (context) {
              Ambient.lend(context, 'https://example.invalid/art.jpg');
              return const SizedBox.expand();
            },
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));

    expect(fetches, 0);
  });

  testWidgets('off TV, Ambient.lend waits then fetches the borrowed art', (tester) async {
    final fetched = <String>[];
    AmbientBake.debugFetch = (url) async {
      fetched.add(url);
      return null;
    };
    DeviceProfile.debugSetTelevision(value: false);
    addTearDown(() {
      DeviceProfile.debugSetTelevision(value: false);
      AmbientBake.debugFetch = null;
      AmbientBake.debugReset();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Ambient(
          child: Builder(
            builder: (context) {
              Ambient.lend(context, 'https://example.invalid/art.jpg');
              return const SizedBox.expand();
            },
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(fetched, isEmpty, reason: 'the lend waits before lighting the page');

    await tester.pump(const Duration(milliseconds: 300));
    expect(fetched, ['https://example.invalid/art.jpg']);
  });
}
