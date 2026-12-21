import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:openscanner/services/export_service.dart';

import 'test_images.dart';

void main() {
  final pages = [shadowedPageJpeg(), img.encodeJpg(img.Image(width: 900, height: 500))];

  int pdfPageCount(Uint8List pdf) =>
      RegExp(r'/Type\s*/Page[^s]').allMatches(String.fromCharCodes(pdf)).length;

  test('PDF has one page per scan and a valid header', () async {
    final out = await ExportService.buildFiles(ExportFormat.pdf, ExportQuality.high, PdfPageSize.a4, 'تجربة', pages);
    expect(out, hasLength(1));
    expect(String.fromCharCodes(out.single.sublist(0, 5)), '%PDF-');
    expect(pdfPageCount(out.single), 2);
  });

  test('email quality is smaller than high quality', () async {
    final big = [img.encodeJpg(img.Image(width: 3000, height: 4000)..clear(img.ColorRgb8(200, 180, 160)), quality: 95)];
    final hi = await ExportService.buildFiles(ExportFormat.jpg, ExportQuality.high, PdfPageSize.a4, 't', big);
    final lo = await ExportService.buildFiles(ExportFormat.jpg, ExportQuality.email, PdfPageSize.a4, 't', big);
    expect(img.decodeJpg(lo.single)!.height, 1600);
    expect(lo.single.length, lessThan(hi.single.length));
  });

  test('PNG and ZIP outputs', () async {
    final png = await ExportService.buildFiles(ExportFormat.png, ExportQuality.high, PdfPageSize.a4, 't', pages);
    expect(png, hasLength(2));
    expect(img.decodePng(png.first), isNotNull);
    final zip = await ExportService.buildFiles(ExportFormat.zip, ExportQuality.high, PdfPageSize.a4, 't', pages);
    final archive = ZipDecoder().decodeBytes(zip.single);
    expect(archive.files.map((f) => f.name), ['page_001.jpg', 'page_002.jpg']);
  });

  test('export() writes safely named files and errors on empty input', () async {
    final tmp = await Directory.systemTemp.createTemp('os_exp');
    addTearDown(() => tmp.delete(recursive: true));
    final p1 = File('${tmp.path}/a.jpg')..writeAsBytesSync(pages.first);
    final svc = ExportService(tmp);
    final r = await svc.export(ExportRequest(title: 'فاتورة: كهرباء/12', pageFiles: [p1.path], format: ExportFormat.pdf));
    final files = r.valueOrNull!;
    expect(files.single.name, 'فاتورة_ كهرباء_12.pdf');
    expect(File(files.single.path).existsSync(), isTrue);

    final empty = await svc.export(const ExportRequest(title: 't', pageFiles: [], format: ExportFormat.pdf));
    expect(empty.errorOrNull?.toJson()['errorCode'], 'ERR_EXPORT_FAILED');
  });
}
