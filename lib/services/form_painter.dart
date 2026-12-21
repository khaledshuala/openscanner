import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:image/image.dart' as img;

import '../models/scan_document.dart';
import 'document_store.dart';
import 'signature_store.dart';

bool hasArabic(String s) => RegExp('[\u0600-\u06FF]').hasMatch(s);

String? _family(FormFont f) => switch (f) {
      FormFont.sans => null,
      FormFont.serif => 'serif',
      FormFont.mono => 'monospace',
      FormFont.hand => 'Caveat',
    };

/// Draws a page's filled-in items. The same code paints the editor, the
/// thumbnails and the exported files, so what you see is what you export.
class FormPainter {
  const FormPainter(this.layer, this.signatures);
  final FormLayer layer;
  final Map<String, ui.Image> signatures;

  static TextPainter textPainter(TextAnnotation a, double pageWidth) {
    final fs = math.max(1.0, a.size * pageWidth);
    final style = TextStyle(
      fontSize: fs,
      height: 1.15,
      color: Color(a.color),
      fontWeight: a.bold ? FontWeight.w700 : FontWeight.w400,
      fontFamily: _family(a.font),
      fontFamilyFallback: a.font == FormFont.hand ? const ['ArefRuqaa'] : null,
    );
    return TextPainter(
      text: TextSpan(text: a.text.isEmpty ? ' ' : a.text, style: style),
      textDirection: hasArabic(a.text) ? TextDirection.rtl : TextDirection.ltr,
      textAlign: switch (a.align) {
        TextAlignKind.start => TextAlign.left,
        TextAlignKind.center => TextAlign.center,
        TextAlignKind.end => TextAlign.right,
      },
    )..layout();
  }

  /// Box of an item on a page of [size] (for drawing and hit-testing).
  Rect boundsOf(Annotation a, Size size) {
    switch (a) {
      case TextAnnotation():
        final tp = textPainter(a, size.width);
        final x = a.cx * size.width, y = a.cy * size.height;
        final left = switch (a.align) {
          TextAlignKind.start => x,
          TextAlignKind.center => x - tp.width / 2,
          TextAlignKind.end => x - tp.width,
        };
        return Rect.fromLTWH(left, y - tp.height / 2, tp.width, tp.height);
      case MarkAnnotation():
        final s = a.size * size.width;
        return Rect.fromCenter(center: Offset(a.cx * size.width, a.cy * size.height), width: s, height: s);
      case SignatureAnnotation():
        final w = a.width * size.width;
        final im = signatures[a.signatureId];
        final h = im == null ? w * 0.4 : w * im.height / im.width;
        return Rect.fromCenter(center: Offset(a.cx * size.width, a.cy * size.height), width: w, height: h);
    }
  }

  void paint(Canvas canvas, Size size, {bool placeholders = false}) {
    for (final a in layer.items) {
      final r = boundsOf(a, size);
      switch (a) {
        case TextAnnotation():
          textPainter(a, size.width).paint(canvas, r.topLeft);
        case MarkAnnotation():
          final p = Paint()
            ..color = Color(a.color)
            ..style = PaintingStyle.stroke
            ..strokeWidth = math.max(1.0, r.width * 0.14)
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round;
          switch (a.kind) {
            case MarkKind.check:
              canvas.drawPath(
                  Path()
                    ..moveTo(r.left + r.width * 0.12, r.top + r.height * 0.55)
                    ..lineTo(r.left + r.width * 0.4, r.top + r.height * 0.82)
                    ..lineTo(r.left + r.width * 0.9, r.top + r.height * 0.18),
                  p);
            case MarkKind.cross:
              final d = r.deflate(r.width * 0.15);
              canvas.drawLine(d.topLeft, d.bottomRight, p);
              canvas.drawLine(d.topRight, d.bottomLeft, p);
            case MarkKind.dot:
              canvas.drawCircle(r.center, r.width * 0.28, p..style = PaintingStyle.fill);
          }
        case SignatureAnnotation():
          final im = signatures[a.signatureId];
          if (im == null) {
            if (placeholders) {
              canvas.drawRect(
                  r,
                  Paint()
                    ..color = const Color(0x55C62828)
                    ..style = PaintingStyle.stroke
                    ..strokeWidth = 2);
            }
            continue;
          }
          canvas.save();
          canvas.translate(r.center.dx, r.center.dy);
          canvas.rotate(a.angle * math.pi / 180);
          canvas.drawImageRect(
            im,
            Rect.fromLTWH(0, 0, im.width.toDouble(), im.height.toDouble()),
            Rect.fromCenter(center: Offset.zero, width: r.width, height: r.height),
            Paint()..filterQuality = FilterQuality.high,
          );
          canvas.restore();
      }
    }
  }
}

