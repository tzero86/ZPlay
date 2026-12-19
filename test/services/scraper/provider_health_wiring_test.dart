import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zplay/models/stream/stream_model.dart';
import 'package:zplay/services/scraper/builtin_providers_settings_service.dart';
import 'package:zplay/services/scraper/provider_health.dart';
import 'package:zplay/services/scraper/stream_scraper.dart';

class _HealthGoodScraper extends HttpScraper {
  static int calls = 0;
  static bool returnSource = true;

  @override
  Future<List<StreamSource>> scrape({
    required String type,
    required String title,
    int? year,
    int? season,
    int? episode,
    String? imdbId,
  }) async {
    calls++;
    if (!returnSource) return [];
    return [
      StreamSource(
        name: 'HealthGood',
        title: 'Healthy 1080p',
        url: 'https://cdn.example.test/healthy.m3u8',
        addonName: 'ZPlayHTTP',
      ),
    ];
  }
}

class _HealthEmptyScraper extends HttpScraper {
  static int calls = 0;

  @override
  Future<List<StreamSource>> scrape({
    required String type,
    required String title,
    int? year,
    int? season,
    int? episode,
    String? imdbId,
  }) async {
    calls++;
    return [];
  }
}

/// Non-HTTP scraper: its outcomes must never reach ProviderHealth.
class _HealthPlainScraper extends StreamScraper {
  static int calls = 0;

  @override
  String get name => 'HealthPlain';

  @override
  Future<List<StreamSource>> scrape({
    required String type,
    required String title,
    int? year,
    int? season,
    int? episode,
    String? imdbId,
  }) async {
    calls++;
    return [];
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final manager = ScraperManager.instance;
  final settings = BuiltinProvidersSettingsService.instance;
  final good = _HealthGoodScraper();
  final empty = _HealthEmptyScraper();
  final plain = _HealthPlainScraper();

  setUpAll(() {
    manager.registerScraper(good);
    manager.registerScraper(empty);
    manager.registerScraper(plain);
  });

  setUp(() async {
    // Let any auto-save microtask queued by a previous test settle before
    // resetting the mock preferences, so ProviderHealth.load() starts clean.
    await Future<void>.delayed(Duration.zero);
    SharedPreferences.setMockInitialValues({});
    await ProviderHealth.load();
    await ProviderHealth.save();
    await settings.setMode(BuiltinProvidersMode.defaultMode);
    _HealthGoodScraper.calls = 0;
    _HealthGoodScraper.returnSource = true;
    _HealthEmptyScraper.calls = 0;
    _HealthPlainScraper.calls = 0;
  });

  Future<List<StreamSource>> runScrape(String title) =>
      manager.scrapeAll(type: 'movie', title: title).toList();

  test('a built-in provider returning a source stays active and ranks first', () async {
    final results = await runScrape('Healthy Title');

    expect(results.where((s) => s.providerId == good.providerId), isNotEmpty);
    expect(ProviderHealth.isBenched(good.providerId), isFalse);
    expect(ProviderHealth.isBenched(empty.providerId), isFalse);

    final ranked = ProviderHealth.rankedProviders([empty.providerId, good.providerId]);
    expect(ranked.first, good.providerId);
    expect(ranked.last, empty.providerId);
  });

  test('5 consecutive empty titles bench the provider and skip it afterwards', () async {
    _HealthGoodScraper.returnSource = false;

    for (var i = 0; i < 5; i++) {
      await runScrape('Empty Title $i');
    }

    expect(_HealthGoodScraper.calls, 5);
    expect(_HealthEmptyScraper.calls, 5);
    expect(ProviderHealth.isBenched(good.providerId), isTrue);

    // Even if it would now succeed, the benched provider must not be invoked.
    _HealthGoodScraper.returnSource = true;
    final results = await runScrape('After Bench');

    expect(_HealthGoodScraper.calls, 5);
    expect(_HealthEmptyScraper.calls, 5);
    expect(results.where((s) => s.providerId == good.providerId), isEmpty);
  });

  test('clearBench makes a benched provider runnable again', () async {
    _HealthGoodScraper.returnSource = false;

    for (var i = 0; i < 5; i++) {
      await runScrape('Fail Title $i');
    }
    expect(ProviderHealth.isBenched(good.providerId), isTrue);

    ProviderHealth.clearBench(good.providerId);
    expect(ProviderHealth.isBenched(good.providerId), isFalse);

    _HealthGoodScraper.returnSource = true;
    final results = await runScrape('Retry Title');

    expect(_HealthGoodScraper.calls, 6);
    expect(results.where((s) => s.providerId == good.providerId), isNotEmpty);
  });

  test('non-HTTP scrapers are never recorded in health state', () async {
    for (var i = 0; i < 5; i++) {
      await runScrape('Plain Title $i');
    }

    expect(_HealthPlainScraper.calls, 5);
    expect(ProviderHealth.isBenched(plain.providerId), isFalse);
  });
}
