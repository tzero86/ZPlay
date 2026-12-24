/// Mounts the real shell the way the app does (input tracker + root D-pad layer) on the 960x540 dp TV
/// canvas, with a scripted catalogue so nothing touches the network.
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zplay/dpad/dpad_host.dart';
import 'package:zplay/dpad/input_mode_tracker.dart';
import 'package:zplay/services/addon/addon_manager.dart';
import 'package:zplay/services/home/home_page_settings.dart';
import 'package:zplay/services/layout/device_profile.dart';
import 'package:zplay/services/metadata/metadata_service.dart';
import 'package:zplay/services/playback/now_playing_service.dart';
import 'package:zplay/shell/app_shell.dart';

const Size _canvas = Size(960, 540);
const double _dpr = 2.0;
const String _addonHost = 'chrome-probe.test';

/// One addon with one auto-loading `movie` catalog. Every item carries a poster,
/// so `visibleHomeSections` keeps the rails and the page has the See All link and
/// the cards these tests move between.
String _storedAddons() => jsonEncode([
  {
    'baseUrl': 'https://$_addonHost',
    'enabled': true,
    'enableCatalogs': true,
    'enableSearch': true,
    'enableSubtitles': true,
    'enableStreams': true,
    'manifest': {
      'id': 'org.zplay.chromeprobe',
      'name': 'Chrome Probe',
      'version': '1.0.0',
      'resources': ['catalog', 'meta'],
      'types': ['movie'],
      'catalogs': [
        {'type': 'movie', 'id': 'popular', 'name': 'Popular'},
      ],
    },
  },
]);

String _catalogBody() => jsonEncode({
  'metas': [
    for (var i = 0; i < 24; i++)
      {
        'id': 'ttchrome${i.toString().padLeft(6, '0')}',
        'name': 'Chrome Title ${i + 1}',
        'type': 'movie',
        'poster': 'https://$_addonHost/poster/$i.jpg',
      },
  ],
});

class _SilentOwner implements NowPlayingCommands {
  @override
  Future<void> togglePlayPause() async {}

  @override
  Future<void> next() async {}

  @override
  Future<void> previous() async {}

  @override
  Future<void> seek(Duration position) async {}

  @override
  Future<void> stop() async {}

  @override
  void openFullPlayer(BuildContext context) {}
}

final _owner = _SilentOwner();

/// Call from `setUp`.
Future<void> tvShellSetUp() async {
  SharedPreferences.setMockInitialValues(<String, Object>{
    'zplay_p2p_warning_never_show': true,
  });
  MetadataService.client = MockClient((request) async {
    if (request.url.path.contains('/catalog/')) {
      return http.Response(_catalogBody(), 200);
    }
    return http.Response(jsonEncode(<String, Object?>{}), 200);
  });
  MetadataService.clearCache();
  NowPlayingService.register(_owner);
  HomePageSettings.heroAutoRotate.value = false;
  HomePageSettings.enableSimilar.value = false;
  HomePageSettings.enableWatchingSimilar.value = false;
  HomePageSettings.enableTraktRecommendations.value = false;
  HomePageSettings.enableSimklRecommendations.value = false;
  AddonManager.readStoredForTesting = () async => _storedAddons();
  await AddonManager.instance.reload();
}

/// Call from `tearDown`.
void tvShellTearDown() {
  NowPlayingService.unregister(_owner);
  HomePageSettings.heroAutoRotate.value = true;
  HomePageSettings.enableSimilar.value = true;
  HomePageSettings.enableWatchingSimilar.value = true;
  HomePageSettings.enableTraktRecommendations.value = true;
  HomePageSettings.enableSimklRecommendations.value = true;
  MetadataService.client = http.Client();
  MetadataService.clearCache();
  AddonManager.readStoredForTesting = null;
  DeviceProfile.debugSetTelevision(value: false);
}

/// The shell on a television, with a remote in charge.
Future<void> pumpTvShell(WidgetTester tester) async {
  DeviceProfile.debugSetTelevision(value: true);
  tester.view.devicePixelRatio = _dpr;
  tester.view.physicalSize = _canvas * _dpr;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final key = GlobalKey<NavigatorState>();
  await tester.pumpWidget(
    InputModeTracker(
      child: MaterialApp(
        navigatorKey: key,
        builder: dpadBuilder(key),
        home: const AppShell(),
      ),
    ),
  );
  await tester.pump(const Duration(seconds: 3));
  await tester.pump(const Duration(seconds: 3));
  InputModeTracker.reportNonPointerInput();
  await tester.pump();
}

Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 400));
}

String describeFocus() {
  final node = FocusManager.instance.primaryFocus;
  if (node == null) return '<no focus>';
  final r = node.rect;
  return '${node.debugLabel ?? node.context?.widget.runtimeType} at ${r.left.toStringAsFixed(0)},${r.top.toStringAsFixed(0)} ${r.width.toStringAsFixed(0)}x${r.height.toStringAsFixed(0)}';
}
