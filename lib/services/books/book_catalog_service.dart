import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../models/book/book_result.dart';

/// Book discovery comes from Open Library, whose catalogue covers modern works
/// as well as classics. Downloadable files come from the Internet Archive's
/// public-domain Gutenberg mirror: a work that has a copy there can be read
/// offline, and one that does not hands off to its Open Library page instead.
abstract final class BookCatalogService {
  static const String _openLibrary = 'https://openlibrary.org';
  static const String _covers = 'https://covers.openlibrary.org';
  static const String _archive = 'https://archive.org';
  static const Duration _timeout = Duration(seconds: 12);
  static const int _maxArchiveCandidates = 4;
  static const Duration _resolveCap = Duration(seconds: 8);

  /// The formats the app has a reader for, in preference order.
  static const List<String> _formats = ['epub', 'pdf'];

  @visibleForTesting
  static http.Client client = http.Client();

  static Future<List<BookResult>> searchBooks({
    required String query,
    String? lang,
    int page = 1,
    int limit = 100,
    String? formatFilter,
  }) async {
    final clean = query.trim();
    if (clean.isEmpty) return const [];

    final format = formatFilter?.trim().toLowerCase();
    if (format != null && format.isNotEmpty && format != 'all') {
      // Open Library works don't carry a file type, so the format tabs search
      // the Archive directly — they then only show books that can be opened.
      return _searchArchive(
        clean,
        page: page,
        limit: limit,
        format: format,
        lang: lang,
      );
    }
    return _searchOpenLibrary(clean, page: page, limit: limit, lang: lang);
  }

  static Future<List<BookResult>> _searchOpenLibrary(
    String query, {
    required int page,
    required int limit,
    String? lang,
  }) async {
    const fields = <String>[
      'key',
      'title',
      'author_name',
      'first_publish_year',
      'language',
      'cover_i',
      'ia',
      'ebook_access',
      'publisher',
      'isbn',
      'description',
    ];
    final uri = Uri.parse('$_openLibrary/search.json').replace(
      queryParameters: {
        'q': query,
        'page': page.toString(),
        'limit': limit.toString(),
        'fields': fields.join(','),
        if (lang != null && lang.trim().length == 3)
          'lang': lang.trim().toLowerCase(),
      },
    );

    final decoded = await _getJson(uri);
    final docs = decoded['docs'];
    if (docs is! List) {
      throw const FormatException('Open Library returned no document list');
    }

    final books = <BookResult>[];
    for (final entry in docs) {
      if (entry is! Map<String, dynamic>) continue;
      final key = _firstText(entry['key']);
      final title = _firstText(entry['title']);
      if (key.isEmpty || title.isEmpty) continue;

      final authors = entry['author_name'];
      final author = authors is List && authors.isNotEmpty
          ? authors.first.toString()
          : '';
      final coverId = entry['cover_i'];
      final archiveIds = _archiveIds(entry['ia']);
      final isPublic = _firstText(entry['ebook_access']) == 'public';

      books.add(
        BookResult(
          // Open Library keys are stable but not 32-hex; the download and
          // progress stores key off an md5-shaped id, so derive one from the key.
          md5: _stableId(key),
          title: title,
          author: author,
          link: '',
          bookImage: coverId == null ? '' : '$_covers/b/id/$coverId-L.jpg',
          // A metadata-only work has no file type; the public ones are
          // resolved to a real one on download.
          bookFiletype: isPublic ? 'epub' : '',
          bookLang: _firstText(entry['language']),
          description: _firstText(entry['description']),
          publisher: _firstText(entry['publisher']),
          isbn: _firstText(entry['isbn']),
          year: entry['first_publish_year']?.toString() ?? '',
          archiveIds: archiveIds,
          webUrl: '$_openLibrary$key',
          isPublicDomain: isPublic,
        ),
      );
    }
    return books;
  }