/// Builds page files with the form drawn in (cached per content), and keeps
/// decoded signatures in memory.
class FormComposer {
  FormComposer(this.store, this.signatureStore, this.cacheDir);
  final DocumentStore store;
  final SignatureStore signatureStore;
  final Directory cacheDir;
  final _sigCache = <String, ui.Image>{};

  Future<Map<String, ui.Image>> signatures(Set<String> ids) async {
    final out = <String, ui.Image>{};
    for (final id in ids) {
      var im = _sigCache[id];
      if (im == null) {
        final f = signatureStore.file(id);
        if (!await f.exists()) continue;
        try {
          final codec = await ui.instantiateImageCodec(await f.readAsBytes());
          im = (await codec.getNextFrame()).image;
          _sigCache[id] = im;
        } catch (_) {
          continue;
        }
      }
      out[id] = im;
    }
    return out;
  }

  void forget(String signatureId) => _sigCache.remove(signatureId)?.dispose();

  /// The file that shows the page as the user sees it: the scan, or the scan
  /// with the form drawn in.
  Future<File> displayFile(String docId, ScanPage page) async {
    final base = store.outputFile(docId, page.id);
    if (page.form.isEmpty || !await base.exists()) return base;
    final sigs = await signatures(page.form.signatureIds);
    final key = '${page.renderKey}_${page.form.fingerprint}_${sigs.keys.join('.')}';
    final f = File('${cacheDir.path}/filled/${docId}_${page.id}_${_hash(key)}.jpg');
    if (await f.exists()) return f;
    final bytes = await composeJpeg(await base.readAsBytes(), page.form, sigs);
    await f.parent.create(recursive: true);
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsBytes(bytes, flush: true);
    await tmp.rename(f.path);
    return f;
  }

  /// Paths of [pages] ready for export, sharing or printing.
  Future<List<String>> pageFiles(String docId, List<ScanPage> pages) async =>
      [for (final p in pages) (await displayFile(docId, p)).path];

  static String _hash(String s) {
    var h = 0x811c9dc5;
    for (final c in s.codeUnits) {
      h = ((h ^ c) * 0x01000193) & 0xffffffff;
    }
    return h.toRadixString(16);
  }

  /// Draws [layer] onto the page image at full resolution.
  static Future<Uint8List> composeJpeg(Uint8List base, FormLayer layer, Map<String, ui.Image> sigs) async {
    final codec = await ui.instantiateImageCodec(base);
    final page = (await codec.getNextFrame()).image;
    final size = Size(page.width.toDouble(), page.height.toDouble());
    final rec = ui.PictureRecorder();
    final canvas = Canvas(rec);
    canvas.drawImage(page, Offset.zero, Paint());
    FormPainter(layer, sigs).paint(canvas, size);
    final out = await rec.endRecording().toImage(page.width, page.height);
    final data = await out.toByteData(format: ui.ImageByteFormat.rawRgba);
    final w = page.width, h = page.height;
    page.dispose();
    out.dispose();
    if (data == null) throw StateError('cannot read composed page');
    final rgba = data.buffer.asUint8List();
    return Isolate.run(() => img.encodeJpg(
        img.Image.fromBytes(width: w, height: h, bytes: rgba.buffer, numChannels: 4).convert(numChannels: 3),
        quality: 92));
  }
}
