import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/result.dart';
import '../models/scan_document.dart';
import 'autofill.dart';
import 'document_store.dart';
import 'text_tools.dart';

/// On-device OCR (Tesseract, Arabic + English + German) and a background
/// indexer that keeps every page's text up to date for search.
class OcrService extends ChangeNotifier {
  OcrService(this.store, this.dataRoot, {this.languages = 'ara+eng+deu'});

  static const _ch = MethodChannel('openscanner/native');
  static const _models = ['ara', 'eng', 'deu'];

  final DocumentStore store;

  /// Folder that will contain `tessdata/`.
  final Directory dataRoot;
  String languages;

  bool _ready = false;
  final _queue = <String>[]; // doc ids
  bool _running = false;
  int pendingPages = 0;

  Future<void> _ensureModels() async {
    if (_ready) return;
    final dir = Directory('${dataRoot.path}/tessdata');
    await dir.create(recursive: true);
    for (final m in _models) {
      final f = File('${dir.path}/$m.traineddata');
      if (await f.exists() && await f.length() > 1000) continue;
      final data = await rootBundle.load('assets/tessdata/$m.traineddata');
      final tmp = File('${f.path}.tmp');
      await tmp.writeAsBytes(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes), flush: true);
      await tmp.rename(f.path);
    }
    _ready = true;
  }

  /// Recognises the text of an image file.
  Future<Result<String>> recognise(String imagePath) => guard(ErrorCode.ocrFailed, 'تعذّرت قراءة النص.', () async {
        await _ensureModels();
        final text = await _ch.invokeMethod<String>(
            'ocr', {'dataDir': dataRoot.path, 'langs': languages, 'path': imagePath});
        return cleanOcr(text ?? '');
      });

  /// Words with their boxes (normalised to the image), for filling forms.
  Future<Result<(List<OcrWord>, double)>> words(String imagePath) =>
      guard(ErrorCode.ocrFailed, 'تعذّرت قراءة النص.', () async {
        await _ensureModels();
        final r = await _ch.invokeMapMethod<String, Object?>(
            'ocrWords', {'dataDir': dataRoot.path, 'langs': languages, 'path': imagePath});
        final w = (r?['w'] as num?)?.toDouble() ?? 0, h = (r?['h'] as num?)?.toDouble() ?? 0;
        final list = r?['words'];
        final out = <OcrWord>[];
        if (list is List && w > 0 && h > 0) {
          for (final e in list) {
            final word = OcrWord.tryParse(e, w, h);
            // Very low confidence words are mostly noise (lines, stamps).
            final conf = e is List && e.length > 5 && e[5] is num ? (e[5] as num).toDouble() : 100;
            if (word != null && conf >= 30) out.add(word);
          }
        }
        return (out, w > 0 ? h / w : 1.414);
      });

  /// Text of a page: cached, or recognised now and stored.
  Future<Result<String>> textOf(String docId, ScanPage page) async {
    final cached = await store.pageText(docId, page);
    if (cached != null) return Ok(cached);
    final r = await recognise(store.outputFile(docId, page.id).path);
    if (r case Ok(:final value)) await store.savePageText(docId, page, value);
    return r;
  }

  /// Queues a document for background indexing.
  void enqueue(String docId) {
    if (!_queue.contains(docId)) _queue.add(docId);
    _pump();
  }

  /// Indexes every document that has pages without text.
  Future<void> indexAll() async {
    final r = await store.listDocuments();
    for (final d in r.valueOrNull ?? const <ScanDocument>[]) {
      enqueue(d.id);
    }
  }

  Future<void> _pump() async {
    if (_running) return;
    _running = true;
    try {
      while (_queue.isNotEmpty) {
        final id = _queue.removeAt(0);
        final doc = (await store.getDocument(id)).valueOrNull;
        if (doc == null) continue;
        final todo = <ScanPage>[];
        for (final p in doc.pages) {
          if (await store.pageText(id, p) == null) todo.add(p);
        }
        pendingPages += todo.length;
        notifyListeners();
        for (final p in todo) {
          if (await store.outputFile(id, p.id).exists()) {
            final r = await recognise(store.outputFile(id, p.id).path);
            if (r case Ok(:final value)) await store.savePageText(id, p, value);
          }
          pendingPages = (pendingPages - 1).clamp(0, 1 << 30);
          notifyListeners();
        }
      }
    } finally {
      _running = false;
      notifyListeners();
    }
  }

  /// All pages with their text, for search and the assistant.
  Future<List<SearchDoc>> corpus() async {
    final r = await store.listDocuments();
    final out = <SearchDoc>[];
    for (final d in r.valueOrNull ?? const <ScanDocument>[]) {
      for (var i = 0; i < d.pages.length; i++) {
        final t = await store.pageText(d.id, d.pages[i]) ?? '';
        out.add(SearchDoc(docId: d.id, pageIndex: i, title: d.title, text: t));
      }
      if (d.pages.isEmpty) out.add(SearchDoc(docId: d.id, pageIndex: 0, title: d.title, text: ''));
    }
    return out;
  }
}

/// Removes OCR noise: empty lines, lone symbols, repeated spaces.
String cleanOcr(String raw) => raw
    .split('\n')
    .map((l) => l.replaceAll(RegExp(r'[ \t]+'), ' ').trim())
    .where((l) => l.isNotEmpty && RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(l))
    .join('\n');
