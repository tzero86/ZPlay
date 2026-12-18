import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zplay/models/subtitle/subtitle_model.dart';
import 'package:zplay/services/player/subtitle_timing_memory.dart';
import 'package:zplay/services/subtitles/subtitle_parser.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('remembers and recalls a delay per title, episode and file', () async {
    final a = SubtitleTimingMemory.keyFor(title: 'Show', season: 1, episode: 2, subtitleId: 'x');
    final b = SubtitleTimingMemory.keyFor(title: 'Show', season: 1, episode: 3, subtitleId: 'x');
    await SubtitleTimingMemory.remember(a, 2.54);
    expect(await SubtitleTimingMemory.recall(a), 2.5);
    expect(await SubtitleTimingMemory.recall(b), isNull);
  });

  test('keys ignore case and the same file id from two sources differs', () {
    expect(
      SubtitleTimingMemory.keyFor(title: ' Heat ', subtitleId: 'a'),
      SubtitleTimingMemory.keyFor(title: 'heat', subtitleId: 'a'),
    );
    final v1 = SubtitleVariant(providerName: 'p', language: 'en', title: 't', downloadUrl: 'u1', format: 'srt');
    final v2 = SubtitleVariant(providerName: 'p', language: 'en', title: 't', downloadUrl: 'u2', format: 'srt');
    expect(SubtitleTimingMemory.subtitleId(v1), isNot(SubtitleTimingMemory.subtitleId(v2)));
  });

  test('a zero delay and forget remove the entry', () async {
    final k = SubtitleTimingMemory.keyFor(title: 'm', subtitleId: 'x');
    await SubtitleTimingMemory.remember(k, 3);
    await SubtitleTimingMemory.remember(k, 0);
    expect(await SubtitleTimingMemory.recall(k), isNull);
    await SubtitleTimingMemory.remember(k, -1.5);
    expect(await SubtitleTimingMemory.recall(k), -1.5);
    await SubtitleTimingMemory.forget(k);
    expect(await SubtitleTimingMemory.recall(k), isNull);
  });

  test('keeps only the newest entries', () async {
    for (var i = 0; i < SubtitleTimingMemory.maxEntries + 5; i++) {
      // (not awaited one by one: the queue keeps them in order)
      SubtitleTimingMemory.remember('k$i', 1);
    }
    await SubtitleTimingMemory.remember('last', 1);
    expect(await SubtitleTimingMemory.recall('k0'), isNull);
    expect(await SubtitleTimingMemory.recall('k6'), isNotNull);
    expect(await SubtitleTimingMemory.recall('last'), 1);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(SubtitleTimingMemory.prefsKey)!.split(':').length - 1, SubtitleTimingMemory.maxEntries);
  });

  test('a corrupt store reads as empty', () async {
    SharedPreferences.setMockInitialValues({SubtitleTimingMemory.prefsKey: '{nope'});
    expect(await SubtitleTimingMemory.recall('k'), isNull);
    await SubtitleTimingMemory.remember('k', 1);
    expect(await SubtitleTimingMemory.recall('k'), 1);
  });

  test('uniformShift finds one delay and refuses a drift', () {
    const a = [SubCue(start: 1, end: 2, text: 'a'), SubCue(start: 5, end: 6, text: 'b')];
    const same = [SubCue(start: 3.5, end: 4.5, text: 'a'), SubCue(start: 7.5, end: 8.5, text: 'b')];
    const drift = [SubCue(start: 3.5, end: 4.5, text: 'a'), SubCue(start: 8.5, end: 9.5, text: 'b')];
    expect(SubtitleTimingMemory.uniformShift(a, same), 2.5);
    expect(SubtitleTimingMemory.uniformShift(a, drift), isNull);
    expect(SubtitleTimingMemory.uniformShift(a, const []), isNull);
  });
}
