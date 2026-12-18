import 'package:flutter/material.dart';

/// The ZPlay 2.0 mark, drawn rather than loaded.
///
/// Matches `assets/branding/zplay/mark.svg`: a near-black rounded tile, a play
/// triangle filled and stroked with a coral-to-amber gradient, and a Z cut out
/// of the triangle so the tile shows through. Painting it keeps the in-app mark
/// identical to the brand assets at any size.
class ZplayLogo extends StatelessWidget {
  /// The brand red every platform icon is drawn in (`assets/icon.png`,
  /// `assets/branding/zplay/mark.svg`): #F04E3C.
  static const Color brandRed = Color(0xFFF04E3C);

  const ZplayLogo({super.key, this.size = 24});

  /// The width and height of the mark. All internal geometry is proportional to
  /// the 128x128 viewBox of `mark.svg`.
  final double size;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: const CustomPaint(painter: _ZplayLogoPainter()),
    );
  }

  /// The rounded tile, in the mark's own coordinates scaled to [size].
  static Path tilePath(Size size) {
    final s = size.width / 128;
    return Path()
      ..addRRect(
        RRect.fromLTRBR(12 * s, 12 * s, 116 * s, 116 * s, Radius.circular(28 * s)),
      );
  }

  /// The play triangle, in the mark's own coordinates scaled to [size].
  static Path trianglePath(Size size) {
    final s = size.width / 128;
    return Path()
      ..moveTo(40 * s, 27.5 * s)
      ..lineTo(100.5 * s, 64 * s)
      ..lineTo(40 * s, 100.5 * s)
      ..close();
  }

  /// The Z cut-out, in the mark's own coordinates scaled to [size].
  ///
  /// Public and static so a test can read the *shape* rather than a rendered
  /// image. It runs top-left, top-right, bottom-left, bottom-right; mirrored,
  /// the diagonal would turn the Z into an S.
  static Path glyphPath(Size size) {
    final s = size.width / 128;
    return Path()
      ..moveTo(48 * s, 51 * s)
      ..lineTo(70 * s, 51 * s)
      ..lineTo(48 * s, 77 * s)
      ..lineTo(70 * s, 77 * s);
  }
}

class _ZplayLogoPainter extends CustomPainter {
  const _ZplayLogoPainter();

  static const Color _tile = Color(0xFF0D0D0F);
  static const Color _amber = Color(0xFFFF8A3D);

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 128;

    canvas.drawPath(ZplayLogo.tilePath(size), Paint()..color = _tile);

    final triangle = ZplayLogo.trianglePath(size);
    // In the SVG the gradient uses objectBoundingBox units over the triangle:
    // (0.15, 0.1) to (0.9, 0.95), which in Alignment terms is (-0.7, -0.8) to
    // (0.8, 0.9).
    final shader = const LinearGradient(
      begin: Alignment(-0.7, -0.8),
      end: Alignment(0.8, 0.9),
      colors: <Color>[_amber, ZplayLogo.brandRed],
    ).createShader(triangle.getBounds());

    // Paint the triangle into a layer so the Z can clear a real hole in it,
    // revealing the tile underneath.
    canvas.saveLayer(Offset.zero & size, Paint());
    canvas.drawPath(triangle, Paint()..shader = shader);
    canvas.drawPath(
      triangle,
      Paint()
        ..shader = shader
        ..style = PaintingStyle.stroke
        ..strokeWidth = 7 * s
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.drawPath(
      ZplayLogo.glyphPath(size),
      Paint()
        ..blendMode = BlendMode.clear
        ..style = PaintingStyle.stroke
        ..strokeWidth = 10 * s
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ZplayLogoPainter oldDelegate) => false;
}
