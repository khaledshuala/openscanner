import 'dart:io';

import 'package:flutter_file_dialog/flutter_file_dialog.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/tr.dart';
import 'package:printing/printing.dart';

import '../app_services.dart';
import '../core/result.dart';
import '../models/scan_document.dart';
import '../services/export_service.dart';
import 'ui_helpers.dart';

enum CaptureSource { smartScanner, camera, gallery, files }

/// Bottom sheet that lets the user choose how to capture pages.
Future<CaptureSource?> chooseCaptureSource(BuildContext context) => showModalBottomSheet<CaptureSource>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: const Icon(Icons.document_scanner_outlined),
            title: Text(tr('الماسح الذكي')),
            subtitle: Text(tr('قص تلقائي، تسوية الورقة، إزالة العناصر المتداخلة والبقع')),
            onTap: () => Navigator.pop(ctx, CaptureSource.smartScanner),
          ),
          ListTile(
            leading: const Icon(Icons.photo_camera_outlined),
            title: Text(tr('كاميرا عادية')),
            subtitle: Text(tr('مع كشف الحواف والتحسين تلقائياً')),
            onTap: () => Navigator.pop(ctx, CaptureSource.camera),
          ),
          ListTile(
            leading: const Icon(Icons.photo_library_outlined),
            title: Text(tr('استيراد صور من المعرض')),
            onTap: () => Navigator.pop(ctx, CaptureSource.gallery),
          ),
          ListTile(
            leading: const Icon(Icons.picture_as_pdf_outlined),
            title: Text(tr('استيراد ملف PDF أو صورة')),
            subtitle: Text(tr('لتعديله أو تحويله إلى صيغة أخرى')),
            onTap: () => Navigator.pop(ctx, CaptureSource.files),
          ),
        ]),
      ),
    );

/// Picks a PDF or image file; PDFs are rasterised to one image per page.
Future<Result<List<String>>> _pickFile() async {
  try {
    final path = await FlutterFileDialog.pickFile(
      params: const OpenFileDialogParams(mimeTypesFilter: ['application/pdf', 'image/*']),
    );
    if (path == null) return Err(AppError(ErrorCode.scanCancelled, tr('تم الإلغاء.')));
    final bytes = await File(path).readAsBytes();
    final isPdf = bytes.length > 4 && String.fromCharCodes(bytes.sublist(0, 4)) == '%PDF';
    if (!isPdf) return Ok([path]);
    final dir = Directory('${AppServices.instance.tempDir.path}/pdf_${DateTime.now().microsecondsSinceEpoch}');
    await dir.create(recursive: true);
    final out = <String>[];
    var i = 0;
    await for (final page in Printing.raster(bytes, dpi: 200)) {
      final f = File('${dir.path}/p${(i++).toString().padLeft(3, '0')}.png');
      await f.writeAsBytes(await page.toPng());
      out.add(f.path);
    }
    if (out.isEmpty) return Err(AppError(ErrorCode.imageDecode, tr('ملف PDF فارغ أو تالف.')));
    return Ok(out);
  } catch (e) {
    return Err(AppError(ErrorCode.imageDecode, tr('تعذّر فتح الملف (قد يكون محمياً بكلمة سر).'), {'exception': '$e'}));
  }
}

/// Captures pages and stores them. Creates a new document when [docId] is
/// null, otherwise appends pages. Returns the saved document or null.
Future<ScanDocument?> captureAndStore(BuildContext context, CaptureSource source,
    {String? docId, String? folderId}) async {
  final services = AppServices.instance;
  final settings = services.settings;
  Result<List<String>> captured;
  // The smart scanner already crops and applies the user's filter.
  var filter = PageFilter.original;
  var autoCrop = false;
  switch (source) {
    case CaptureSource.smartScanner:
      captured = await services.scanner.scan();
      if (captured case Err(:final error) when error.errorCode == ErrorCode.scannerUnavailable) {
        if (!context.mounted) return null;
        showError(context, error);
        captured = await services.scanner.pickFromCamera();
        filter = settings.cameraFilter;
        autoCrop = settings.autoCrop;
      }
    case CaptureSource.camera:
      captured = await services.scanner.pickFromCamera();
      filter = settings.cameraFilter;
      autoCrop = settings.autoCrop;
    case CaptureSource.gallery:
      captured = await services.scanner.pickFromGallery();
      filter = settings.cameraFilter;
      autoCrop = settings.autoCrop;
    case CaptureSource.files:
      captured = await _pickFile();
  }
  if (!context.mounted) return null;
  switch (captured) {
    case Err(:final error):
      showError(context, error);
      return null;
    case Ok(:final value):
      final saved = await withProgress(
        context,
        tr('جارٍ حفظ وتحسين {n} صفحة...', {'n': value.length}),
        () => docId == null
            ? services.store.createDocument(value,
                filter: filter,
                autoCrop: autoCrop,
                autoFingers: settings.autoFingers,
                autoDeskew: settings.autoDeskew,
                folderId: folderId)
            : services.store.addPages(docId, value,
                filter: filter,
                autoCrop: autoCrop,
                autoFingers: settings.autoFingers,
                autoDeskew: settings.autoDeskew),
      );
      if (!context.mounted) return null;
      switch (saved) {
        case Ok(:final value):
          if (docId == null && settings.autoSaveAfterScan && settings.saveFolderUri != null) {
            await autoSaveDocument(context, value);
          }
          return value;
        case Err(:final error):
          showError(context, error);
          return null;
      }
  }
}

/// Writes the document in the default format into the chosen folder.
Future<void> autoSaveDocument(BuildContext context, ScanDocument doc) async {
  final s = AppServices.instance;
  final req = ExportRequest(
    title: doc.title,
    pageFiles: [for (final p in doc.pages) s.store.outputFile(doc.id, p.id).path],
    format: s.settings.defaultFormat,
    quality: s.settings.defaultQuality,
    pageSize: s.settings.pageSize,
  );
  final files = await s.exporter.export(req);
  if (!context.mounted) return;
  switch (files) {
    case Ok(:final value):
      final r = await s.actions.saveToDevice(value);
      if (!context.mounted) return;
      switch (r) {
        case Ok():
          showInfo(context, tr('حُفظ تلقائياً في «{f}»', {'f': s.settings.saveFolderName}));
        case Err(:final error):
          showError(context, error);
      }
    case Err(:final error):
      showError(context, error);
  }
}
