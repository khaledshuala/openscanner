import 'package:flutter_test/flutter_test.dart';
import 'package:openscanner/models/scan_document.dart';

void main() {
  group('ScanDocument JSON', () {
    final doc = ScanDocument(
      id: 'abc',
      title: 'فاتورة',
      createdAt: DateTime.utc(2026, 1, 2),
      updatedAt: DateTime.utc(2026, 1, 3),
      pages: const [ScanPage(id: 'p1', filter: PageFilter.magic, rotation: 1, renderKey: 'magic_1_0')],
    );

    test('round-trips', () {
      final back = ScanDocument.fromJson(doc.toJson());
      expect(back.id, 'abc');
      expect(back.title, 'فاتورة');
      expect(back.pages.single.filter, PageFilter.magic);
      expect(back.pages.single.isRenderFresh, isTrue);
    });

    test('rejects path traversal ids', () {
      final bad = doc.toJson()..['id'] = '../etc';
      expect(() => ScanDocument.fromJson(bad), throwsFormatException);
      final badPage = doc.toJson()..['pages'] = [{'id': 'a/b'}];
      expect(() => ScanDocument.fromJson(badPage), throwsFormatException);
    });

    test('rejects newer schema and garbage', () {
      expect(() => ScanDocument.fromJson(doc.toJson()..['schemaVersion'] = 99), throwsFormatException);
      expect(() => ScanDocument.fromJson('x'), throwsFormatException);
    });

    test('unknown filter and bad rotation degrade safely', () {
      final p = ScanPage.fromJson({'id': 'p', 'filter': 'neon', 'rotation': -1});
      expect(p.filter, PageFilter.original);
      expect(p.rotation, 3);
    });
  });

  test('rotation always normalised to 0..3', () {
    const p = ScanPage(id: 'x');
    expect(p.copyWith(rotation: 5).rotation, 1);
    expect(p.copyWith(rotation: -1).rotation, 3);
  });

  test('titles are normalised', () {
    expect(ScanDocument.normalizeTitle('  \n '), 'مستند');
    expect(ScanDocument.normalizeTitle('a' * 300).length, ScanDocument.maxTitleLength);
  });

  test('safeFileName strips unsafe characters and keeps Arabic', () {
    expect(safeFileName('عقد: إيجار/2026?'), 'عقد_ إيجار_2026_');
    expect(safeFileName('...'), 'document');
    expect(safeFileName('x' * 200).length, 80);
  });
}
