import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:zplay/pages/settings/builtin_providers_settings_page.dart';
import 'package:zplay/services/scraper/builtin_providers_settings_service.dart';
import 'package:zplay/services/scraper/provider_health.dart';

const _pausedLabel = 'Paused - not finding anything lately';

Future<void> _benchFirstProvider() async {
  final provider = BuiltinProvidersSettingsService.defaultProviders.first;
  for (var i = 0; i < 5; i++) {
    ProviderHealth.recordResult(provider.id, foundStreams: false, playable: false);
  }
  await ProviderHealth.save();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await ProviderHealth.load();
    final service = BuiltinProvidersSettingsService.instance;
    await service.init();
    await service.resetToDefault();
    await service.setMode(BuiltinProvidersMode.customMode);
  });

  testWidgets('benched provider shows paused indicator and Try again clears it',
      (tester) async {
    await _benchFirstProvider();
    final provider = BuiltinProvidersSettingsService.defaultProviders.first;
    expect(ProviderHealth.isBenched(provider.id), isTrue);

    await tester.pumpWidget(
      const MaterialApp(home: BuiltinProvidersSettingsPage()),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text(_pausedLabel), findsOneWidget);

    final tryAgain = find.text('Try again');
    expect(tryAgain, findsOneWidget);
    await tester.tap(tryAgain);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text(_pausedLabel), findsNothing);
    expect(ProviderHealth.isBenched(provider.id), isFalse);
  });

}
