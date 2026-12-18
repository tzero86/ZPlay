import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zplay/models/stream/stream_model.dart';
import 'package:zplay/services/playback/last_source.dart';

StreamSource _s({
  String addon = 'Torrentio',
  String? name = 'Torrentio 1080p',
  String? title = 'Movie.1080p',
  String? hash,
  int? fileIdx,
  String? provider,
}) => StreamSource(
  addonName: addon,
  name: name,
  title: title,
  infoHash: hash,
  fileIdx: fileIdx,
  providerId: provider,
);

void main() {
  group('LastSource.findIn', () {
    test('torrent matches on hash and file, case-insensitively', () {
      final rec = LastSource.fromStream(_s(hash: 'ABC', fileIdx: 2));
      final streams = [
        _s(hash: 'abc', fileIdx: 1),
        _s(hash: 'abc', fileIdx: 2, title: 'other'),
      ];
      expect(rec.findIn(streams), same(streams[1]));
    });

    test('torrent gone gives null', () {
      final rec = LastSource.fromStream(_s(hash: 'abc', fileIdx: 0));
      expect(rec.findIn([_s(hash: 'def', fileIdx: 0), _s()]), isNull);
    });

    test('http matches on addon, provider, name and title', () {
      final rec = LastSource.fromStream(
        _s(addon: 'ZPlayHTTP', provider: 'a', name: 'n', title: 't'),
      );
      final other = _s(addon: 'ZPlayHTTP', provider: 'b', name: 'n', title: 't');
      final mine = _s(addon: 'ZPlayHTTP', provider: 'a', name: 'n', title: 't');
      expect(rec.findIn([other, mine]), same(mine));
    });

    test('http never matches a different release or a torrent', () {
      final rec = LastSource.fromStream(_s());
      expect(rec.findIn([_s(title: 'Movie.720p'), _s(hash: 'x')]), isNull);
      expect(rec.findIn([_s(addon: 'Other')]), isNull);
    });
  });

  test('json round trip and key', () {
    final rec = LastSource.fromStream(_s(hash: 'abc', fileIdx: 3));
    final back = LastSource.fromJson(rec.toJson())!;
    expect(back.infoHash, 'abc');
    expect(back.fileIdx, 3);
    expect(back.addonName, 'Torrentio');
    expect(LastSource.fromJson('junk'), isNull);
    expect(LastSource.keyFor('tt1'), 'tt1');
    expect(LastSource.keyFor('tt1', season: 2, episode: 5), 'tt1:2:5');
  });

  test('insert caps the map, dropping the oldest', () {
    var all = <String, dynamic>{};
    final rec = LastSource.fromStream(_s());
    for (var i = 0; i < LastSourceStore.maxEntries + 5; i++) {
      all = LastSourceStore.insert(all, 'k$i', rec, i);
    }
    expect(all.length, LastSourceStore.maxEntries);
    expect(all.containsKey('k0'), isFalse);
    expect(all.containsKey('k104'), isTrue);
  });

  test('remember then lookup persists, newest write wins', () async {
    SharedPreferences.setMockInitialValues({});
    await LastSourceStore.remember('tt1', LastSource.fromStream(_s(title: 'a')));
    await LastSourceStore.remember('tt1', LastSource.fromStream(_s(title: 'b')));
    expect((await LastSourceStore.lookup('tt1'))!.title, 'b');
    expect(await LastSourceStore.lookup('tt2'), isNull);
  });
}
