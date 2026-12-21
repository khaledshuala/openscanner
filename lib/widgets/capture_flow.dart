import 'package:material_ui/material_ui.dart';

import '../app_services.dart';
import '../core/result.dart';
import '../models/scan_document.dart';
import 'ui_helpers.dart';

enum CaptureSource { smartScanner, camera, gallery }

/// Bottom sheet that lets the user choose how to capture pages.
Future<CaptureSource?> chooseCaptureSource(BuildContext context) => showModalBottomSheet<CaptureSource>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: const Icon(Icons.document_scanner_outlined),
            title: const Text('الماسح الذكي'),
            subtitle: const Text('قص تلقائي، تسوية الورقة، مسح الأصابع والبقع'),
            onTap: () => Navigator.pop(ctx, CaptureSource.smartScanner),
          ),
          ListTile(
            leading: const Icon(Icons.photo_camera_outlined),
            title: const Text('كاميرا عادية'),
            subtitle: const Text('صورة واحدة مع تحسين تلقائي'),
            onTap: () => Navigator.pop(ctx, CaptureSource.camera),
          ),
          ListTile(
            leading: const Icon(Icons.photo_library_outlined),
            title: const Text('استيراد صور من المعرض'),
            onTap: () => Navigator.pop(ctx, CaptureSource.gallery),
          ),
        ]),
      ),
    );

/// Captures pages and stores them. Creates a new document when [docId] is
/// null, otherwise appends pages. Returns the saved document or null.
Future<ScanDocument?> captureAndStore(BuildContext context, CaptureSource source, {String? docId}) async {
  final services = AppServices.instance;
  Result<List<String>> captured;
  var filter = PageFilter.original; // the smart scanner already applied the user's filter
  switch (source) {
    case CaptureSource.smartScanner:
      captured = await services.scanner.scan();
      if (captured case Err(:final error) when error.errorCode == ErrorCode.scannerUnavailable) {
        if (!context.mounted) return null;
        showError(context, error);
        captured = await services.scanner.pickFromCamera();
        filter = PageFilter.magic;
      }
    case CaptureSource.camera:
      captured = await services.scanner.pickFromCamera();
      filter = PageFilter.magic;
    case CaptureSource.gallery:
      captured = await services.scanner.pickFromGallery();
      filter = PageFilter.auto;
  }
  if (!context.mounted) return null;
  switch (captured) {
    case Err(:final error):
      showError(context, error);
      return null;
    case Ok(:final value):
      final saved = await withProgress(
        context,
        'جارٍ حفظ وتحسين ${value.length} صفحة...',
        () => docId == null
            ? services.store.createDocument(value, filter: filter)
            : services.store.addPages(docId, value, filter: filter),
      );
      if (!context.mounted) return null;
      switch (saved) {
        case Ok(:final value):
          return value;
        case Err(:final error):
          showError(context, error);
          return null;
      }
  }
}
