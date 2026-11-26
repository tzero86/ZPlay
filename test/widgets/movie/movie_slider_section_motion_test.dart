/// The row entrance honours the platform's reduced-motion setting.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zplay/models/addon/addon.dart';
import 'package:zplay/models/movie/movie.dart';
import 'package:zplay/models/movie/movie_section.dart';
import 'package:zplay/widgets/movie/movie_card.dart';
import 'package:zplay/widgets/movie/movie_slider_section.dart';

void main() {
  const base = 'https://example.invalid';
  final section = MovieSection(
    title: 'Motion',
    subtitle: '',
    contentType: 'movie',
    addonBaseUrl: base,
    catalog: AddonCatalog(type: 'movie', id: 'motion-probe'),
    movies: [
      for (var i = 0; i < 8; i++)
        Movie(id: 'm-$i', name: 'Title $i', year: '2024', type: 'movie', addonBaseUrl: base),
    ],
  );

  Future<void> mount(WidgetTester t, {required bool reduced}) async {
    t.platformDispatcher.accessibilityFeaturesTestValue =
        FakeAccessibilityFeatures(disableAnimations: reduced);
    addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await t.pumpWidget(MaterialApp(
      home: Scaffold(body: SizedBox(height: 420, child: MovieSliderSection(section: section))),
    ));
  }

  FadeTransition firstFade(WidgetTester t) => t.widget<FadeTransition>(
        find.ancestor(of: find.byType(MovieCard).first, matching: find.byType(FadeTransition)).first,
      );

  testWidgets('cards are opaque and in place after one frame under disableAnimations', (t) async {
    await mount(t, reduced: true);
    expect(firstFade(t).opacity.value, 1.0);
    final slide = t.widget<SlideTransition>(
      find.ancestor(of: find.byType(MovieCard).first, matching: find.byType(SlideTransition)).first,
    );
    expect(slide.position.value, Offset.zero);
  });

  testWidgets('the same row still fades in normally', (t) async {
    await mount(t, reduced: false);
    await t.pump();
    await t.pump(const Duration(milliseconds: 20));
    expect(firstFade(t).opacity.value, lessThan(1.0));
    await t.pump(const Duration(milliseconds: 500));
    expect(firstFade(t).opacity.value, 1.0);
  });
}