  static Future<List<BookResult>> _searchArchive(
    String query, {
    required int page,
    required int limit,
    required String format,
    String? lang,
  }) async {
    final clean = query.replaceAll(RegExp(r'[\\"]'), ' ').trim();
    if (clean.isEmpty) return const [];
    if (!_formats.contains(format)) return const [];
    final language = lang?.trim().replaceAll(RegExp(r'[\\"]'), '') ?? '';

    final uri = Uri.parse('$_archive/advancedsearch.php').replace(
      queryParameters: {
        'q':
            '($clean) AND mediatype:texts AND collection:gutenberg '
                'AND format:${format.toUpperCase()}'
                '${language.isEmpty ? '' : ' AND language:"$language"'}',
        'fl[]': 'identifier,title,creator,year,language,description',
        'rows': limit.toString(),
        'page': page.toString(),
        'output': 'json',
      },
    );

    final decoded = await _getJson(uri);
    final docs = decoded['response']?['docs'];
    if (docs is! List) {
      throw const FormatException('Internet Archive returned no document list');
    }

    final books = <BookResult>[];
    for (final entry in docs) {
      if (entry is! Map<String, dynamic>) continue;
      final id = _firstText(entry['identifier']);
      if (id.isEmpty) continue;

      final creators = entry['creator'];
      final author = creators is List && creators.isNotEmpty
          ? creators.first.toString()
          : '';
      books.add(
        BookResult(
          md5: _stableId(id),
          title: _firstText(entry['title']),
          author: author,
          link: _gutenbergFileUrl(id, format),
          bookImage: '$_archive/services/img/${Uri.encodeComponent(id)}',
          bookFiletype: format,
          bookLang: _firstText(entry['language']),
          description: _firstText(entry['description']),
          year: entry['year']?.toString() ?? '',
          archiveIds: <String>[id],
          webUrl: '$_archive/details/${Uri.encodeComponent(id)}',
          isPublicDomain: true,
        ),
      );
    }
    return books;
  }

  /// Finds a real downloadable file for [book], if a public-domain copy exists.
  /// Metadata is bounded to a handful of candidates so a missing copy doesn't
  /// leave the detail sheet spinning through a hundred Archive items.
  static Future<BookResult?> resolveDownload(BookResult book) async {
    if (!book.isPublicDomain) return null;

    // Gutenberg mirrors expose real files; other Archive scans of the same
    // work are usually borrow-only and answer 401, so try them last.
    final gutenberg = book.archiveIds
        .where((id) => id.toLowerCase().endsWith('gut'))
        .toList();
    final others = book.archiveIds
        .where((id) => !id.toLowerCase().endsWith('gut'))
        .toList();
    var candidates = <String>[
      ...gutenberg.take(_maxArchiveCandidates),
      ...others.take(_maxArchiveCandidates - gutenberg.length),
    ];
    if (candidates.isEmpty) {
      candidates = (await _findArchiveIds(book)).take(_maxArchiveCandidates).toList();
    }
    if (candidates.isEmpty) return null;

    // Candidates are in preference order: finish as soon as the best one that
    // can still win has answered, instead of waiting on the slowest lookup.
    final futures = candidates.map((id) => _pickFile(book, id)).toList();
    final done = Completer<BookResult?>();
    final results = List<BookResult?>.filled(futures.length, null);
    final finished = List<bool>.filled(futures.length, false);
    void settle() {
      if (done.isCompleted) return;
      for (var i = 0; i < futures.length; i++) {
        if (!finished[i]) return;
        if (results[i] != null) {
          done.complete(results[i]);
          return;
        }
      }
      done.complete(null);
    }

    for (var i = 0; i < futures.length; i++) {
      futures[i].then((value) {
        results[i] = value;
        finished[i] = true;
        settle();
      });
    }
    return done.future.timeout(
      _resolveCap,
      onTimeout: () {
        for (var i = 0; i < futures.length; i++) {
          if (finished[i] && results[i] != null) return results[i];
        }
        return null;
      },
    );
  }

