import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:zplay/models/book/book_result.dart';
import 'package:zplay/services/books/book_catalog_service.dart';

void main() {
  final originalClient = BookCatalogService.client;

  tearDown(() => BookCatalogService.client = originalClient);

  test('Open Library works become shelf cards with a stable id and source page',
      () async {
    BookCatalogService.client = MockClient((request) async {
      expect(request.url.host, 'openlibrary.org');
      expect(request.url.path, '/search.json');
      expect(request.url.queryParameters['q'], 'fantasy');
      return http.Response(
        jsonEncode({
          'docs': [
            {
              'key': '/works/OL13101191W',
              'title': 'Alice in Wonderland',
              'author_name': ['Lewis Carroll'],
              'cover_i': 10527843,
              'first_publish_year': 1865,
              'language': ['eng'],
              'ebook_access': 'public',
              'ia': ['alicesadventures00928gut'],
              'description': 'A classic',
            },
          ],
        }),
        200,
      );
    });

    final books = await BookCatalogService.searchBooks(query: 'fantasy');

    expect(books, hasLength(1));
    final book = books.single;
    expect(book.title, 'Alice in Wonderland');
    expect(book.author, 'Lewis Carroll');
    expect(book.md5, matches(RegExp(r'^[0-9a-f]{32}$')));
    expect(book.bookImage, contains('covers.openlibrary.org'));
    expect(book.webUrl, 'https://openlibrary.org/works/OL13101191W');
    expect(book.archiveIds, ['alicesadventures00928gut']);
    expect(book.downloadUrl, isEmpty);
  });

  test('format filter searches the archive and yields a direct epub link',
      () async {
    BookCatalogService.client = MockClient((request) async {
      expect(request.url.host, 'archive.org');
      expect(request.url.path, '/advancedsearch.php');
      expect(request.url.queryParameters['q'], contains('format:EPUB'));
      return http.Response(
        jsonEncode({
          'response': {
            'docs': [
              {
                'identifier': 'beyondtheblackri42254gut',
                'title': 'Beyond the Black River',
                'creator': ['Robert E. Howard'],
                'year': '1934',
                'language': 'en',
              },
            ],
          },
        }),
        200,
      );
    });

    final books = await BookCatalogService.searchBooks(
      query: 'fantasy',
      formatFilter: 'epub',
    );

    expect(books, hasLength(1));
    expect(books.single.downloadUrl,
        'https://archive.org/download/beyondtheblackri42254gut/pg42254.epub');
    expect(books.single.bookFiletype, 'epub');
    expect(books.single.webUrl,
        'https://archive.org/details/beyondtheblackri42254gut');
  });

  test('metadata-only works carry no file type', () async {
    BookCatalogService.client = MockClient((_) async => http.Response(
          jsonEncode({
            'docs': [
              {'key': '/works/OL1W', 'title': 'Modern Book'},
            ],
          }),
          200,
        ));
    final books = await BookCatalogService.searchBooks(query: 'modern');
    expect(books.single.bookFiletype, isEmpty);
  });

  test('resolveDownload only picks formats the app can open', () async {
    BookCatalogService.client = MockClient((_) async => http.Response(
          jsonEncode({
            'files': [
              {'name': '1.txt', 'size': '1'},
              {'name': 'b.mobi', 'size': '1'},
              {'name': 'b.pdf', 'size': '2'},
            ],
          }),
          200,
        ));
    final resolved = await BookCatalogService.resolveDownload(
      const BookResult(
        title: 'T',
        author: 'A',
        md5: '00000000000000000000000000000003',
        link: '',
        bookImage: '',
        bookFiletype: 'epub',
        archiveIds: ['xgut'],
        isPublicDomain: true,
      ),
    );
    expect(resolved!.bookFiletype, 'pdf');
  });

  test('a failed provider request surfaces an error instead of an empty shelf',
      () async {
    BookCatalogService.client =
        MockClient((_) async => http.Response('nope', 503));

    await expectLater(
      BookCatalogService.searchBooks(query: 'fantasy'),
      throwsException,
    );
  });

  test('borrow-only works never attempt a file download', () async {
    BookCatalogService.client =
        MockClient((_) async => fail('no request should be made'));

    final resolved = await BookCatalogService.resolveDownload(
      const BookResult(
        title: 'Fantasy Girl',
        author: 'Carole Mortimer',
        md5: '00000000000000000000000000000002',
        link: '',
        bookImage: '',
        bookFiletype: 'web',
        archiveIds: ['fantasygirl0000mort_s1b6'],
        webUrl: 'https://openlibrary.org/works/OL3775422W',
      ),
    );

    expect(resolved, isNull);
  });

  test('resolveDownload prefers an epub from the archive metadata', () async {
    BookCatalogService.client = MockClient((request) async {
      expect(request.url.host, 'archive.org');
      expect(request.url.path, contains('/metadata/'));
      return http.Response(
        jsonEncode({
          'files': [
            {'name': '42254.txt', 'format': 'Text', 'size': '145468'},
            {
              'name': 'pg42254-images.epub',
              'format': 'EPUB',
              'size': '198365',
            },
            {'name': 'pg42254.epub', 'format': 'EPUB', 'size': '198365'},
          ],
        }),
        200,
      );
    });

    final resolved = await BookCatalogService.resolveDownload(
      const BookResult(
        title: 'Beyond the Black River',
        author: 'Robert E. Howard',
        md5: '00000000000000000000000000000001',
        link: '',
        bookImage: '',
        bookFiletype: 'web',
        archiveIds: ['beyondtheblackri42254gut'],
        isPublicDomain: true,
      ),
    );

    expect(resolved, isNotNull);
    expect(resolved!.downloadUrl,
        'https://archive.org/download/beyondtheblackri42254gut/pg42254.epub');
    expect(resolved.bookFiletype, 'epub');
    expect(resolved.bookSize, '198365');
  });
}
