/// Details Play hands quick play to the player for movies and series episodes:
/// Play starts the chosen episode straight away when quick play is on. A
/// collection still picks a film first, so the source screen stays what Play
/// opens for collections.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zplay/models/movie/movie.dart';
import 'package:zplay/pages/details/details_page.dart';
import 'package:zplay/pages/player/watch_screen.dart';
import 'package:zplay/services/layout/device_profile.dart';
import 'package:zplay/services/metadata/metadata_service.dart';
import 'package:zplay/services/playback/quick_play_settings.dart';

import '../dpad/support/focus_probe.dart';

const _seriesMeta = '''
{"meta":{"id":"tt0903747","type":"series","name":"Breaking Bad",
 "releaseInfo":"2008","description":"A chemistry teacher turns to crime.",
 "runtime":"49 min","genres":["Crime","Drama"],"imdbRating":"9.5",
 "videos":[{"id":"tt0903747:1:1","season":1,"episode":1,"name":"Pilot",
            "released":"2008-01-20"}]}}''';

const _movieMeta = '''
{"meta":{"id":"tt0111161","type":"movie","name":"The Shawshank Redemption",
 "releaseInfo":"1994","description":"Two imprisoned men bond over the years.",
 "runtime":"142 min","genres":["Drama"],"imdbRating":"9.3","videos":[]}}''';

Future<void> _playFrom(WidgetTester tester, String type) async {
  MetadataService.client = MockClient(
    (request) async => http.Response(
      type == 'series' ? _seriesMeta : _movieMeta,
      200,
      headers: const {'content-type': 'application/json'},
    ),
  );
  tester.view.physicalSize = const Size(1920, 1080);
  tester.view.devicePixelRatio = 2.0;
  addTearDown(tester.view.reset);

  final navigatorKey = GlobalKey<NavigatorState>();
  await tester.pumpWidget(
    dpadHost(const SizedBox(), navigatorKey: navigatorKey),
  );
  await enterRemoteMode(tester);
  await tester.pumpWidget(
    dpadHost(
      DetailsPage(
        movie: Movie(
          id: type == 'series' ? 'tt0903747' : 'tt0111161',
          name: 'x',
          type: type,
          addonBaseUrl: 'https://v3-cinemeta.strem.io',
        ),
      ),
      navigatorKey: navigatorKey,
    ),
  );
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
  await tester.sendKeyEvent(LogicalKeyboardKey.select);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    DeviceProfile.debugSetTelevision(value: true);
    FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.alwaysTraditional;
    QuickPlaySettings.enabled.value = true;
  });

  tearDown(() {
    FocusManager.instance.highlightStrategy = FocusHighlightStrategy.automatic;
    QuickPlaySettings.enabled.value = false;
    MetadataService.clearCache();
    MetadataService.client = http.Client();
    DeviceProfile.debugSetTelevision(value: false);
  });

  testWidgets('details Play passes quickPlay for a movie', (tester) async {
    await _playFrom(tester, 'movie');
    expect(tester.widget<WatchScreen>(find.byType(WatchScreen)).quickPlay, isTrue);
  });

  testWidgets('details Play passes quickPlay for a series', (tester) async {
    await _playFrom(tester, 'series');
    expect(tester.widget<WatchScreen>(find.byType(WatchScreen)).quickPlay, isTrue);
  });

  testWidgets('details Play with quick play off passes nothing', (
    tester,
  ) async {
    QuickPlaySettings.enabled.value = false;
    await _playFrom(tester, 'movie');
    expect(
      tester.widget<WatchScreen>(find.byType(WatchScreen)).quickPlay,
      isFalse,
    );
  });
}