  static Future<BookResult?> _pickFile(BookResult book, String identifier) async {
    try {
      final uri = Uri.parse(
        '$_archive/metadata/${Uri.encodeComponent(identifier)}',
      );
      final decoded = await _getJson(uri);
      final files = decoded['files'];
      if (files is! List) return null;

      final candidates = <Map<String, String>>[];
      for (final entry in files) {
        if (entry is! Map<String, dynamic>) continue;
        final name = _firstText(entry['name']);
        final lower = name.toLowerCase();
        if (lower.endsWith('_meta.txt') || lower.endsWith('_meta.xml')) {
          continue;
        }
        final ext = _formats.firstWhere(
          (candidate) => lower.endsWith('.$candidate'),
          orElse: () => '',
        );
        if (ext.isEmpty) continue;
        candidates.add({
          'name': name,
          'ext': ext,
          'size': _firstText(entry['size']),
        });
      }
      if (candidates.isEmpty) return null;

      candidates.sort((a, b) {
        final byFormat = _formats.indexOf(a['ext']!) -
            _formats.indexOf(b['ext']!);
        if (byFormat != 0) return byFormat;
        // Gutenberg mirrors ship both `pg<id>.epub` and `pg<id>-images.epub`;
        // the plain one is the smaller download.
        final aImages = a['name']!.contains('-images') ? 1 : 0;
        final bImages = b['name']!.contains('-images') ? 1 : 0;
        return aImages.compareTo(bImages);
      });

      final chosen = candidates.first;
      final url = '$_archive/download/${Uri.encodeComponent(identifier)}/'
          '${Uri.encodeComponent(chosen['name']!)}';
      return book.copyWith(
        link: url,
        bookFiletype: chosen['ext']!,
        bookSize: chosen['size']!,
      );
    } catch (_) {
      return null;
    }
  }

  static Future<List<String>> _findArchiveIds(BookResult book) async {
    final terms = '${book.title} ${book.author}'
        .trim()
        .replaceAll(RegExp(r'[\\"]'), ' ');
    if (terms.isEmpty) return const [];

    final uri = Uri.parse('$_archive/advancedsearch.php').replace(
      queryParameters: {
        'q': '($terms) AND mediatype:texts AND collection:gutenberg',
        'fl[]': 'identifier',
        'rows': '5',
        'page': '1',
        'output': 'json',
      },
    );
    try {
      final decoded = await _getJson(uri);
      final docs = decoded['response']?['docs'];
      if (docs is! List) return const [];
      return docs
          .whereType<Map<String, dynamic>>()
          .map((doc) => _firstText(doc['identifier']))
          .where((id) => id.isNotEmpty)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  static String _gutenbergFileUrl(String identifier, String format) {
    final match = RegExp(r'(\d+)gut$', caseSensitive: false)
        .firstMatch(identifier);
    if (match == null) return '';
    final id = match.group(1)!;
    final ext = _formats.contains(format) ? format : 'epub';
    final name = ext == 'txt' ? '$id.txt' : 'pg$id.$ext';
    return '$_archive/download/${Uri.encodeComponent(identifier)}/'
        '${Uri.encodeComponent(name)}';
  }

  static List<String> _archiveIds(dynamic value) {
    if (value is! List) return const [];
    final ids = value.whereType<String>().toList();
    // Gutenberg items expose a direct EPUB; other scans are usually borrow-only.
    ids.sort((a, b) {
      final aGut = a.toLowerCase().endsWith('gut') ? 1 : 0;
      final bGut = b.toLowerCase().endsWith('gut') ? 1 : 0;
      return bGut.compareTo(aGut);
    });
    return ids.take(12).toList();
  }

  static String _stableId(String value) =>
      md5.convert(utf8.encode(value)).toString();

  static String _firstText(dynamic value) {
    if (value is List) {
      return value.isEmpty ? '' : value.first.toString().trim();
    }
    return (value ?? '').toString().trim();
  }

  static Future<Map<String, dynamic>> _getJson(Uri uri) async {
    final response = await client
        .get(
          uri,
          headers: const {
            'User-Agent': 'ZPlay/1.0',
            'Accept': 'application/json',
          },
        )
        .timeout(_timeout);
    if (response.statusCode != 200) {
      throw Exception('HTTP ${response.statusCode} from ${uri.host}');
    }
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Unexpected JSON response');
    }
    return decoded;
  }
}
