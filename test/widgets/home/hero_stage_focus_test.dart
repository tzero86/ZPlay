/// Focus across a hero slide change.
///
/// The stage keeps the outgoing slide on screen for the length of the
/// cross-fade. That slide is a frozen picture: a remote must not be able to
/// land on it (Enter there opens the title that is fading away), and focus
/// that was on its Play must not vanish when it unmounts. The same holds for
/// the hard cut a slide dropped for soft art takes.
///
/// Every title here carries no artwork and an id metahub cannot address, so
/// no image request leaves the test; detail reads answer 404.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:zplay/models/movie/movie.dart';
import 'package:zplay/services/home/home_page_settings.dart';
import 'package:zplay/services/layout/form_factor.dart';
import 'package:zplay/services/metadata/metadata_service.dart';
import 'package:zplay/widgets/common/focusable_card.dart';
import 'package:zplay/widgets/home/hero_banner.dart';
import 'package:zplay/widgets/home/hero_stage.dart';

import '../../dpad/support/focus_probe.dart';

class _NotFound extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async =>
      http.StreamedResponse(Stream.value(const <int>[]), 404);
}

const _titles = ['Slide Alpha', 'Slide Beta', 'Slide Gamma'];

Movie _movie(int i) => Movie(
  id: 'film-$i',
  name: _titles[i],
  type: 'movie',
  addonBaseUrl: 'https://addon.invalid',
  year: '2026',
);

const _elsewhere = Key('outside-the-hero');

Future<void> _pumpBanner(WidgetTester tester, {int count = 2}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: ListView(
          children: [
            HeroBanner(movies: [for (var i = 0; i < count; i++) _movie(i)]),
            TextButton(
              key: _elsewhere,
              onPressed: () {},
              child: const Text('Elsewhere'),
            ),
          ],
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

Finder _slide(String id) =>
    find.byWidgetPredicate((w) => w is HeroSlide && w.movie.id == id);

/// The id of the slide primary focus sits in, or null when it is in none.
String? _focusedSlideId() {
  final context = FocusManager.instance.primaryFocus?.context;
  if (context == null) return null;
  String? id;
  context.visitAncestorElements((e) {
    final w = e.widget;
    if (w is HeroSlide) {
      id = w.movie.id;
      return false;
    }
    return true;
  });
  return id;
}

/// Whether primary focus is a slide's Play pill.
bool _focusOnPlay() {
  final context = FocusManager.instance.primaryFocus?.context;
  if (context == null) return false;
  return find
      .descendant(
        of: find.byElementPredicate((e) => identical(e, context)),
        matching: find.text('Play'),
      )
      .evaluate()
      .isNotEmpty;
}

Future<void> _focusPlayOf(WidgetTester tester, String id) async {
  final card = find.ancestor(
    of: find.descendant(of: _slide(id), matching: find.text('Play')),
    matching: find.byType(FocusableCard),
  );
  final node = tester
      .widget<Focus>(
        find.descendant(of: card.first, matching: find.byType(Focus)).first,
      )
      .focusNode!;
  node.requestFocus();
  await tester.pump();
}

Future<void> _tapDash(WidgetTester tester, int index) async {
  final inSlides = find
      .descendant(
        of: find.byType(HeroSlideStage),
        matching: find.byType(FocusableCard),
      )
      .evaluate()
      .toSet();
  final segments = find
      .descendant(
        of: find.byType(HeroBanner),
        matching: find.byType(FocusableCard),
      )
      .evaluate()
      .where((e) => !inSlides.contains(e))
      .toList();
  final box = segments[index].renderObject! as RenderBox;
  await tester.tapAt(box.localToGlobal(box.size.center(Offset.zero)));
}

Future<void> _dispose(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 2));
}

