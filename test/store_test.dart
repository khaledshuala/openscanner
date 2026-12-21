import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:openscanner/core/result.dart';
import 'package:openscanner/models/scan_document.dart';
import 'package:openscanner/services/document_store.dart';
import 'package:openscanner/services/image_enhancer.dart';
import 'package:openscanner/services/page_ops.dart';

import 'test_images.dart';

Future<Uint8List> _syncRenderer(Uint8List b, ScanPage p) async =>
    ImageEnhancer.render(b, filter: p.filter, rotation: p.rotation, edits: p.edits);

void main() {
  late Directory tmp;
  late DocumentStore store;
  late List<String> scans;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('os_store');
    store = DocumentStore(Directory('${tmp.path}/root'),
        renderer: _syncRenderer, detector: (b) async => PageOps.detectDocument(ImageEnhancer.decodeRgb(b, 1200)));
    // Simulate scanner output living in a cache folder.
    final cache = await Directory('${tmp.path}/cache').create();
    scans = [];
    for (var i = 0; i < 3; i++) {
      final f = File('${cache.path}/scan_$i.jpg');
      await f.writeAsBytes(shadowedPageJpeg());
      scans.add(f.path);
    }
  });

  tearDown(() => tmp.delete(recursive: true));

  T ok<T>(Result<T> r) => switch (r) {
        Ok(:final value) => value,
        Err(:final error) => throw TestFailure(error.toString()),
      };

  test('create copies pages into private storage and survives cache wipe', () async {
    final doc = ok(await store.createDocument(scans, title: 'عقد'));
    expect(doc.pages, hasLength(3));
    await Directory('${tmp.path}/cache').delete(recursive: true);
    for (final p in doc.pages) {
      expect(await store.originalFile(doc.id, p.id).exists(), isTrue);
      expect(await store.outputFile(doc.id, p.id).exists(), isTrue);
    }
    final listed = ok(await store.listDocuments());
    expect(listed.single.title, 'عقد');
  });

  test('empty or unreadable input returns typed errors', () async {
    final r1 = await store.createDocument([]);
    expect(r1.errorOrNull?.errorCode, ErrorCode.scanCancelled);
    final bad = File('${tmp.path}/bad.jpg')..writeAsStringSync('not an image');
    final r2 = await store.createDocument([bad.path]);
    expect(r2.errorOrNull?.errorCode, ErrorCode.imageDecode);
    expect(ok(await store.listDocuments()), isEmpty, reason: 'failed create leaves no folder');
  });

  test('a bad page among good ones is skipped', () async {
    final bad = File('${tmp.path}/bad.jpg')..writeAsStringSync('nope');
    final doc = ok(await store.createDocument([scans[0], bad.path]));
    expect(doc.pages, hasLength(1));
  });

  test('update, reorder, delete page, rename, delete doc', () async {
    var doc = ok(await store.createDocument(scans));
    final first = doc.pages.first.id;
    doc = ok(await store.updatePage(doc.id, first, filter: PageFilter.bw, rotation: 1));
    expect(doc.pages.first.filter, PageFilter.bw);
    expect(doc.pages.first.isRenderFresh, isTrue);

    final reversed = doc.pages.map((p) => p.id).toList().reversed.toList();
    doc = ok(await store.reorderPages(doc.id, reversed));
    expect(doc.pages.last.id, first);
    expect((await store.reorderPages(doc.id, ['x'])).isOk, isFalse);

    doc = ok(await store.deletePage(doc.id, first));
    expect(doc.pages, hasLength(2));
    expect(await store.originalFile(doc.id, first).exists(), isFalse);

    doc = ok(await store.rename(doc.id, '  وصفة طبية  '));
    expect(doc.title, 'وصفة طبية');

    ok(await store.deleteDocument(doc.id));
    expect(ok(await store.listDocuments()), isEmpty);
  });

  test('concurrent mutations are serialised (no lost updates)', () async {
    final doc = ok(await store.createDocument(scans));
    final ids = doc.pages.map((p) => p.id).toList();
    await Future.wait([
      store.updatePage(doc.id, ids[0], filter: PageFilter.magic),
      store.updatePage(doc.id, ids[1], filter: PageFilter.gray),
      store.updatePage(doc.id, ids[2], filter: PageFilter.bw),
      store.rename(doc.id, 'X'),
    ]);
    final after = ok(await store.getDocument(doc.id));
    expect(after.pages.map((p) => p.filter), [PageFilter.magic, PageFilter.gray, PageFilter.bw]);
    expect(after.title, 'X');
  });

  test('corrupt meta is reported, not crashing the list', () async {
    final good = ok(await store.createDocument(scans));
    final broken = Directory('${store.root.path}/docs/broken')..createSync(recursive: true);
    File('${broken.path}/meta.json').writeAsStringSync('{oops');
    final list = ok(await store.listDocuments());
    expect(list.single.id, good.id);
    expect(store.corruptIds, ['broken']);
  });

  test('recovers meta.json.tmp left by a crash and re-renders missing output', () async {
    final doc = ok(await store.createDocument(scans));
    final meta = File('${store.docDir(doc.id).path}/meta.json');
    await meta.rename('${meta.path}.tmp');
    await store.outputFile(doc.id, doc.pages.first.id).delete();
    final fixed = ok(await store.ensureRendered(doc.id));
    expect(fixed.pages, hasLength(3));
    expect(await store.outputFile(doc.id, doc.pages.first.id).exists(), isTrue);
  });
}
