/// The shared artwork cache is sized for the whole app, not just Home.
///
/// Measured 2026-11-26 on the owner's desktop: the store sat at its 800-object
/// cap with ~3,300 insertions in 11 days (music, sports, audiobook and anime
/// thumbnails share it), so a hero still lived about a week before being
/// evicted and downloaded again - the "takes a while" on a title seen before.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:zplay/services/storage/app_image_cache.dart';

void main() {
  test('keeps enough objects that Home art survives the other pages', () {
    expect(AppImageCache.maxCachedObjects, greaterThanOrEqualTo(2000));
  });

  test('a host that never answers gives up its download slot', () {
    expect(AppImageCache.connectionTimeout, const Duration(seconds: 10));
  });
}
