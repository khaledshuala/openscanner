import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:uuid/uuid.dart';

import '../core/lock.dart';
import '../core/result.dart';
import '../models/scan_document.dart';
import 'image_enhancer.dart';
import 'page_ops.dart';

typedef PageRenderer = Future<Uint8List> Function(Uint8List bytes, ScanPage page);

/// Default renderer: runs the CPU-heavy work in a background isolate.
Future<Uint8List> isolateRenderer(Uint8List bytes, ScanPage page) => Isolate.run(
    () => ImageEnhancer.render(bytes, filter: page.filter, rotation: page.rotation, edits: page.edits));

/// Detects text skew of a (cropped) original photo.
Future<double> detectSkewInIsolate(Uint8List bytes, CropQuad? crop) => Isolate.run(() {
      var image = ImageEnhancer.decodeRgb(bytes, 1400);
      if (crop != null) image = PageOps.warp(image, crop);
      return PageOps.detectSkew(image);
    });

/// Detects the page outline of an original photo (for camera/gallery imports).
Future<CropQuad> detectCropInIsolate(Uint8List bytes) =>
    Isolate.run(() => PageOps.detectDocument(ImageEnhancer.decodeRgb(bytes, 1200)));

/// Local, private storage for scanned documents.
///
/// Layout: `<root>/docs/<docId>/{meta.json, orig/<pageId>.jpg, out/<pageId>.jpg}`
class DocumentStore {
  DocumentStore(this.root,
      {PageRenderer? renderer,
      Future<CropQuad> Function(Uint8List)? detector,
      Future<double> Function(Uint8List, CropQuad?)? skewDetector})
      : _render = renderer ?? isolateRenderer,
        _detect = detector ?? detectCropInIsolate,
        _skew = skewDetector ?? detectSkewInIsolate;

  final Future<double> Function(Uint8List, CropQuad?) _skew;

  final Directory root;
  final PageRenderer _render;
  final Future<CropQuad> Function(Uint8List) _detect;
  final _lock = AsyncLock();
  final _uuid = const Uuid();

  /// Ids of documents whose meta.json could not be read in the last listing.
  final List<String> corruptIds = [];

  Directory get _docsDir => Directory('${root.path}/docs');
  Directory docDir(String id) => Directory('${_docsDir.path}/$id');
  File _metaFile(String id) => File('${docDir(id).path}/meta.json');
  File originalFile(String docId, String pageId) => File('${docDir(docId).path}/orig/$pageId.jpg');
  File outputFile(String docId, String pageId) => File('${docDir(docId).path}/out/$pageId.jpg');

  // ------------------------------------------------------------------ read

  Future<Result<List<ScanDocument>>> listDocuments() => guard(
        ErrorCode.storageIo,
        'تعذّر قراءة المستندات المحفوظة.',
        () async {
          corruptIds.clear();
          if (!await _docsDir.exists()) return <ScanDocument>[];
          final docs = <ScanDocument>[];
          await for (final entity in _docsDir.list()) {
            if (entity is! Directory) continue;
            final id = entity.uri.pathSegments.where((s) => s.isNotEmpty).last;
            final r = await _readMeta(id);
            switch (r) {
              case Ok(:final value):
                docs.add(value);
              case Err():
                corruptIds.add(id);
            }
          }
          docs.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
          return docs;
        },
      );

  Future<Result<ScanDocument>> getDocument(String id) => _readMeta(id);

  Future<Result<ScanDocument>> _readMeta(String id) async {
    final f = _metaFile(id);
    try {
      if (!await f.exists()) {
        // Recover from a crash between write and rename.
        final tmp = File('${f.path}.tmp');
        if (await tmp.exists()) {
          await tmp.rename(f.path);
        } else {
          return Err(AppError(ErrorCode.notFound, 'المستند غير موجود.', {'docId': id}));
        }
      }
      return Ok(ScanDocument.fromJson(jsonDecode(await f.readAsString())));
    } on FormatException catch (e) {
      return Err(AppError(ErrorCode.metaCorrupt, 'ملف بيانات المستند تالف.', {'docId': id, 'error': e.message}));
    } on FileSystemException catch (e) {
      return Err(AppError(ErrorCode.storageIo, 'تعذّر قراءة المستند.', {'docId': id, 'error': e.toString()}));
    }
  }

