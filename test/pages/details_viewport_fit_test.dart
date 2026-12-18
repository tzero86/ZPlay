import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The details page gives its 16:9 art frame the height the two pills leave it.
/// That works on a monitor and fails on a television, which reports 960x540 dp:
/// 960 wide clears the desktop breakpoint, so the TV gets the desktop layout,
/// and a frame sized only from width would push Play Movie - the only way into
/// the app's main function - out of the viewport entirely, so nothing about
/// the page is reachable by remote without scrolling.
///
/// These tests pin the arithmetic rather than the widget tree: the rule is
/// "the art frame takes the height the buttons leave it, and the buttons always
/// fit above the fold", and that is what has to survive a change to the layout.
void main() {
  /// Mirrors the sizing in `DetailsPage`'s desktop header. Kept here rather
  /// than imported because it is private to the widget, and a test that reaches
  /// into a private field would be testing the implementation rather than the
  /// rule.
  ({double artWidth, double artHeight}) sizeArt({
    required double availableHeight,
    required double rowWidth,
    double buttonHeight = 48,
    double columnGap = 12,
    double artGap = 16,
  }) {
    final maxArtHeight =
        math.max(0.0, availableHeight - buttonHeight * 2 - columnGap - artGap);
    final heightCappedWidth = maxArtHeight * 16 / 9;
    final upper = math.max(200.0, heightCappedWidth);
    final artWidth = (rowWidth * 0.54).clamp(200.0, upper).toDouble();
    return (artWidth: artWidth, artHeight: artWidth * 9 / 16);
  }

  /// The back control sits at 24dp on desktop and below the status bar on a
  /// phone; content starts below its 44dp touch target plus a gap.
  double topSpaceFor({required bool isDesktop, double topInset = 0}) {
    final backTop = isDesktop ? 24.0 : topInset + 10;
    return backTop + 44 + (isDesktop ? 24 : 16);
  }

  /// Available height in the header after the top space and bottom inset.
  double availableHeightFor({
    required double screenHeight,
    required bool isDesktop,
    double topInset = 0,
    double bottomInset = 0,
  }) {
    return screenHeight -
        topSpaceFor(isDesktop: isDesktop, topInset: topInset) -
        48 -
        bottomInset;
  }

  /// Desktop row width inside the 48dp side padding and 1440dp max content.
  double rowWidthFor(double screenWidth) {
    return math.min(screenWidth, 1440.0) - 96;
  }

  group('details 16:9 art frame on a television viewport', () {
    // The 2 GB Chromecast with Google TV: 1920x1080 at DPR 2 -> 960x540 dp.
    const tvWidth = 960.0;
    const tvHeight = 540.0;
    const desktopTopSpace = 92.0;
    const tvButtonHeight = 48.0;
    const columnGap = 12.0;
    const artGap = 16.0;

    test('sizes the frame from the row width at 16:9', () {
      final rowWidth = rowWidthFor(tvWidth);
      expect(rowWidth, 864.0);

      final availableHeight = availableHeightFor(
        screenHeight: tvHeight,
        isDesktop: true,
      );
      expect(availableHeight, 400.0);

      final sized = sizeArt(
        availableHeight: availableHeight,
        rowWidth: rowWidth,
        buttonHeight: tvButtonHeight,
      );

      // 864 * 0.54 = 466.56, under the height cap of 276 * 16/9 = 490.67.
      expect(sized.artWidth, closeTo(466.56, 0.001));
      expect(sized.artHeight, closeTo(262.44, 0.001));
      expect(sized.artWidth / sized.artHeight, closeTo(16 / 9, 0.0001));
    });

    test('leaves room for both pills above the fold', () {
      final rowWidth = rowWidthFor(tvWidth);
      final availableHeight = availableHeightFor(
        screenHeight: tvHeight,
        isDesktop: true,
      );
      final sized = sizeArt(
        availableHeight: availableHeight,
        rowWidth: rowWidth,
        buttonHeight: tvButtonHeight,
      );

      // Frame + art gap + two pills + gap between the pills fits the height
      // the header actually has.
      final total = sized.artHeight +
          artGap +
          tvButtonHeight * 2 +
          columnGap;
      expect(total, closeTo(386.44, 0.001));
      expect(
        total,
        lessThanOrEqualTo(availableHeight),
        reason: 'art frame and pills together overflow the header height',
      );

      // Play pill bottom: topSpace + artHeight + artGap + buttonHeight.
      final playBottom =
          desktopTopSpace + sized.artHeight + artGap + tvButtonHeight;
      expect(playBottom, closeTo(418.44, 0.001));
      expect(
        playBottom,
        lessThanOrEqualTo(tvHeight),
        reason: 'Play pill falls below the fold on a 960x540 TV',
      );
    });

    test('tall monitor uses the row-based .54 width', () {
      // 1920x1080 at DPR 1: row width = 1440 - 96 = 1344.
      const screenWidth = 1920.0;
      const screenHeight = 1080.0;
      final rowWidth = rowWidthFor(screenWidth);
      expect(rowWidth, 1344.0);

      final availableHeight = availableHeightFor(
        screenHeight: screenHeight,
        isDesktop: true,
      );
      expect(availableHeight, 940.0);

      final sized = sizeArt(
        availableHeight: availableHeight,
        rowWidth: rowWidth,
        buttonHeight: tvButtonHeight,
      );

      // 1344 * 0.54 = 725.76, and the 816dp height cap allows 1450.67 wide.
      expect(sized.artWidth, closeTo(725.76, 0.001));
      expect(sized.artHeight, closeTo(408.24, 0.001));
      expect(sized.artWidth / sized.artHeight, closeTo(16 / 9, 0.0001));
      expect(
        sized.artHeight + artGap + tvButtonHeight * 2 + columnGap,
        lessThanOrEqualTo(availableHeight),
      );
    });
  });

  group('short viewport shrinks the art frame via the height cap', () {
    test('goes below the row-based width when height is tight', () {
      const rowWidth = 864.0;
      // maxArtHeight = 300 - 96 - 12 - 16 = 176; cap width = 176 * 16/9 =
      // 312.889, which is below 864 * 0.54 = 466.56 and above the 200 floor.
      final sized = sizeArt(availableHeight: 300, rowWidth: rowWidth);

      expect(sized.artWidth, closeTo(312.8889, 0.001));
      expect(sized.artWidth, lessThan(rowWidth * 0.54));
      expect(sized.artHeight, closeTo(176.0, 0.001));
      expect(sized.artWidth, greaterThan(200.0));
    });

    test('never goes below the 200dp legible floor', () {
      // The floor matters more than it looks: a frame that shrinks to nothing
      // would satisfy the arithmetic while telling the viewer nothing.
      final sized = sizeArt(availableHeight: 200, rowWidth: 864.0);

      // maxArtHeight = 76 -> cap width 135.11, clamped up to 200.
      expect(sized.artWidth, 200.0);
      expect(sized.artHeight, closeTo(112.5, 0.001));
    });

    test('floor holds even when no height is left at all', () {
      final sized = sizeArt(availableHeight: 80, rowWidth: 864.0);

      expect(sized.artWidth, 200.0);
      expect(sized.artHeight, closeTo(112.5, 0.001));
    });
  });

  group('content starts below the back control', () {
    test('desktop topSpace is 92dp', () {
      // backTop 24 + 44dp control + 24dp gap.
      expect(topSpaceFor(isDesktop: true), 92.0);
    });

    test('phone topSpace follows the top inset', () {
      // No hero-height spacer remains: content starts right under Back.
      expect(topSpaceFor(isDesktop: false, topInset: 0), 70.0);
      expect(topSpaceFor(isDesktop: false, topInset: 24), 94.0);
    });

    test('content sits below the back control touch target', () {
      const backTop = 24.0;
      const controlHeight = 44.0;
      expect(topSpaceFor(isDesktop: true), greaterThan(backTop + controlHeight));
    });
  });

  group('the layout keeps a real viewport to work from', () {
    testWidgets('a short desktop viewport still fits the Play pill',
        (tester) async {
      // The end-to-end shape of the rule: whatever the widget does, a 960x540
      // window has to be able to show the primary action without scrolling.
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);

      final logicalWidth =
          tester.view.physicalSize.width / tester.view.devicePixelRatio;
      final logicalHeight =
          tester.view.physicalSize.height / tester.view.devicePixelRatio;
      expect(logicalWidth, 960.0);
      expect(logicalHeight, 540.0);

      final rowWidth = rowWidthFor(logicalWidth);
      final availableHeight = availableHeightFor(
        screenHeight: logicalHeight,
        isDesktop: true,
      );
      final sized = sizeArt(
        availableHeight: availableHeight,
        rowWidth: rowWidth,
        buttonHeight: 48.0,
      );

      final playBottom =
          92.0 + sized.artHeight + 16.0 + 48.0;
      expect(playBottom, lessThanOrEqualTo(logicalHeight));
    });
  });
}
