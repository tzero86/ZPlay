import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zplay/widgets/common/zplay_logo.dart';

/// The ZPlay 2.0 mark is drawn, not loaded.
///
/// It matches `assets/branding/zplay/mark.svg`: a near-black rounded tile, a
/// play triangle filled and stroked with the coral-to-amber gradient, and a Z
/// cut out of the triangle so the tile shows through. These assert the
/// geometry that defines the mark rather than rendered pixels: a golden would
/// have to be regenerated whenever the mark is touched, and
/// `RenderRepaintBoundary.toImage` never completes under the test binding.
void main() {
  testWidgets(
    'the mark fills the size it is given, at every size it is used at',
    (tester) async {
      // 16 through 64 covers every call site: the rail is 24, the Home bar 34 and
      // `iconSize * 1.5`, Anime 32, the player 30, Addons 26.
      for (final size in <double>[16, 24, 26, 30, 32, 34, 64]) {
        await tester.pumpWidget(
          MaterialApp(home: Center(child: ZplayLogo(size: size))),
        );
        await tester.pump();

        final box = tester.getSize(find.byType(ZplayLogo));
        expect(box.width, size, reason: 'width at $size');
        expect(box.height, size, reason: 'height at $size');
      }
    },
  );

  testWidgets('the mark paints a CustomPaint at its size', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: Center(child: ZplayLogo(size: 32))),
    );
    await tester.pump();

    final paint = find.descendant(
      of: find.byType(ZplayLogo),
      matching: find.byType(CustomPaint),
    );
    expect(paint, findsOneWidget);
    expect(tester.widget<CustomPaint>(paint).painter, isNotNull);
    expect(tester.getSize(paint), const Size(32, 32));
  });

  test('the tile is the rounded square from the 128px mark', () {
    const size = Size(128, 128);
    final path = ZplayLogo.tilePath(size);

    expect(
      path.getBounds(),
      const Rect.fromLTRB(12, 12, 116, 116),
      reason: 'the tile spans 12..116 in the 128 viewBox',
    );
    expect(
      path.contains(const Offset(64, 12.5)),
      isTrue,
      reason: 'the top edge of the tile',
    );
    expect(
      path.contains(const Offset(13, 13)),
      isFalse,
      reason: 'the 28px corner radius rounds the corner off',
    );

    final scaled = ZplayLogo.tilePath(const Size(64, 64));
    expect(
      scaled.getBounds(),
      const Rect.fromLTRB(6, 6, 58, 58),
      reason: 'geometry scales proportionally',
    );
  });

  test('the play triangle points right, apex at the vertical centre', () {
    const size = Size(128, 128);
    final path = ZplayLogo.trianglePath(size);
    expect(path.getBounds(), const Rect.fromLTRB(40, 27.5, 100.5, 100.5));

    final metric = path.computeMetrics().single;
    final firstEdge = math.sqrt(60.5 * 60.5 + 36.5 * 36.5);
    final apex = metric.getTangentForOffset(firstEdge)!.position;
    expect(apex.dx, closeTo(100.5, 1e-4));
    expect(apex.dy, closeTo(64, 1e-4));

    // The left side is a vertical spine from (40, 27.5) to (40, 100.5).
    final start = metric.getTangentForOffset(1e-4)!.position;
    expect(start.dx, closeTo(40, 1e-3));
    expect(start.dy, closeTo(27.5, 1e-3));
    expect(path.contains(const Offset(50, 64)), isTrue);
    expect(path.contains(const Offset(90, 64)), isTrue);
  });

  test('the Z cut runs top-left -> top-right -> bottom-left -> bottom-right', () {
    const size = Size(128, 128);
    final path = ZplayLogo.glyphPath(size);
    expect(
      path.getBounds(),
      const Rect.fromLTRB(48, 51, 70, 77),
      reason: 'the Z matches mark.svg: M48 51 H70 L48 77 H70',
    );

    final metric = path.computeMetrics().single;
    final diagonal = math.sqrt(22 * 22 + 26 * 26);
    final offsets = <double>[0, 22, 22 + diagonal, 22 + diagonal + 22];
    const points = <Offset>[
      Offset(48, 51),
      Offset(70, 51),
      Offset(48, 77),
      Offset(70, 77),
    ];
    expect(metric.length, closeTo(offsets.last, 1e-3));
    for (var i = 0; i < points.length; i++) {
      final offset = i == points.length - 1
          ? metric.length - 1e-6
          : offsets[i];
      final point = metric.getTangentForOffset(offset)!.position;
      expect(point.dx, closeTo(points[i].dx, 1e-3), reason: 'point $i x');
      expect(point.dy, closeTo(points[i].dy, 1e-3), reason: 'point $i y');
    }

    // Not mirrored into an S: the diagonal descends to the left.
    final diagonalMid = metric.getTangentForOffset(
      (offsets[1] + offsets[2]) / 2,
    )!;
    expect(diagonalMid.position.dx, closeTo((70 + 48) / 2, 1e-3));
    expect(diagonalMid.position.dy, closeTo((51 + 77) / 2, 1e-3));

    final scaled = ZplayLogo.glyphPath(const Size(64, 64));
    expect(scaled.getBounds(), const Rect.fromLTRB(24, 25.5, 35, 38.5));
  });

  test('the mark stays the brand red on every palette', () {
    expect(ZplayLogo.brandRed, const Color(0xFFF04E3C));
  });
}