  // ----------------------------------------------------------------- write

  Future<void> _writeMeta(ScanDocument doc) async {
    final f = _metaFile(doc.id);
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(jsonEncode(doc.toJson()), flush: true);
    await tmp.rename(f.path); // atomic on the same filesystem
  }

  /// Creates a new document from image files (e.g. scanner output in cache).
  /// Files are copied into private storage first, so the OS clearing its
  /// cache can never lose a page.
  Future<Result<ScanDocument>> createDocument(
    List<String> imagePaths, {
    String? title,
    PageFilter filter = PageFilter.original,
    bool autoCrop = false,
    bool autoFingers = false,
    bool autoDeskew = false,
    String? folderId,
  }) =>
      _lock.run(() => guard(ErrorCode.storageIo, 'تعذّر حفظ المستند.', () async {
            if (imagePaths.isEmpty) {
              throw const AppErrorException(AppError(ErrorCode.scanCancelled, 'لم يتم التقاط أي صفحة.'));
            }
            final id = _uuid.v4();
            final dir = docDir(id);
            await Directory('${dir.path}/orig').create(recursive: true);
            await Directory('${dir.path}/out').create(recursive: true);
            try {
              final pages = await _importPages(id, imagePaths, filter,
                  autoCrop: autoCrop, autoFingers: autoFingers, autoDeskew: autoDeskew);
              final now = DateTime.now();
              final doc = ScanDocument(
                id: id,
                title: ScanDocument.normalizeTitle(title ?? _defaultTitle(now)),
                createdAt: now,
                updatedAt: now,
                pages: List.unmodifiable(pages),
                folderId: folderId,
              );
              await _writeMeta(doc);
              return doc;
            } catch (_) {
              if (await dir.exists()) await dir.delete(recursive: true);
              rethrow;
            }
          }));

  Future<Result<ScanDocument>> addPages(String docId, List<String> imagePaths,
          {PageFilter filter = PageFilter.original, bool autoCrop = false, bool autoFingers = false, bool autoDeskew = false}) =>
      _mutate(docId, (doc) async {
        final pages = await _importPages(docId, imagePaths, filter,
            autoCrop: autoCrop, autoFingers: autoFingers, autoDeskew: autoDeskew);
        return doc.copyWith(pages: [...doc.pages, ...pages]);
      });

  Future<List<ScanPage>> _importPages(String docId, List<String> paths, PageFilter filter,
      {bool autoCrop = false, bool autoFingers = false, bool autoDeskew = false}) async {
    final pages = <ScanPage>[];
    final failures = <String>[];
    for (final path in paths) {
      final src = File(path);
      if (!await src.exists() || await src.length() == 0) {
        failures.add(path);
        continue;
      }
      var page = ScanPage(id: _uuid.v4(), filter: filter, edits: PageEdits(autoRemoveFingers: autoFingers));
      await src.copy(originalFile(docId, page.id).path);
      try {
        if (autoCrop) {
          final quad = await _detect(await originalFile(docId, page.id).readAsBytes());
          if (!quad.isFull) page = page.copyWith(edits: page.edits.copyWith(crop: quad));
        }
        if (autoDeskew) {
          final a = await _skew(await originalFile(docId, page.id).readAsBytes(), page.edits.crop);
          // Ignore tiny or implausible angles (photos, blank pages).
          if (a.abs() >= 0.5 && a.abs() <= 15) page = page.copyWith(edits: page.edits.copyWith(angle: a));
        }
        pages.add(await _renderPage(docId, page));
      } catch (e) {
        if (e is FileSystemException) rethrow;
        await originalFile(docId, page.id).delete();
        failures.add(path);
      }
    }
    if (pages.isEmpty) {
      throw AppErrorException(AppError(
        ErrorCode.imageDecode,
        'تعذّر قراءة الصور الملتقطة.',
        {'failed': failures},
      ));
    }
    return pages;
  }

