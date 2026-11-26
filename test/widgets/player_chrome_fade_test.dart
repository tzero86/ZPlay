import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zplay/widgets/player/player_chrome_fade.dart';

void main() {
  Widget host({
    required bool visible,
    PlayerChromeEdge edge = PlayerChromeEdge.bottom,
    bool reduced = false,
    VoidCallback? onTap,
  }) {
    return MediaQuery(
      data: MediaQueryData(disableAnimations: reduced),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: PlayerChromeFade(
            visible: visible,
            edge: edge,
            child: GestureDetector(
              onTap: onTap,
              child: const SizedBox(width: 200, height: 80),
            ),
          ),
        ),
      ),
    );
  }

  IgnorePointer ignorer(WidgetTester tester) => tester.widget<IgnorePointer>(
    find
        .descendant(
          of: find.byType(PlayerChromeFade),
          matching: find.byType(IgnorePointer),
        )
        .first,
  );

  double opacity(WidgetTester tester) => tester
      .widget<FadeTransition>(
        find
            .descendant(
              of: find.byType(PlayerChromeFade),
              matching: find.byType(FadeTransition),
            )
            .first,
      )
      .opacity
      .value;

  Offset slide(WidgetTester tester) =>
      tester.widget<AnimatedSlide>(find.byType(AnimatedSlide)).offset;

  testWidgets('visible chrome takes pointers and is opaque', (tester) async {
    await tester.pumpWidget(host(visible: true));
    expect(ignorer(tester).ignoring, isFalse);
    expect(
      tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity)).opacity,
      1,
    );
  });

  testWidgets('hiding takes 320 ms and showing 120 ms', (tester) async {
    await tester.pumpWidget(host(visible: true));
    await tester.pumpWidget(host(visible: false));
    await tester.pump(const Duration(milliseconds: 160));
    expect(opacity(tester), greaterThan(0));
    expect(opacity(tester), lessThan(1));
    await tester.pump(const Duration(milliseconds: 170));
    expect(opacity(tester), 0);

    await tester.pumpWidget(host(visible: true));
    await tester.pump(const Duration(milliseconds: 130));
    expect(opacity(tester), 1);
  });

  testWidgets('hidden chrome ignores pointers at once', (tester) async {
    var taps = 0;
    await tester.pumpWidget(host(visible: true, onTap: () => taps++));
    await tester.pumpWidget(host(visible: false, onTap: () => taps++));
    expect(ignorer(tester).ignoring, isTrue);
    await tester.tapAt(tester.getCenter(find.byType(SizedBox).last));
    await tester.pump();
    expect(taps, 0);
  });

  testWidgets('reduced motion hides in one frame without sliding', (
    tester,
  ) async {
    await tester.pumpWidget(host(visible: true, reduced: true));
    expect(slide(tester), Offset.zero);
    await tester.pumpWidget(host(visible: false, reduced: true));
    await tester.pump();
    expect(opacity(tester), 0);
    expect(slide(tester), Offset.zero);
  });

  testWidgets('the top strip slides up and the dock slides down', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(visible: false, edge: PlayerChromeEdge.top),
    );
    expect(slide(tester).dy, lessThan(0));
    await tester.pumpWidget(host(visible: false));
    expect(slide(tester).dy, greaterThan(0));
  });
}
