import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zplay/services/theme/design_tokens.dart';
import 'package:zplay/widgets/home/hero_stage.dart';

Widget _host(String key, {bool disableAnimations = false}) => MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(
          size: const Size(1920, 1080),
          disableAnimations: disableAnimations,
        ),
        child: HeroSlideStage(slideKey: key, child: Text(key)),
      ),
    );

void main() {
  testWidgets('swapping slideKey keeps the old child until the fade ends',
      (tester) async {
    await tester.pumpWidget(_host('a'));
    await tester.pumpWidget(_host('b'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('a'), findsOneWidget);
    expect(find.text('b'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1100));
    expect(find.text('a'), findsNothing);
    expect(find.text('b'), findsOneWidget);
  });

  testWidgets('reduced motion swaps instantly', (tester) async {
    await tester.pumpWidget(_host('a', disableAnimations: true));
    await tester.pumpWidget(_host('b', disableAnimations: true));
    await tester.pump();
    expect(find.text('a'), findsNothing);
    expect(find.text('b'), findsOneWidget);
  });

  testWidgets('heroFadeFor is 500 ms when ambient motion is not allowed',
      (tester) async {
    late Duration d;
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(size: Size(3840, 2160)),
        child: Builder(builder: (c) {
          d = ZplayMotion.heroFadeFor(c);
          return const SizedBox();
        }),
      ),
    );
    expect(d, ZplayMotion.heroFadeStill);
    expect(d, const Duration(milliseconds: 500));
  });
}