  Future<ScanPage> _renderPage(String docId, ScanPage page) async {
    final bytes = await originalFile(docId, page.id).readAsBytes();
    final out = await _render(bytes, page);
    final target = outputFile(docId, page.id);
    final tmp = File('${target.path}.tmp');
    await tmp.writeAsBytes(out, flush: true);
    await tmp.rename(target.path);
    return page.copyWith(renderKey: page.wantedKey);
  }

  /// Changes filter/rotation of one page and re-renders it.
  Future<Result<ScanDocument>> updatePage(String docId, String pageId,
          {PageFilter? filter, int? rotation, PageEdits? edits, FormLayer? form}) =>
      _mutate(docId, (doc) async {
        final idx = doc.pages.indexWhere((p) => p.id == pageId);
        if (idx < 0) {
          throw AppErrorException(AppError(ErrorCode.notFound, 'الصفحة غير موجودة.', {'pageId': pageId}));
        }
        final old = doc.pages[idx];
        // Filled-in items follow the page when it is turned.
        final turn = rotation == null ? 0 : ((rotation - old.rotation) % 4 + 4) % 4;
        final changed =
            old.copyWith(filter: filter, rotation: rotation, edits: edits, form: (form ?? old.form).rotated(turn));
        final rendered = changed.isRenderFresh ? changed : await _renderPage(docId, changed);
        final pages = [...doc.pages]..[idx] = rendered;
        return doc.copyWith(pages: pages);
      });

  /// Applies one filter to every page.
  Future<Result<ScanDocument>> applyFilterToAll(String docId, PageFilter filter) =>
      _mutate(docId, (doc) async {
        final pages = <ScanPage>[];
        for (final p in doc.pages) {
          final changed = p.copyWith(filter: filter);
          pages.add(changed.isRenderFresh ? changed : await _renderPage(docId, changed));
        }
        return doc.copyWith(pages: pages);
      });

  /// Re-renders pages whose output is missing or stale (e.g. after an app kill).
  Future<Result<ScanDocument>> ensureRendered(String docId) => _mutate(docId, (doc) async {
        var dirty = false;
        final pages = <ScanPage>[];
        for (final p in doc.pages) {
          if (p.isRenderFresh && await outputFile(docId, p.id).exists()) {
            pages.add(p);
          } else {
            dirty = true;
            pages.add(await _renderPage(docId, p));
          }
        }
        return dirty ? doc.copyWith(pages: pages) : doc;
      });

  Future<Result<ScanDocument>> reorderPages(String docId, List<String> orderedIds) =>
      _mutate(docId, (doc) async {
        final byId = {for (final p in doc.pages) p.id: p};
        if (orderedIds.length != byId.length || !orderedIds.every(byId.containsKey)) {
          throw const AppErrorException(AppError(ErrorCode.storageIo, 'ترتيب الصفحات غير صالح.'));
        }
        return doc.copyWith(pages: [for (final id in orderedIds) byId[id]!]);
      });

  Future<Result<ScanDocument>> deletePage(String docId, String pageId) => _mutate(docId, (doc) async {
        final pages = doc.pages.where((p) => p.id != pageId).toList();
        if (pages.length == doc.pages.length) {
          throw AppErrorException(AppError(ErrorCode.notFound, 'الصفحة غير موجودة.', {'pageId': pageId}));
        }
        for (final f in [originalFile(docId, pageId), outputFile(docId, pageId), _textFile(docId, pageId)]) {
          if (await f.exists()) await f.delete();
        }
        return doc.copyWith(pages: pages);
      });

  /// Total bytes used by a document on disk.
  Future<int> documentSize(String docId) async {
    var total = 0;
    final dir = docDir(docId);
    if (!await dir.exists()) return 0;
    await for (final e in dir.list(recursive: true)) {
      if (e is File) total += await e.length();
    }
    return total;
  }

