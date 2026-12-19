import 'package:flutter_test/flutter_test.dart';
import 'package:zplay/models/stream/stream_model.dart';
import 'package:zplay/services/playback/last_source.dart';
import 'package:zplay/services/stream/first_hit_search.dart';
import 'package:zplay/services/stream/torrent_rank.dart';

StreamSource _t(String title, {String hash = 'h', String? name}) => StreamSource(
  name: name ?? 'Torrentio',
  title: title,
  infoHash: hash,
  addonName: 'Torrentio',
  providerId: 'tor',
);

List<String> _order(List<StreamSource> s) => s.map((e) => e.infoHash!).toList();

void main() {
  test('drops cam, telesync, screener and sub-480p', () {
    final ranked = TorrentRank.rank([
      _t('Movie 1080p CAM\n👤 900', hash: 'cam'),
      _t('Movie HDTS 720p\n👤 900', hash: 'ts'),
      _t('Movie TELESYNC\n👤 900', hash: 'tsync'),
      _t('Movie DVDSCR\n👤 900', hash: 'scr'),
      _t('Movie 360p\n👤 900', hash: 'low'),
      _t('Movie 1080p BluRay\n👤 50 💾 2.1 GB', hash: 'ok'),
    ]);
    expect(_order(ranked), ['ok']);
  });

  test('seeders parse from the three common patterns', () {
    final ranked = TorrentRank.rank([
      _t('A 1080p\n👤 5', hash: 'few'),
      _t('B 1080p\nSeeders: 573', hash: 'many'),
      _t('C 1080p\nS:60', hash: 'mid'),
    ]);
    expect(_order(ranked), ['many', 'mid', 'few']);
  });

  test('prefers 1-4 GB at 1080p and 1080p over 2160p at equal health', () {
    final ranked = TorrentRank.rank([
      _t('Movie 2160p\n👤 100 💾 8 GB', hash: '4k'),
      _t('Movie 1080p\n👤 100 💾 2.5 GB', hash: 'good'),
      _t('Movie 1080p\n👤 100 💾 9 GB', hash: 'big'),
    ]);
    expect(_order(ranked), ['good', 'big', '4k']);
  });

  test('720p prefers 0.7-2 GB', () {
    final ranked = TorrentRank.rank([
      _t('Movie 720p\n👤 100 💾 6 GB', hash: 'big'),
      _t('Movie 720p\n👤 100 💾 1.2 GB', hash: 'good'),
    ]);
    expect(_order(ranked).first, 'good');
  });

  test('huge files and 2160p remuxes are penalised when a healthy one exists',
      () {
    final ranked = TorrentRank.rank([
      _t('Movie 2160p REMUX\n👤 400 💾 60 GB', hash: 'remux'),
      _t('Movie 1080p\n👤 15 💾 20 GB', hash: 'huge'),
      _t('Movie 720p\n👤 12 💾 1 GB', hash: 'ok'),
    ]);
    expect(_order(ranked).first, 'ok');
  });

  test('the penalty is waived when nothing else has 10 seeders', () {
    final ranked = TorrentRank.rank([
      _t('Movie 2160p REMUX\n👤 400 💾 60 GB', hash: 'remux'),
      _t('Movie 720p\n👤 3 💾 1 GB', hash: 'weak'),
    ]);
    expect(_order(ranked).first, 'remux');
  });

  test('zero known seeders goes last, unknown does not', () {
    final ranked = TorrentRank.rank([
      _t('Movie 1080p\n👤 0 💾 2 GB', hash: 'dead'),
      _t('Movie 720p', hash: 'unknown'),
      _t('Movie 480p\n👤 2', hash: 'weak'),
    ]);
    expect(_order(ranked).last, 'dead');
  });

  test('FirstHitSearch falls back to the best torrent', () async {
    final search = FirstHitSearch();
    final hit = await search.start(
      Stream.fromIterable([
        _t('Movie CAM 1080p\n👤 999', hash: 'cam'),
        _t('Movie 1080p\n👤 5 💾 2 GB', hash: 'weak'),
        _t('Movie 1080p\n👤 300 💾 2 GB', hash: 'best'),
      ]),
    );
    expect(hit!.source.infoHash, 'best');
    search.giveUp(hit.source);
    final next = await search.next();
    expect(next!.source.infoHash, 'weak');
    search.dispose();
  });

  test('the last working torrent is still tried first', () async {
    final weak = _t('Movie 720p\n👤 5', hash: 'weak');
    final best = _t('Movie 1080p\n👤 300 💾 2 GB', hash: 'best');
    final search = FirstHitSearch();
    final hit = await search.start(
      Stream.fromIterable([best, weak]),
      lastSource: LastSource.fromStream(weak),
    );
    expect(hit!.source.infoHash, 'weak');
    search.dispose();
  });
}