void main() {
  setUp(() {
    HomePageSettings.heroAutoRotate.value = false;
    MetadataService.client = _NotFound();
    DeviceProfile.debugSetTelevision(value: true);
  });
  tearDown(() {
    HomePageSettings.heroAutoRotate.value = true;
    DeviceProfile.debugSetTelevision(value: false);
    MetadataService.clearCache();
    MetadataService.client = http.Client();
  });

  testWidgets('focus never sits on the outgoing slide mid-fade', (
    tester,
  ) async {
    await _pumpBanner(tester);
    await _focusPlayOf(tester, 'film-0');
    expect(_focusedSlideId(), 'film-0', reason: 'precondition');

    await _tapDash(tester, 1);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(_slide('film-0'), findsOneWidget, reason: 'precondition: mid-fade');
    expect(_slide('film-1'), findsOneWidget, reason: 'precondition: mid-fade');

    expect(
      _focusedSlideId(),
      isNot('film-0'),
      reason: 'the frozen outgoing slide must not hold focus',
    );

    // Traversal cannot land on it either.
    for (var i = 0; i < 6; i++) {
      FocusManager.instance.primaryFocus?.nextFocus();
      await tester.pump();
      expect(_focusedSlideId(), isNot('film-0'));
    }
    await _dispose(tester);
  });

  testWidgets('Play keeps focus across a slide change', (tester) async {
    await _pumpBanner(tester);
    await _focusPlayOf(tester, 'film-0');

    await _tapDash(tester, 1);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(_focusedSlideId(), 'film-1', reason: 'mid-fade: the incoming Play');
    expect(_focusOnPlay(), isTrue);

    await tester.pump(const Duration(seconds: 2));
    expect(_slide('film-0'), findsNothing, reason: 'precondition: fade over');
    expect(_focusedSlideId(), 'film-1');
    expect(_focusOnPlay(), isTrue);
    await _dispose(tester);
  });

  testWidgets('a slide dropped for soft art hands focus to the next Play', (
    tester,
  ) async {
    await _pumpBanner(tester, count: 3);
    await _focusPlayOf(tester, 'film-0');

    tester.widget<HeroSlide>(_slide('film-0')).onArtworkRejected!();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(seconds: 2));

    expect(_slide('film-0'), findsNothing, reason: 'precondition: cut');
    expect(_focusedSlideId(), 'film-1');
    expect(_focusOnPlay(), isTrue);
    await _dispose(tester);
  });

  // The incoming Play takes over the outgoing one's node while that node
  // already has focus. Attaching a focused node fires no focus change, so the
  // ring has to be raised from the node's state, not from the callback.
  group('the incoming Play draws its ring', () {
    Future<void> pumpRemote(WidgetTester tester, {int count = 2}) async {
      await tester.pumpWidget(
        dpadHost(
          Scaffold(
            body: ListView(
              children: [
                HeroBanner(
                  movies: [for (var i = 0; i < count; i++) _movie(i)],
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      await enterRemoteMode(tester);
    }

    Finder playOf(String id) =>
        find.descendant(of: _slide(id), matching: find.text('Play'));

    testWidgets('after a slide change', (tester) async {
      await pumpRemote(tester);
      await _focusPlayOf(tester, 'film-0');
      await tester.pump(const Duration(milliseconds: 400));
      expect(ringShown(tester, playOf('film-0')), isTrue, reason: 'precondition');

      // The tap puts the tracker in pointer mode; the remote is picked back up
      // after it. The ring follows the mode, so it shows again only if the
      // control still knows it has focus.
      await _tapDash(tester, 1);
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      await enterRemoteMode(tester);
      await tester.pump(const Duration(milliseconds: 400));

      expect(_focusedSlideId(), 'film-1', reason: 'precondition');
      expect(_focusOnPlay(), isTrue, reason: 'precondition');
      expect(ringShown(tester, playOf('film-1')), isTrue);
      await _dispose(tester);
    });

    testWidgets('the action row does not blink out on the handover', (
      tester,
    ) async {
      await pumpRemote(tester, count: 3);
      await _focusPlayOf(tester, 'film-0');
      await tester.pump(const Duration(milliseconds: 400));

      tester.widget<HeroSlide>(_slide('film-0')).onArtworkRejected!();
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        for (final e in _slide('film-1').evaluate()) {
          expect(
            (e.widget as HeroSlide).actionsYielded,
            isFalse,
            reason: 'frame $i',
          );
        }
      }
      await _dispose(tester);
    });

    testWidgets('after a soft-art cut', (tester) async {
      await pumpRemote(tester, count: 3);
      await _focusPlayOf(tester, 'film-0');
      await tester.pump(const Duration(milliseconds: 400));
      expect(ringShown(tester, playOf('film-0')), isTrue, reason: 'precondition');

      tester.widget<HeroSlide>(_slide('film-0')).onArtworkRejected!();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(milliseconds: 400));

      expect(_focusedSlideId(), 'film-1', reason: 'precondition');
      expect(_focusOnPlay(), isTrue, reason: 'precondition');
      expect(ringShown(tester, playOf('film-1')), isTrue);
      await _dispose(tester);
    });
  });

  testWidgets('a cut does not steal focus that was outside the hero', (
    tester,
  ) async {
    await _pumpBanner(tester, count: 3);
    final elsewhere = Focus.of(
      tester.element(find.text('Elsewhere')),
    );
    elsewhere.requestFocus();
    await tester.pump();
    expect(_focusedSlideId(), isNull, reason: 'precondition');

    tester.widget<HeroSlide>(_slide('film-0')).onArtworkRejected!();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(seconds: 2));

    expect(_focusedSlideId(), isNull);
    expect(FocusManager.instance.primaryFocus, same(elsewhere));
    await _dispose(tester);
  });
}