  /// Copies the original photo of a page (for editors that need the source).
  Future<Uint8List> readOriginal(String docId, String pageId) => originalFile(docId, pageId).readAsBytes();

  // ---------------------------------------------------------------- folders

  File get _foldersFile => File('${root.path}/folders.json');

  Future<List<DocFolder>> _readFolders() async {
    final f = _foldersFile;
    if (!await f.exists()) return [];
    try {
      final j = jsonDecode(await f.readAsString());
      if (j is! List) return [];
      final out = <DocFolder>[];
      for (final e in j) {
        try {
          out.add(DocFolder.fromJson(e));
        } on FormatException {
          // skip a broken entry, keep the rest
        }
      }
      return out;
    } on FormatException {
      return [];
    }
  }

  Future<void> _writeFolders(List<DocFolder> folders) async {
    await root.create(recursive: true);
    final tmp = File('${_foldersFile.path}.tmp');
    await tmp.writeAsString(jsonEncode(folders.map((f) => f.toJson()).toList()), flush: true);
    await tmp.rename(_foldersFile.path);
  }

  Future<Result<List<DocFolder>>> listFolders() =>
      guard(ErrorCode.storageIo, 'تعذّر قراءة المجلدات.', _readFolders);

  Future<Result<DocFolder>> createFolder(String name, {String? parentId}) =>
      _lock.run(() => guard(ErrorCode.storageIo, 'تعذّر إنشاء المجلد.', () async {
            final folders = await _readFolders();
            final f = DocFolder(
              id: _uuid.v4(),
              name: ScanDocument.normalizeTitle(name, fallback: 'مجلد جديد'),
              parentId: parentId != null && folders.any((x) => x.id == parentId) ? parentId : null,
              createdAt: DateTime.now(),
            );
            await _writeFolders([...folders, f]);
            return f;
          }));

  Future<Result<void>> renameFolder(String id, String name) =>
      _lock.run(() => guard(ErrorCode.storageIo, 'تعذّر تعديل المجلد.', () async {
            final folders = await _readFolders();
            await _writeFolders([for (final f in folders) f.id == id ? f.copyWith(name: name) : f]);
          }));

  /// Deletes a folder. Its documents and sub-folders move up to its parent (nothing is lost).
  Future<Result<void>> deleteFolder(String id) =>
      _lock.run(() => guard(ErrorCode.storageIo, 'تعذّر حذف المجلد.', () async {
            final folders = await _readFolders();
            final gone = folders.where((f) => f.id == id).firstOrNull;
            if (gone == null) return;
            final parent = gone.parentId;
            await _writeFolders([
              for (final f in folders)
                if (f.id != id) f.parentId == id ? f.copyWith(parentId: parent, clearParent: parent == null) : f,
            ]);
            if (await _docsDir.exists()) {
              await for (final e in _docsDir.list()) {
                if (e is! Directory) continue;
                final docId = e.uri.pathSegments.where((x) => x.isNotEmpty).last;
                final r = await _readMeta(docId);
                if (r case Ok(:final value) when value.folderId == id) {
                  await _writeMeta(value.copyWith(folderId: parent, clearFolder: parent == null));
                }
              }
            }
          }));

  /// Moves documents into [folderId] (null = top level).
  Future<Result<void>> moveDocuments(List<String> docIds, String? folderId) =>
      _lock.run(() => guard(ErrorCode.storageIo, 'تعذّر نقل المستندات.', () async {
            if (folderId != null && !(await _readFolders()).any((f) => f.id == folderId)) {
              throw const AppErrorException(AppError(ErrorCode.notFound, 'المجلد غير موجود.'));
            }
            for (final id in docIds) {
              final r = await _readMeta(id);
              if (r case Ok(:final value)) {
                await _writeMeta(value.copyWith(folderId: folderId, clearFolder: folderId == null));
              }
            }
          }));

