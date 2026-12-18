/// The one object that says which side-panel tab is open and which control to
/// hand focus back to when it closes.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zplay/widgets/player/player_panel.dart';
import 'package:zplay/widgets/player/player_panel_controller.dart';

void main() {
  testWidgets('open sets the tab and notifies once', (tester) async {
    final c = PlayerPanelController();
    addTearDown(c.dispose);
    var calls = 0;
    c.addListener(() => calls++);
    expect(c.isOpen, isFalse);
    c.open(PlayerPanelTab.audio);
    expect(c.tab, PlayerPanelTab.audio);
    expect(c.isOpen, isTrue);
    expect(calls, 1);
  });

  testWidgets('select while open changes the tab and keeps the opener',
      (tester) async {
    final c = PlayerPanelController();
    addTearDown(c.dispose);
    final opener = FocusNode();
    addTearDown(opener.dispose);
    c.open(PlayerPanelTab.speed, opener: opener);
    c.select(PlayerPanelTab.sources);
    expect(c.tab, PlayerPanelTab.sources);
    expect(c.takeOpener(), same(opener));
  });

  testWidgets('close clears the tab and notifies', (tester) async {
    final c = PlayerPanelController();
    addTearDown(c.dispose);
    c.open(PlayerPanelTab.speed);
    var calls = 0;
    c.addListener(() => calls++);
    c.close();
    expect(c.tab, isNull);
    expect(c.isOpen, isFalse);
    expect(calls, 1);
    c.close();
    expect(calls, 1, reason: 'closing a closed panel is not a change');
  });

  testWidgets('takeOpener returns the node focused at open and clears it',
      (tester) async {
    final node = FocusNode();
    addTearDown(node.dispose);
    await tester.pumpWidget(
      MaterialApp(home: Focus(focusNode: node, child: const SizedBox())),
    );
    node.requestFocus();
    await tester.pump();
    final c = PlayerPanelController();
    addTearDown(c.dispose);
    c.open(PlayerPanelTab.picture);
    expect(c.takeOpener(), same(node));
    expect(c.takeOpener(), isNull);
  });

  testWidgets('open with an explicit opener prefers it', (tester) async {
    final focused = FocusNode();
    final explicit = FocusNode();
    addTearDown(focused.dispose);
    addTearDown(explicit.dispose);
    await tester.pumpWidget(
      MaterialApp(home: Focus(focusNode: focused, child: const SizedBox())),
    );
    focused.requestFocus();
    await tester.pump();
    final c = PlayerPanelController();
    addTearDown(c.dispose);
    c.open(PlayerPanelTab.picture, opener: explicit);
    expect(c.takeOpener(), same(explicit));
  });

  testWidgets('the episodes season survives a close', (tester) async {
    final c = PlayerPanelController();
    addTearDown(c.dispose);
    expect(c.episodesSeason, isNull);
    c.episodesSeason = 3;
    c.open(PlayerPanelTab.episodes);
    c.close();
    expect(c.episodesSeason, 3);
  });

  testWidgets('select and close drop a stale back claim', (tester) async {
    final c = PlayerPanelController();
    addTearDown(c.dispose);
    c.open(PlayerPanelTab.subtitles);
    c.backClaim = () {};
    c.select(PlayerPanelTab.picture);
    expect(c.handleBack(), isFalse);
    c.backClaim = () {};
    c.close();
    expect(c.handleBack(), isFalse);
  });
}
