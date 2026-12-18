import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zplay/services/manga/manga_service.dart';

void main() {
  test('parses WeebCentral search cards from a saved fixture', () {
    final html =
        File('test/fixtures/manga/weebcentral_search.html').readAsStringSync();
    final list = MangaService.parseSearchResults(html);

    expect(list.map((m) => m.id),
        ['01J76XYCERXE60T7FVV1ZQ5EJG', '01J76XYB2Q0K5Y2N2D9JNQ3QZV']);
    expect(list.first.title, 'One Piece');
    expect(list.first.type, 'Manga');
    expect(list.first.status, 'Ongoing');
    expect(list.first.year, '1997');
    expect(list.last.title, 'Berserk');
  });

  test('recognises the maintenance page but not a results page', () {
    const maintenance =
        '<html><body><img src="https://temp.compsci88.com/maintainance.jpg"></body></html>';
    expect(MangaService.looksLikeMaintenancePage(maintenance), isTrue);
    expect(MangaService.looksLikeMaintenancePage('<article></article>'),
        isFalse);
  });
}
