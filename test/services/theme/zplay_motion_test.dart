import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zplay/services/theme/design_tokens.dart';

Future<T> _read<T>(WidgetTester t, MediaQueryData d, T Function(BuildContext) f) async {
  late T v;
  await t.pumpWidget(MediaQuery(
    data: d,
    child: Builder(builder: (c) {
      v = f(c);
      return const SizedBox();
    }),
  ));
  return v;
}

void main() {
  testWidgets('of returns zero under disableAnimations and the duration otherwise',
      (t) async {
    const d = Duration(milliseconds: 300);
    expect(await _read(t, const MediaQueryData(), (c) => ZplayMotion.of(c, d)), d);
    expect(
        await _read(t, const MediaQueryData(disableAnimations: true),
            (c) => ZplayMotion.of(c, d)),
        Duration.zero);
  });

  testWidgets('heroFadeFor is 1000/500/0 for normal/large-surface/reduced',
      (t) async {
    expect(
        await _read(t, const MediaQueryData(size: Size(1280, 720)),
            ZplayMotion.heroFadeFor),
        const Duration(milliseconds: 1000));
    expect(
        await _read(t, const MediaQueryData(size: Size(3840, 2160)),
            ZplayMotion.heroFadeFor),
        const Duration(milliseconds: 500));
    expect(
        await _read(
            t,
            const MediaQueryData(size: Size(1280, 720), disableAnimations: true),
            ZplayMotion.heroFadeFor),
        Duration.zero);
  });

  test('hero constants hold the VyseTV values', () {
    expect(ZplayMotion.heroMorph, const Duration(milliseconds: 720));
    expect(ZplayMotion.heroFade, const Duration(milliseconds: 1000));
    expect(ZplayMotion.heroFadeStill, const Duration(milliseconds: 500));
    expect(ZplayMotion.poster, const Duration(milliseconds: 600));
    expect(ZplayMotion.text, const Duration(milliseconds: 520));
  });
}
