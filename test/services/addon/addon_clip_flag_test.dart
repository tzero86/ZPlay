import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zplay/models/stream/stream_model.dart';
import 'package:zplay/services/addon/addon_clip_flag.dart';
import 'package:zplay/services/stream/first_hit_search.dart';

StreamSource _s(String addon, String url) =>
    StreamSource(name: 'n', title: url, url: url, addonName: addon, providerId: addon);

void main() {
  late DateTime now;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    now = DateTime(2026, 12, 19, 12);
    AddonClipFlag.debugReset(clock: () => now);
  });

  test('flagging is remembered for six hours and reported once', () {
    final s = _s('clipaddon', 'https://x/v.mp4');
    expect(AddonClipFlag.isFlagged(s), isFalse);
    expect(AddonClipFlag.flag(s), isTrue);
    expect(AddonClipFlag.flag(s), isFalse);
    expect(AddonClipFlag.isFlagged(s), isTrue);
    expect(AddonClipFlag.streamUsable(s), isFalse);
    now = now.add(const Duration(hours: 5, minutes: 59));
    expect(AddonClipFlag.isFlagged(s), isTrue);
    now = now.add(const Duration(minutes: 2));
    expect(AddonClipFlag.isFlagged(s), isFalse);
    expect(AddonClipFlag.flag(s), isTrue);
  });

  test('other addons and built-in providers are unaffected', () {
    AddonClipFlag.flag(_s('clipaddon', 'https://x/v.mp4'));
    expect(AddonClipFlag.isFlagged(_s('other', 'https://y/v.mp4')), isFalse);
    final builtIn = _s('ZPlayHTTP', 'https://z/v.mp4');
    expect(AddonClipFlag.flag(builtIn), isFalse);
    expect(AddonClipFlag.isFlagged(builtIn), isFalse);
  });

  test('flags persist as ids, never urls', () async {
    AddonClipFlag.flag(_s('clipaddon', 'https://x/v.mp4?key=SECRET'));
    await Future<void>.delayed(Duration.zero);
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('addon_clip_flags_v1')!;
    expect(raw, contains('clipaddon'));
    expect(raw, isNot(contains('SECRET')));
    AddonClipFlag.debugReset(clock: () => now);
    expect(AddonClipFlag.isKeyFlagged('clipaddon'), isFalse);
    await AddonClipFlag.load();
    expect(AddonClipFlag.isKeyFlagged('clipaddon'), isTrue);
  });

  test('clear forgets a flag', () {
    final s = _s('clipaddon', 'https://x/v.mp4');
    AddonClipFlag.flag(s);
    AddonClipFlag.clear('clipaddon');
    expect(AddonClipFlag.isFlagged(s), isFalse);
  });

  test('the player notice names the addon', () {
    expect(
      AddonClipFlag.playerNotice('TorrentClaw'),
      'TorrentClaw sent an error video instead of the stream (its debrid key may be invalid) - skipping it',
    );
  });

  test('FirstHitSearch skips a flagged addon and uses another', () async {
    AddonClipFlag.flag(_s('clipaddon', 'https://x/a.mp4'));
    final probed = <String>[];
    final search = FirstHitSearch(
      probe: (s) async {
        probed.add(s.url!);
        return true;
      },
    );
    final hit = await search.start(
      Stream.fromIterable([
        _s('clipaddon', 'https://x/a.mp4'),
        _s('good', 'https://y/b.mp4'),
      ]),
    );
    expect(hit?.source.url, 'https://y/b.mp4');
    expect(probed, ['https://y/b.mp4']);
    final listed = await search.all.last;
    expect(listed.map((s) => s.url), ['https://y/b.mp4']);
    search.dispose();
  });
}
