/// Hero art never stalls the band: every network stage has a time budget.
library;

import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:zplay/models/movie/movie.dart';
import 'package:zplay/services/hero/hero_art_quality.dart';
import 'package:zplay/widgets/home/hero_banner.dart';

/// Answers nothing, so the only thing that moves the chain is the probe.
class _SilentCacheManager extends BaseCacheManager with ImageCacheManager {
  final List<String> requested = [];

  Stream<FileResponse> _pending(String url) {
    requested.add(url);
    return StreamController<FileResponse>.broadcast().stream;
  }

  @override
  Stream<FileResponse> getFileStream(
    String url, {
    String? key,
    Map<String, String>? headers,
    bool withProgress = false,
  }) => _pending(url);

  @override
  Stream<FileResponse> getImageFile(
    String url, {
    String? key,
    Map<String, String>? headers,
    bool withProgress = false,
    int? maxHeight,
    int? maxWidth,
  }) => _pending(url);

  @override
  Future<FileInfo?> getFileFromCache(
    String key, {
    bool ignoreMemCache = false,
  }) async => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}


Future<void> _pump(WidgetTester tester, Duration d) async {
  await tester.pump(d);
  await tester.pump(const Duration(milliseconds: 50));
}

void main() {
  setUp(() {
    imageCache.clear();
    HeroArtQuality.clear();
  });
  tearDown(HeroArtQuality.clear);

  const full = 'https://images.metahub.space/background/large/tt1/img';
  const preview = 'https://images.metahub.space/background/medium/tt1/img';
  const other = 'https://cdn.example/other.jpg';

  Widget art({
    required List<String> candidates,
    required HeroArtProbe probe,
    VoidCallback? onUnavailable,
    VoidCallback? onRejected,
  }) => MaterialApp(
    home: Scaffold(
      body: HeroArtwork(
        candidates: candidates,
        cacheManager: _SilentCacheManager(),
        probe: probe,
        onUnavailable: onUnavailable,
        onRejected: onRejected,
      ),
    ),
  );

  testWidgets('a probe that never answers advances the chain after 12 s', (
    tester,
  ) async {
    var unavailable = 0;
    await tester.pumpWidget(
      art(
        candidates: const [other],
        probe: (_) => Completer<Size?>().future,
        onUnavailable: () => unavailable++,
      ),
    );
    await _pump(tester, const Duration(seconds: 11));
    expect(unavailable, 0);
    await _pump(tester, const Duration(seconds: 2));
    expect(unavailable, 1, reason: 'bounded: the slide reports its art dead');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a hung first candidate falls through to the next', (
    tester,
  ) async {
    const second = 'https://cdn.example/second.jpg';
    await tester.pumpWidget(
      art(
        candidates: const [other, second],
        probe: (url) => url == other
            ? Completer<Size?>().future
            : Future.value(const Size(1920, 1080)),
      ),
    );
    await _pump(tester, const Duration(seconds: 13));
    expect(
      tester
          .widget<CachedNetworkImage>(find.byType(CachedNetworkImage).first)
          .imageUrl,
      second,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a hung full still keeps the mid-size twin on screen', (
    tester,
  ) async {
    var unavailable = 0;
    await tester.pumpWidget(
      art(
        candidates: const [full],
        probe: (url) => url == preview
            ? Future.value(const Size(1280, 720))
            : Completer<Size?>().future,
        onUnavailable: () => unavailable++,
      ),
    );
    await _pump(tester, const Duration(seconds: 13));
    expect(unavailable, 0);
    expect(
      tester
          .widget<CachedNetworkImage>(find.byType(CachedNetworkImage).first)
          .imageUrl,
      preview,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a hung mid-size twin does not block a quick full still', (
    tester,
  ) async {
    await tester.pumpWidget(
      art(
        candidates: const [full],
        probe: (url) => url == preview
            ? Completer<Size?>().future
            : Future.delayed(
                const Duration(seconds: 3),
                () => const Size(3840, 2160),
              ),
      ),
    );
    await _pump(tester, const Duration(seconds: 4));
    expect(
      tester
          .widget<CachedNetworkImage>(find.byType(CachedNetworkImage).first)
          .imageUrl,
      full,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an answer that lands after the timeout is ignored', (
    tester,
  ) async {
    var unavailable = 0;
    await tester.pumpWidget(
      art(
        candidates: const [other],
        probe: (_) => Future.delayed(
          const Duration(seconds: 20),
          () => const Size(1920, 1080),
        ),
        onUnavailable: () => unavailable++,
      ),
    );
    await _pump(tester, const Duration(seconds: 13));
    await _pump(tester, const Duration(seconds: 10));
    expect(unavailable, 1);
    expect(find.byType(CachedNetworkImage), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  group('HeroBanner', () {
    Movie movie(String id, String name) => Movie(
      id: id,
      name: name,
      type: 'movie',
      addonBaseUrl: 'https://addon.invalid',
      year: '2026',
      backdrop: 'https://cdn.example/banner/$id.jpg',
    );

    testWidgets('a slide whose art hangs is dropped, others stay', (
      tester,
    ) async {
      HeroArtQuality.debugProbe = (url) => url.contains('hung')
          ? Completer<Size?>().future
          : Future.value(const Size(1920, 1080));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: HeroBanner(
                movies: [movie('hung-1', 'Hung Title'), movie('ok-2', 'Fine')],
              ),
            ),
          ),
        ),
      );
      await _pump(tester, const Duration(seconds: 30));
      await _pump(tester, const Duration(seconds: 1));
      expect(find.text('Hung Title'), findsNothing);
      expect(find.text('Fine'), findsWidgets);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('the only slide stays, with the poster fallback', (
      tester,
    ) async {
      HeroArtQuality.debugProbe = (_) => Completer<Size?>().future;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: HeroBanner(movies: [movie('hung-1', 'The Meg')]),
            ),
          ),
        ),
      );
      await _pump(tester, const Duration(seconds: 30));
      expect(find.text('The Meg'), findsWidgets);
      await tester.pumpWidget(const SizedBox());
    });
  });
}
