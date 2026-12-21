import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:image/image.dart' as img;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../core/result.dart';
import '../l10n/tr.dart';
import '../models/scan_document.dart';

enum ExportFormat {
  pdf('PDF', 'pdf', 'application/pdf'),
  jpg('صور JPG', 'jpg', 'image/jpeg'),
  png('صور PNG', 'png', 'image/png'),
  zip('ملف ZIP للصور', 'zip', 'application/zip');

  const ExportFormat(this._label, this.extension, this.mimeType);
  final String _label;
  String get label => tr(_label);
  final String extension;
  final String mimeType;
}

enum ExportQuality {
  high('جودة عالية', 0, 92),
  email('حجم صغير (للإيميل)', 1600, 70);

  const ExportQuality(this._label, this.maxEdge, this.jpegQuality);
  final String _label;
  String get label => tr(_label);

  /// 0 = keep size.
  final int maxEdge;
  final int jpegQuality;
}

enum PdfPageSize {
  a4('A4'),
  original('حجم الصورة');

  const PdfPageSize(this._label);
  final String _label;
  String get label => tr(_label);
}

class ExportRequest {
  const ExportRequest({
    required this.title,
    required this.pageFiles,
    required this.format,
    this.quality = ExportQuality.high,
    this.pageSize = PdfPageSize.a4,
  });

  final String title;
  final List<String> pageFiles;
  final ExportFormat format;
  final ExportQuality quality;
  final PdfPageSize pageSize;
}

/// One exported file on disk.
class ExportedFile {
  const ExportedFile(this.path, this.name, this.mimeType);
  final String path;
  final String name;
  final String mimeType;
}

/// Builds export files in [outDir] (usually a temp folder). CPU work runs in an isolate.
class ExportService {
  ExportService(this.outDir);
  final Directory outDir;

  Future<Result<List<ExportedFile>>> export(ExportRequest req) => guard(
        ErrorCode.exportFailed,
        'تعذّر إنشاء الملف.',
        () async {
          if (req.pageFiles.isEmpty) {
            throw const AppErrorException(AppError(ErrorCode.exportFailed, 'المستند لا يحتوي على صفحات.'));
          }
          final pages = <Uint8List>[];
          for (final path in req.pageFiles) {
            pages.add(await File(path).readAsBytes());
          }
          final dir = Directory('${outDir.path}/export_${DateTime.now().microsecondsSinceEpoch}');
          await dir.create(recursive: true);
          final base = safeFileName(req.title);
          final built = await Isolate.run(() => buildFiles(req.format, req.quality, req.pageSize, req.title, pages));
          final result = <ExportedFile>[];
          for (var i = 0; i < built.length; i++) {
            final name = built.length == 1
                ? '$base.${req.format.extension}'
                : '$base - ${(i + 1).toString().padLeft(2, '0')}.${req.format.extension}';
            final f = File('${dir.path}/$name');
            await f.writeAsBytes(built[i], flush: true);
            result.add(ExportedFile(f.path, name, req.format.mimeType));
          }
          return result;
        },
        context: {'format': req.format.name, 'pages': req.pageFiles.length},
      );

  /// Pure function (isolate-safe): returns one blob per output file.
  static Future<List<Uint8List>> buildFiles(
    ExportFormat format,
    ExportQuality quality,
    PdfPageSize size,
    String title,
    List<Uint8List> pages,
  ) async {
    switch (format) {
      case ExportFormat.pdf:
        return [await buildPdf(title, pages.map((p) => _prepareJpeg(p, quality)).toList(), size)];
      case ExportFormat.jpg:
        return pages.map((p) => _prepareJpeg(p, quality)).toList();
      case ExportFormat.png:
        return pages.map((p) {
          final image = _decodeScaled(p, quality.maxEdge);
          return img.encodePng(image, level: 6);
        }).toList();
      case ExportFormat.zip:
        final archive = Archive();
        for (var i = 0; i < pages.length; i++) {
          final data = _prepareJpeg(pages[i], quality);
          archive.addFile(ArchiveFile('page_${(i + 1).toString().padLeft(3, '0')}.jpg', data.length, data));
        }
        return [Uint8List.fromList(ZipEncoder().encode(archive))];
    }
  }

  static img.Image _decodeScaled(Uint8List bytes, int maxEdge) {
    final image = img.decodeImage(bytes);
    if (image == null) throw const FormatException('cannot decode page');
    if (maxEdge <= 0) return image;
    final longest = image.width > image.height ? image.width : image.height;
    if (longest <= maxEdge) return image;
    final s = maxEdge / longest;
    return img.copyResize(image,
        width: (image.width * s).round(),
        height: (image.height * s).round(),
        interpolation: img.Interpolation.average);
  }

  static Uint8List _prepareJpeg(Uint8List bytes, ExportQuality q) {
    if (q == ExportQuality.high) return bytes; // already JPEG from the renderer
    return img.encodeJpg(_decodeScaled(bytes, q.maxEdge), quality: q.jpegQuality);
  }

  static Future<Uint8List> buildPdf(String title, List<Uint8List> jpegPages, PdfPageSize size) {
    final doc = pw.Document(title: title, creator: 'OpenScanner', producer: 'OpenScanner');
    for (final bytes in jpegPages) {
      final image = pw.MemoryImage(bytes);
      final w = (image.width ?? 1).toDouble(), h = (image.height ?? 1).toDouble();
      final landscape = w > h;
      final PdfPageFormat format;
      if (size == PdfPageSize.a4) {
        format = landscape ? PdfPageFormat.a4.landscape : PdfPageFormat.a4;
      } else {
        // Keep the aspect ratio, long edge = A4 long edge (in points).
        final longEdge = PdfPageFormat.a4.height;
        format = landscape
            ? PdfPageFormat(longEdge, longEdge * h / w)
            : PdfPageFormat(longEdge * w / h, longEdge);
      }
      doc.addPage(pw.Page(
        pageFormat: format,
        margin: pw.EdgeInsets.zero,
        build: (_) => pw.Center(child: pw.Image(image, fit: pw.BoxFit.contain)),
      ));
    }
    return doc.save();
  }
}
