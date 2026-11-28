library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zplay/models/iptv/m3u_models.dart';
import 'package:zplay/pages/iptv/iptv_playlists_tab.dart';
import 'package:zplay/services/iptv/iptv_controller.dart';
import 'package:zplay/services/iptv/m3u_store.dart';

M3uPlaylist _playlist() => const M3uPlaylist(
      id: 'p1',
      name: 'My list',
      sourceUrl: 'https://example.com/list.m3u',
      addedAt: 1,
      updatedAt: 1,
      channels: [
        M3uChannel(name: 'One', url: 'https://example.com/1.m3u8'),
        M3uChannel(name: 'Two', url: 'https://example.com/2.m3u8'),
      ],
    );

Future<void> _pump(
  WidgetTester tester, {
  required List<M3uPlaylist> playlists,
}) async {
  SharedPreferences.setMockInitialValues(<String, Object>{});
  if (playlists.isNotEmpty) await M3uStore.saveAll(playlists);
  await IptvController.instance.init();
  tester.view.physicalSize = const Size(1280, 1200);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    const MaterialApp(
      home: Scaffold(
        body: SizedBox(height: 1000, child: IptvPlaylistsTab(topInset: 80)),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a saved playlist shows its source and channel count',
      (tester) async {
    await _pump(tester, playlists: [_playlist()]);

    expect(find.text('My list'), findsOneWidget);
    expect(find.text('https://example.com/list.m3u'), findsOneWidget);
    expect(find.text('2 channels'), findsOneWidget);
  });

  testWidgets('both add buttons open their forms', (tester) async {
    await _pump(tester, playlists: const []);

    await tester.tap(find.text('Add from URL'));
    await tester.pumpAndSettle();
    expect(find.text('Playlist URL'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Paste M3U'));
    await tester.pumpAndSettle();
    expect(find.text('M3U contents'), findsOneWidget);
  });

  testWidgets('delete all asks first and clears the list', (tester) async {
    await _pump(tester, playlists: [_playlist()]);

    await tester.tap(find.text('Delete all'));
    await tester.pumpAndSettle();
    expect(find.text('Delete all playlists?'), findsOneWidget);
    await tester.tap(find.text('Delete').last);
    await tester.pumpAndSettle();
    expect(find.text('No playlists'), findsOneWidget);
  });
}