  /// Combines several documents (in the given order) into one new document.
  /// Page files are copied, so the sources stay untouched.
  Future<Result<ScanDocument>> mergeDocuments(List<String> docIds, {required String title}) =>
      _lock.run(() => guard(ErrorCode.storageIo, 'تعذّر دمج المستندات.', () async {
            if (docIds.length < 2) {
              throw const AppErrorException(AppError(ErrorCode.storageIo, 'اختر مستندين على الأقل.'));
            }
            final id = _uuid.v4();
            final dir = docDir(id);
            await Directory('${dir.path}/orig').create(recursive: true);
            await Directory('${dir.path}/out').create(recursive: true);
            try {
              final pages = <ScanPage>[];
              String? folder;
              for (final srcId in docIds) {
                final r = await _readMeta(srcId);
                final src = switch (r) {
                  Ok(:final value) => value,
                  Err(:final error) => throw AppErrorException(error),
                };
                folder ??= src.folderId;
                for (final p in src.pages) {
                  final np = ScanPage(id: _uuid.v4(), filter: p.filter, rotation: p.rotation, edits: p.edits, form: p.form);
                  await originalFile(srcId, p.id).copy(originalFile(id, np.id).path);
                  final out = outputFile(srcId, p.id);
                  if (p.isRenderFresh && await out.exists()) {
                    await out.copy(outputFile(id, np.id).path);
                    pages.add(np.copyWith(renderKey: np.wantedKey));
                  } else {
                    pages.add(await _renderPage(id, np));
                  }
                  final text = _textFile(srcId, p.id);
                  if (await text.exists()) {
                    await Directory('${dir.path}/text').create(recursive: true);
                    final j = jsonDecode(await text.readAsString());
                    if (j is Map) {
                      j['key'] = np.wantedKey;
                      await _textFile(id, np.id).writeAsString(jsonEncode(j));
                    }
                  }
                }
              }
              final now = DateTime.now();
              final doc = ScanDocument(
                id: id,
                title: ScanDocument.normalizeTitle(title),
                createdAt: now,
                updatedAt: now,
                pages: List.unmodifiable(pages),
                folderId: folder,
              );
              await _writeMeta(doc);
              return doc;
            } catch (_) {
              if (await dir.exists()) await dir.delete(recursive: true);
              rethrow;
            }
          }));

  // ------------------------------------------------------------- page text

  File _textFile(String docId, String pageId) => File('${docDir(docId).path}/text/$pageId.json');

  /// Recognised text of a page, or null when missing or stale.
  Future<String?> pageText(String docId, ScanPage page) async {
    final f = _textFile(docId, page.id);
    try {
      if (!await f.exists()) return null;
      final j = jsonDecode(await f.readAsString());
      if (j is Map && j['key'] == page.wantedKey && j['text'] is String) return j['text'] as String;
    } catch (_) {}
    return null;
  }

  Future<void> savePageText(String docId, ScanPage page, String text) async {
    final f = _textFile(docId, page.id);
    await f.parent.create(recursive: true);
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(jsonEncode({'key': page.wantedKey, 'text': text}), flush: true);
    await tmp.rename(f.path);
  }

  Future<Result<ScanDocument>> rename(String docId, String title) =>
      _mutate(docId, (doc) async => doc.copyWith(title: title));

  Future<Result<void>> deleteDocument(String docId) =>
      _lock.run(() => guard(ErrorCode.storageIo, 'تعذّر حذف المستند.', () async {
            final dir = docDir(docId);
            if (await dir.exists()) await dir.delete(recursive: true);
          }));

  Future<Result<ScanDocument>> _mutate(
    String docId,
    Future<ScanDocument> Function(ScanDocument doc) change,
  ) =>
      _lock.run(() async {
        final current = await _readMeta(docId);
        if (current case Err(:final error)) return Err<ScanDocument>(error);
        return guard(ErrorCode.storageIo, 'تعذّر حفظ التعديل.', () async {
          final updated = await change((current as Ok<ScanDocument>).value);
          await _writeMeta(updated);
          return updated;
        }, context: {'docId': docId});
      });

  static String _defaultTitle(DateTime t) {
    String two(int v) => v.toString().padLeft(2, '0');
    return 'مستند ${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}.${two(t.minute)}';
  }
}
