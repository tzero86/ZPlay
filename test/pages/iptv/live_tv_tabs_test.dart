library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zplay/pages/iptv/iptv_channels_tab.dart';
import 'package:zplay/pages/iptv/iptv_playlists_tab.dart';
import 'package:zplay/pages/iptv/iptv_portals_tab.dart';
import 'package:zplay/pages/iptv/iptv_page.dart';
import 'package:zplay/pages/iptv/matches/matches_tab.dart';
import 'package:zplay/pages/iptv/widgets/iptv_tab_strip.dart';
import 'package:zplay/services/iptv/iptv_settings.dart';
import 'package:zplay/services/theme/glass_settings.dart';
import 'package:zplay/widgets/common/focusable_card.dart';

Future<void> _pumpPage(
  WidgetTester tester, {
  Size size = const Size(1280, 2000),
}) async {
  SharedPreferences.setMockInitialValues(<String, Object>{
    'pt_iptv_verified_portals': jsonEncode([
      {
        'url': 'http://panel.example:8080',
        'username': 'john',
        'password': 'secret',
        'source': 'test',
        'name': 'Test panel',
        'expiry': '',
        'max': '1',
        'active': '0',
      },
    ]),
  });
  IptvSettings.visibleCategories.value = List<String>.from(
    IptvSettings.defaultCategories,
  );
  IptvSettings.enableSpotlight.value = false;
  final glassWasEnabled = GlassSettings.enabled.value;
  GlassSettings.enabled.value = false;
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(() {
    GlassSettings.enabled.value = glassWasEnabled;
    IptvSettings.visibleCategories.value = List<String>.from(
      IptvSettings.defaultCategories,
    );
    IptvSettings.enableSpotlight.value = true;
  });

  await tester.pumpWidget(const MaterialApp(home: IptvPage()));
  await tester.pump();
}

Future<void> _pickTab(WidgetTester tester, String label) async {
  // The chip label is ZplayType.label (~13 px); a tab body's own heading is
  // much larger, so size keeps the finder on the strip.
  final chip = find.byWidgetPredicate(
    (widget) =>
        widget is Text &&
        (widget.data ?? '').startsWith(label) &&
        (widget.style?.fontSize ?? 99) < 16,
    skipOffstage: false,
  );
  await tester.tap(chip.first);
  await tester.pump();
}

void main() {
  setUp(IptvPage.resetSessionTab);

  testWidgets('Matches is the landing tab', (tester) async {
    await _pumpPage(tester);

    expect(find.byType(MatchesTab), findsOneWidget);
    expect(find.byType(IptvChannelsTab), findsNothing);
  });

  testWidgets('switching tabs shows each body and keeps Channels alive',
      (tester) async {
    await _pumpPage(tester);
    await _pickTab(tester, 'Channels');

    expect(find.byType(IptvChannelsTab), findsOneWidget);
    expect(find.byType(MatchesTab, skipOffstage: false), findsOneWidget);

    await _pickTab(tester, 'Portals');
    expect(find.byType(IptvPortalsTab), findsOneWidget);
    // IndexedStack keeps the heavy Channels tab mounted so its health snapshot
    // and rails do not reload on every tab switch.
    expect(
      find.byType(IptvChannelsTab, skipOffstage: false),
      findsOneWidget,
    );

    await _pickTab(tester, 'Playlists');
    expect(find.byType(IptvPlaylistsTab), findsOneWidget);
  });

  testWidgets('the four-tab chrome fits a 1280x720 window', (tester) async {
    await _pumpPage(tester, size: const Size(1280, 720));

    expect(find.byType(IptvTabStrip), findsOneWidget);
    expect(find.byType(MatchesTab), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the app bar Sources button selects the Portals tab',
      (tester) async {
    await _pumpPage(tester);

    final button = find.ancestor(
      of: find.byTooltip('Manage Portals & Playlists'),
      matching: find.byType(FocusableCard),
    );
    expect(button, findsOneWidget);
    await tester.tap(button);
    await tester.pump();

    expect(find.byType(IptvPortalsTab), findsOneWidget);
  });
}
