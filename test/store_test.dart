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

  test('folders: create, move docs, delete folder moves docs up', () async {
    final parent = ok(await store.createFolder('عمل'));
    final child = ok(await store.createFolder('فواتير', parentId: parent.id));
    final doc = ok(await store.createDocument([scans[0]], folderId: child.id));
    expect(doc.folderId, child.id);
    final d2 = ok(await store.createDocument([scans[1]]));
    ok(await store.moveDocuments([d2.id], parent.id));
    expect(ok(await store.getDocument(d2.id)).folderId, parent.id);
    expect((await store.moveDocuments([d2.id], 'nope')).isOk, isFalse);

    ok(await store.deleteFolder(child.id));
    expect(ok(await store.getDocument(doc.id)).folderId, parent.id, reason: 'doc moved to parent');
    expect(ok(await store.listFolders()).map((f) => f.id), [parent.id]);
    ok(await store.renameFolder(parent.id, 'Arbeit'));
    expect(ok(await store.listFolders()).single.name, 'Arbeit');
  });

  test('merge combines pages in order and keeps sources', () async {
    final a = ok(await store.createDocument([scans[0], scans[1]]));
    final b = ok(await store.createDocument([scans[2]]));
    await store.savePageText(a.id, a.pages.first, 'مرحبا Rechnung');
    final m = ok(await store.mergeDocuments([b.id, a.id], title: 'مدمج'));
    expect(m.pages, hasLength(3));
    expect(m.title, 'مدمج');
    for (final p in m.pages) {
      expect(await store.outputFile(m.id, p.id).exists(), isTrue);
    }
    expect(await store.pageText(m.id, m.pages[1]), 'مرحبا Rechnung', reason: 'OCR text travels with the page');
    expect(ok(await store.listDocuments()), hasLength(3));
    expect((await store.mergeDocuments([a.id], title: 'x')).isOk, isFalse);
  });

  test('page text is invalidated when the page is edited', () async {
    var doc = ok(await store.createDocument([scans[0]]));
    await store.savePageText(doc.id, doc.pages.first, 'hello');
    expect(await store.pageText(doc.id, doc.pages.first), 'hello');
    doc = ok(await store.updatePage(doc.id, doc.pages.first.id, rotation: 1));
    expect(await store.pageText(doc.id, doc.pages.first), isNull);
  });

  test('filled form is saved, kept apart from the render key, and turns with the page', () async {
    var doc = ok(await store.createDocument([scans[0]]));
    final p = doc.pages.first;
    const layer = FormLayer([MarkAnnotation(id: 'm', cx: 0.1, cy: 0.2)]);
    doc = ok(await store.updatePage(doc.id, p.id, form: layer));
    expect(doc.pages.first.form, layer);
    expect(doc.pages.first.renderKey, p.renderKey, reason: 'filling never re-renders the scan');
    doc = ok(await store.updatePage(doc.id, p.id, rotation: 1));
    final m = doc.pages.first.form.items.single;
    expect(m.cx, closeTo(0.8, 1e-9));
    expect(m.cy, closeTo(0.1, 1e-9));
    final reloaded = ok(await store.getDocument(doc.id));
    expect(reloaded.pages.first.form.items.single.cx, closeTo(0.8, 1e-9));
  });
}
