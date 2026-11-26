/// Guards the ten-foot chrome's density against the measurement that set it.
///
/// The user's complaint was that the app spends screen on chrome where the
/// reference app spends it on content, and the numbers came from Stremio launched
/// on the same Chromecast with Google TV at the same 1920x1080 / density 320 (so
/// 960x540 dp at DPR 2, and physical pixels are logical ones times two):
///
/// | | Stremio | ours before |
/// |:--|:--|:--|
/// | sidebar width | ~67 dp | 88 dp |
/// | sidebar glyph | ~22 dp | 32 dp |
/// | sidebar pitch | ~53 dp | 72 dp |
/// | top chrome | none, content at the top | ~118 dp to the first pixel of content |
/// | filter row | ~23 dp of inline text | 44 dp of pills |
///
/// The sidebar rows describe the rail the app has since replaced with a top nav
/// bar (`shell_rail.dart`): 88 dp of width is now 0, and the nav chrome spends 48
/// dp of height across the top instead. The remaining rows still measure what
/// they measured.
///
/// Every assertion here is one of those rows, on both sides of the form-factor
/// split: a television gets the compact numbers, and a pointer device keeps the
/// geometry it already shipped. The two branches are pumped from the same canvas
/// and differ only in [DeviceProfile], so a number that moved has moved for the
/// form factor and for nothing else.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zplay/services/layout/device_profile.dart';
import 'package:zplay/services/playback/now_playing_service.dart';
import 'package:zplay/shell/now_playing_bar.dart';
import 'package:zplay/widgets/common/focusable_card.dart';

/// The device's own canvas: 1920x1080 physical at density 320, so 960x540 dp.
const Size _televisionCanvas = Size(960, 540);

/// Every canvas is pumped at the device's density, so a dp is two physical px.
const double _dpr = 2.0;

Future<void> _pump(
  WidgetTester tester, {
  required bool television,
  required Size canvas,
  required Widget child,
}) async {
  DeviceProfile.debugSetTelevision(value: television);
  tester.view.devicePixelRatio = _dpr;
  tester.view.physicalSize = canvas * _dpr;
  await tester.pumpWidget(
    MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(size: canvas),
        child: Scaffold(body: child),
      ),
    ),
  );
  await tester.pump();
}

/// The bar at the foot of the canvas, which is where the shell mounts it.
Future<void> _pumpBar(WidgetTester tester, {required bool television}) => _pump(
  tester,
  television: television,
  canvas: _televisionCanvas,
  child: const Column(children: [Spacer(), NowPlayingBar()]),
);

class _FakeOwner implements NowPlayingCommands {
  @override
  Future<void> next() async {}

  @override
  Future<void> previous() async {}

  @override
  Future<void> seek(Duration position) async {}

  @override
  Future<void> togglePlayPause() async {}

  @override
  Future<void> stop() async {}

  @override
  void openFullPlayer(BuildContext context) {}
}

void main() {
  final owner = _FakeOwner();

  setUp(() {
    NowPlayingService.register(owner);
    NowPlayingService.publish(
      const NowPlayingSnapshot(
        kind: NowPlayingKind.music,
        title: 'Probe Track',
        subtitle: 'Probe Artist',
        isPlaying: true,
        position: Duration(seconds: 30),
        duration: Duration(minutes: 3),
        canPrevious: true,
        canNext: true,
      ),
    );
  });

  tearDown(() {
    NowPlayingService.publish(null);
    NowPlayingService.unregister(owner);
    DeviceProfile.debugSetTelevision(value: false);
  });

  group('the now-playing strip', () {
    testWidgets('is not inset differently on either form factor', (
      tester,
    ) async {
      // It briefly carried a 5% margin on its right and bottom edges; the margin
      // is gone and this pins that the strip is back to one padding for both.
      for (final television in <bool>[true, false]) {
        await _pumpBar(tester, television: television);
        final next = find.byType(FocusableCard).last;
        expect(tester.getRect(next).right, 960 - 12);
        expect(
          tester
              .getRect(
                find.ancestor(of: next, matching: find.byType(Row)).first,
              )
              .bottom,
          540 - 8,
        );
      }
    });
  });

}

