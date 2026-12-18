/// Home's background choice: the ambient light by default, the custom wallpaper
/// when one is set, and plain black when ambient lights are switched off.
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zplay/pages/home/home_page.dart';
import 'package:zplay/services/addon/addon_manager.dart';
import 'package:zplay/services/home/home_page_settings.dart';
import 'package:zplay/services/layout/form_factor.dart';
import 'package:zplay/services/metadata/metadata_service.dart';
import 'package:zplay/services/theme/custom_background_service.dart';
import 'package:zplay/shell/app_shell_scope.dart';
import 'package:zplay/widgets/common/ambient_light.dart';
import 'package:zplay/widgets/common/animated_ambient_background.dart';

String _catalogJson(int count, String type) {
  return jsonEncode({
    'metas': [
      for (var i = 0; i < count; i++)
        {
          'id': 'tt-ambient-$type-$i',
          'name': 'Ambient $i',
          'type': type,
          'releaseInfo': '2024',
          'poster': 'https://example.invalid/p$i.jpg',
        },
    ],
  });
}

class _RouteCatalogs extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final url = request.url;
    final type = url.queryParameters['type'] ?? 'movie';
    final body = url.path.contains('/catalog/') ? _catalogJson(4, type) : null;
    return http.StreamedResponse(
      body == null
          ? const Stream<List<int>>.empty()
          : Stream.value(utf8.encode(body)),
      body == null ? 503 : 200,
      request: request,
    );
  }
}

final String _probeAddon = jsonEncode([
  {
    'id': 'com.probe.stremio',
    'baseUrl': 'https://v3-cinemeta.strem.io',
    'enabled': true,
    'enableCatalogs': true,
    'name': 'Probe',
    'manifest': {
      'id': 'com.probe.stremio',
      'name': 'Probe',
      'version': 'v1.0.0',
      'description': 'test',
      'catalogs': [
        {'type': 'movie', 'id': 'zplay-probe-movies', 'name': 'Probe Movies'},
      ],
    },
  },
]);

AppShellController _shellReportingHome() {
  final slot = ValueNotifier(ShellSlot.home);
  return AppShellController(
    current: slot,
    onSelect: (next) {
      slot.value = next;
      return true;
    },
    formFactor: () => FormFactor.television,
  );
}

Future<void> _mountHome(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1920, 1080);
  tester.view.devicePixelRatio = 2.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(
    MaterialApp(
      home: AppShellScope(
        controller: _shellReportingHome(),
        child: const Scaffold(body: HomePage()),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(seconds: 2));
  await tester.pump(const Duration(milliseconds: 500));
  await tester.pump(const Duration(milliseconds: 600));
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'zplay_p2p_warning_never_show': true,
    });
    AddonManager.readStoredForTesting = () async => _probeAddon;
    await AddonManager.instance.reload();
    DeviceProfile.debugSetTelevision(value: true);
    MetadataService.client = _RouteCatalogs();
    HomePageSettings.heroAutoRotate.value = false;
    HomePageSettings.enableAmbientLights.value = true;
    CustomBackgroundService.notifier.value = const CustomBackgroundData();
  });

  tearDown(() {
    AddonManager.readStoredForTesting = null;
    DeviceProfile.debugSetTelevision(value: false);
    HomePageSettings.heroAutoRotate.value = true;
    HomePageSettings.enableAmbientLights.value = true;
    CustomBackgroundService.notifier.value = const CustomBackgroundData();
    MetadataService.clearCache();
    MetadataService.client = http.Client();
  });

  testWidgets('ambient lights replace the old orbs when no wallpaper is set', (
    tester,
  ) async {
    await _mountHome(tester);

    expect(find.byType(Ambient), findsOneWidget);
    expect(find.byType(AnimatedAmbientBackground), findsNothing);
  });

  testWidgets('a custom wallpaper wins over the ambient light', (tester) async {
    CustomBackgroundService.notifier.value = const CustomBackgroundData(
      imageUrl: 'https://example.invalid/wallpaper.jpg',
    );
    await _mountHome(tester);

    expect(find.byType(Ambient), findsNothing);
    expect(find.byType(AnimatedAmbientBackground), findsOneWidget);
  });

  testWidgets('ambient lights off leaves the page on its plain black', (
    tester,
  ) async {
    HomePageSettings.enableAmbientLights.value = false;
    await _mountHome(tester);

    expect(find.byType(Ambient), findsNothing);
    expect(find.byType(AnimatedAmbientBackground), findsOneWidget);
  });
}
