/// Search on a television: the app's own keyboard, results arriving rail by rail, and focus staying
/// where the user put it.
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
import 'package:zplay/pages/search/search_page.dart';
import 'package:zplay/services/addon/addon_manager.dart';
import 'package:zplay/services/layout/device_profile.dart';
import 'package:zplay/services/metadata/metadata_service.dart';
import 'package:zplay/widgets/search/tv_on_screen_keyboard.dart';

String _addons() => jsonEncode([
  for (final i in [1, 2, 3])
    {
      'baseUrl': 'https://s$i.test',
      'enabled': true,
      'enableCatalogs': true,
      'enableSearch': true,
      'enableSubtitles': false,
      'enableStreams': false,
      'manifest': {
        'id': 'org.zplay.search$i',
        'name': 'Source $i',
        'version': '1.0.0',
        'resources': ['catalog', 'meta'],
        'types': ['movie'],
        'catalogs': [
          {
            'type': 'movie',
            'id': 'top',
            'name': 'Top $i',
            'extra': [
              {'name': 'search'},
            ],
          },
        ],
      },
    },
]);

String _body(int source) => jsonEncode({
  'metas': [
    for (var i = 0; i < 8; i++)
      {
        'id': 'tt$source${i.toString().padLeft(6, '0')}',
        'name': 'Matrix $source-$i',
        'type': 'movie',
        'poster': 'https://s$source.test/p/$i.jpg',
      },
  ],
});

FocusNode? _node(String label) => FocusManager.instance.rootScope.descendants
    .where((n) => n.debugLabel == label)
    .firstOrNull;

bool _inKeyboard(FocusNode? n) =>
    n?.context?.findAncestorWidgetOfExactType<TvOnScreenKeyboard>() != null;

Future<void> _press(WidgetTester t, LogicalKeyboardKey key) async {
  await t.sendKeyEvent(key);
  await t.pump(const Duration(milliseconds: 120));
}

void main() {
  setUp(() async {
    DeviceProfile.debugSetTelevision(value: true);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    // each source answers a search a little later than the one before: rails arrive one by one
    MetadataService.client = MockClient((request) async {
      final host = request.url.host;
      final n = int.parse(host.substring(1, 2));
      await Future<void>.delayed(Duration(milliseconds: 700 * n));
      return http.Response(_body(n), 200);
    });
    MetadataService.clearCache();
    AddonManager.readStoredForTesting = () async => _addons();
    await AddonManager.instance.reload();
  });

  tearDown(() {
    MetadataService.client = http.Client();
    MetadataService.clearCache();
    AddonManager.readStoredForTesting = null;
    DeviceProfile.debugSetTelevision(value: false);
  });

  Future<void> openKeyboardAndType(WidgetTester t, String text) async {
    t.view.devicePixelRatio = 2;
    t.view.physicalSize = const Size(1920, 1080);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final key = GlobalKey<NavigatorState>();
    await t.pumpWidget(
      InputModeTracker(
        child: MaterialApp(
          navigatorKey: key,
          builder: dpadBuilder(key),
          home: const SearchPage(),
        ),
      ),
    );
    for (var i = 0; i < 3; i++) {
      await t.pump();
    }
    InputModeTracker.reportNonPointerInput();
    await t.pump();
    final box = _node('Search field box');
    expect(box, isNotNull, reason: 'the TV search box is a focus stop');
    box!.requestFocus();
    await t.pump();
    await _press(t, LogicalKeyboardKey.select);
    await t.pump(const Duration(milliseconds: 300));
    expect(find.byType(TvOnScreenKeyboard), findsOneWidget);
    for (final c in text.split('')) {
      await t.tap(
        find
            .descendant(
              of: find.byType(TvOnScreenKeyboard),
              matching: find.text(c),
            )
            .first,
      );
      await t.pump();
    }
    InputModeTracker.reportNonPointerInput();
    await t.pump();
  }

  testWidgets(
    'rails arriving while the keyboard is open do not move focus off the key',
    (t) async {
      await openKeyboardAndType(t, 'mat');
      final onKey = FocusManager.instance.primaryFocus;
      expect(
        _inKeyboard(onKey),
        isTrue,
        reason: 'a key holds focus after opening',
      );

      // debounce (600 ms), then three sources answer at 0.7 s, 1.4 s and 2.1 s
      for (var i = 0; i < 12; i++) {
        await t.pump(const Duration(milliseconds: 400));
        expect(
          identical(FocusManager.instance.primaryFocus, onKey),
          isTrue,
          reason:
              'step $i: focus moved from the key to ${FocusManager.instance.primaryFocus?.debugLabel}',
        );
      }
      expect(
        find.text('Top 3 Movies'),
        findsOneWidget,
        reason: 'all three rails arrived',
      );
    },
  );

  testWidgets(
    'rails arriving after the keyboard closes do not move focus off a result',
    (t) async {
      await openKeyboardAndType(t, 'mat');
      // let the first rail arrive, then leave the keyboard downwards
      await t.pump(const Duration(milliseconds: 1600));
      for (
        var i = 0;
        i < 8 && _inKeyboard(FocusManager.instance.primaryFocus) ||
            find.byType(TvOnScreenKeyboard).evaluate().isNotEmpty;
        i++
      ) {
        await _press(t, LogicalKeyboardKey.arrowDown);
        await t.pump(const Duration(milliseconds: 300));
      }
      expect(
        find.byType(TvOnScreenKeyboard),
        findsNothing,
        reason: 'down off the action row closes the keyboard',
      );
      final onResult = FocusManager.instance.primaryFocus;
      expect(onResult, isNotNull);
      expect(_inKeyboard(onResult), isFalse);
      expect(
        onResult!.context?.findAncestorWidgetOfExactType<SearchPage>(),
        isNotNull,
        reason: 'focus is on the page: ${onResult.debugLabel}',
      );

      for (var i = 0; i < 10; i++) {
        await t.pump(const Duration(milliseconds: 400));
        expect(
          identical(FocusManager.instance.primaryFocus, onResult),
          isTrue,
          reason:
              'step $i: focus moved to ${FocusManager.instance.primaryFocus?.debugLabel}',
        );
      }
    },
  );
}
