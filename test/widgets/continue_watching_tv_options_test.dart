import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:zplay/models/continue_watching/continue_watching_item.dart';
import 'package:zplay/services/continue_watching/continue_watching_service.dart';
import 'package:zplay/services/layout/device_profile.dart';
import 'package:zplay/widgets/home/continue_watching_slider.dart';

import '../dpad/support/focus_probe.dart';

/// On a television the Continue Watching card's corner icons (details,
/// remove) cannot be reached - a remote lands on the card, never on a 22 dp
/// icon inside it. The card takes those actions itself: holding OK, or the
/// Menu key, opens an options panel a remote can walk.
void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    DeviceProfile.debugSetTelevision(value: true);
    ContinueWatchingService.activeItems.value = [
      ContinueWatchingItem(
        id: 'probe',
        title: 'Probe Show',
        type: 'movie',
        positionSeconds: 2520,
        totalDurationSeconds: 6000,
        lastWatchedAt: DateTime(2024),
        isTorrent: false,
      ),
    ];
  });

  tearDown(() {
    DeviceProfile.debugSetTelevision(value: false);
    ContinueWatchingService.activeItems.value = const [];
  });

  Future<FocusNode> focusCard(WidgetTester tester) async {
    await tester.pumpWidget(
      dpadHost(
        const Scaffold(
          body: SizedBox(
            width: 900,
            height: 420,
            child: ContinueWatchingSlider(),
          ),
        ),
      ),
    );
    await tester.pump();
    await enterRemoteMode(tester);
    final node = focusNodeOf(tester, find.text('Probe Show'));
    node.requestFocus();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    return node;
  }

  testWidgets('the focused card says how to reach its options', (tester) async {
    await focusCard(tester);
    expect(find.text('Hold OK for options'), findsOneWidget);
    // The unreachable corner icons are not drawn on a television.
    expect(find.byTooltip('Remove from Continue Watching'), findsNothing);
  });

  // PRODUCT-SUSPECT: lib/widgets/home/continue_watching_slider.dart still opens options from a custom
  // FocusNode.onKeyEvent (_cardNode); FocusableWrapper owns the node's key handling now, so hold-OK never
  // reaches _showOptions. The card needs onLongPress: _showOptions (and enableLongPress) on its FocusableCard.
  testWidgets('holding OK opens the options instead of resuming', (
    tester,
  ) async {
    await focusCard(tester);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(
      find.text('Remove from Continue Watching'),
      findsNothing,
      reason: 'a press is not a hold until the remote starts repeating',
    );
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.select);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
    await tester.pump();

    expect(find.text('Resume'), findsOneWidget);
    expect(find.text('View details'), findsOneWidget);
    expect(find.text('Remove from Continue Watching'), findsOneWidget);
  });

  // PRODUCT-SUSPECT: same cause as the hold-OK test (Menu key handled in _cardNode.onKeyEvent, not wired to onLongPress).
  testWidgets('the Menu key opens the options too, and Back closes them', (
    tester,
  ) async {
    await focusCard(tester);

    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Remove from Continue Watching'), findsOneWidget);

    await tester.sendKeyEvent(
      LogicalKeyboardKey.goBack,
      physicalKey: PhysicalKeyboardKey.digit3,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Remove from Continue Watching'), findsNothing);
  });
}
