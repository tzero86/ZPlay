library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zplay/models/iptv/iptv_models.dart';
import 'package:zplay/pages/iptv/iptv_channel_sheet.dart';
import 'package:zplay/services/iptv/hardcoded_channels.dart';
import 'package:zplay/services/iptv/iptv_controller.dart';
import 'package:zplay/services/iptv/iptv_network.dart';
import 'package:zplay/services/iptv/iptv_storage.dart';

void main() {
  final originalProbe = IptvAliveChecker.probeOverride;

  tearDown(() {
    IptvAliveChecker.probeOverride = originalProbe;
  });

  testWidgets('stale saved feeds are re-probed and marked working', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    const portal = IptvPortal(
      url: 'http://panel.test',
      username: 'user',
      password: 'pass',
      source: 'Saved',
    );
    const hit = ChannelHit(
      portal: VerifiedPortal(
        portal: portal,
        name: 'Saved panel',
        expiry: '',
        maxConnections: '',
        activeConnections: '',
      ),
      stream: IptvStream(
        streamId: '123',
        name: 'F1 feed',
        icon: '',
        categoryId: '',
        containerExt: 'ts',
        kind: 'live',
      ),
      streamUrl: 'http://panel.test/live/user/pass/123.ts',
    );
    await IptvChannelResultsStore.save('f1', [hit]);
    await IptvAliveStore.save(
      portal.key,
      AliveSnapshot(
        checkedAt:
            DateTime.now().millisecondsSinceEpoch -
            const Duration(days: 2).inMilliseconds,
        aliveIds: const <String>{},
      ),
    );
    await IptvController.instance.init();
    IptvAliveChecker.probeOverride = (url) async => true;

    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: IptvChannelSheet(channel: HardcodedChannels.byId('f1')!),
        ),
      ),
    );
    await tester.pump();

    AliveSnapshot? fresh;
    for (var frame = 0; frame < 60; frame++) {
      fresh = await IptvAliveStore.load(portal.key);
      if (IptvAliveStore.isFresh(fresh) && fresh!.aliveIds.contains('123')) {
        break;
      }
      await tester.pump(const Duration(milliseconds: 20));
    }

    expect(IptvAliveStore.isFresh(fresh), isTrue);
    expect(fresh!.aliveIds, contains('123'));
    expect(find.text('ALIVE'), findsWidgets);
  });
}
