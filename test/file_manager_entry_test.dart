import 'package:app/models/file_manager_entry.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('file-manager listing preserves pagination metadata', () {
    final listing = FileManagerListing.fromJson({
      'path': '/tmp',
      'entries': [
        {
          'name': 'preview.html',
          'path': '/tmp/preview.html',
          'kind': 'file',
          'hidden': false,
          'extension': '.html',
          'mediaKind': 'code',
          'protected': false,
        },
      ],
      'roots': const [],
      'offset': 200,
      'limit': 200,
      'totalCount': 9076,
      'nextOffset': 400,
      'hasMore': true,
    });

    expect(listing.offset, 200);
    expect(listing.limit, 200);
    expect(listing.totalCount, 9076);
    expect(listing.nextOffset, 400);
    expect(listing.hasMore, isTrue);
    expect(listing.entries.single.name, 'preview.html');
  });

  group('a saved copy of a rebuilt file', () {
    FileManagerEntry apk({String? version, int size = 2048}) =>
        FileManagerEntry.fromJson({
          'name': 'app-release.apk',
          'path': '/build/app-release.apk',
          'kind': 'file',
          'size': size,
          'hidden': false,
          'mediaKind': 'other',
          'protected': false,
          'version': ?version,
        });

    test('is stale when the server version moved on', () {
      final entry = apk(version: 'v1-new');
      expect(entry.version, 'v1-new');
      expect(
        entry.differsFromDownload(savedVersion: 'v1-old', savedSize: 2048),
        isTrue,
      );
      // HTTP downloads record a quoted ETag of the same version.
      expect(
        entry.differsFromDownload(savedVersion: '"v1-new"', savedSize: 2048),
        isFalse,
      );
    });

    test('falls back to size when either version is missing', () {
      expect(apk().differsFromDownload(savedSize: 1024), isTrue);
      expect(apk().differsFromDownload(savedSize: 2048), isFalse);
      expect(
        apk(version: 'v1-new').differsFromDownload(savedSize: 1024),
        isTrue,
      );
    });
  });
}
