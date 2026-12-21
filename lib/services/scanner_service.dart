import 'package:flutter/services.dart';
import 'package:google_mlkit_document_scanner/google_mlkit_document_scanner.dart';
import 'package:image_picker/image_picker.dart';

import '../core/result.dart';

/// Captures pages. Primary path: Google ML Kit Document Scanner, which runs
/// fully on-device and provides edge detection, perspective flattening,
/// auto-capture and the "Clean" tool that erases fingers and stains.
/// Fallback path (no Play services / module not available): image_picker.
class ScannerService {
  static const maxPages = 100;

  Future<Result<List<String>>> scan({bool fromGallery = false}) async {
    final scanner = DocumentScanner(
      options: DocumentScannerOptions(
        documentFormats: const {DocumentFormat.jpeg},
        mode: ScannerMode.full,
        pageLimit: maxPages,
        isGalleryImport: true, // the scanner UI always offers a gallery button
      ),
    );
    try {
      final result = await scanner.scanDocument();
      final images = result.images ?? const <String>[];
      if (images.isEmpty) {
        return const Err(AppError(ErrorCode.scanCancelled, 'تم إلغاء المسح.'));
      }
      return Ok(images);
    } on PlatformException catch (e) {
      final msg = '${e.code} ${e.message}'.toLowerCase();
      if (msg.contains('cancel')) {
        return Err(AppError(ErrorCode.scanCancelled, 'تم إلغاء المسح.', {'code': e.code}));
      }
      return Err(AppError(
        ErrorCode.scannerUnavailable,
        'الماسح الذكي غير متاح الآن (يحتاج خدمات Google Play واتصالاً لأول مرة لتنزيل الوحدة). '
            'يمكنك استخدام الكاميرا العادية أو المعرض.',
        {'code': e.code, 'message': e.message},
      ));
    } catch (e) {
      return Err(AppError(ErrorCode.scannerUnavailable, 'تعذّر تشغيل الماسح.', {'exception': e.toString()}));
    } finally {
      try {
        await scanner.close();
      } catch (_) {/* already closed */}
    }
  }

  /// Fallback: plain camera photo (no auto crop).
  Future<Result<List<String>>> pickFromCamera() async {
    try {
      final x = await ImagePicker().pickImage(source: ImageSource.camera, imageQuality: 95);
      if (x == null) return const Err(AppError(ErrorCode.scanCancelled, 'تم الإلغاء.'));
      return Ok([x.path]);
    } catch (e) {
      return Err(AppError(ErrorCode.scannerUnavailable, 'تعذّر فتح الكاميرا.', {'exception': e.toString()}));
    }
  }

  /// Fallback: pick several images from the gallery.
  Future<Result<List<String>>> pickFromGallery() async {
    try {
      final xs = await ImagePicker().pickMultiImage(imageQuality: 95, limit: maxPages);
      if (xs.isEmpty) return const Err(AppError(ErrorCode.scanCancelled, 'تم الإلغاء.'));
      return Ok(xs.map((x) => x.path).toList());
    } catch (e) {
      return Err(AppError(ErrorCode.scannerUnavailable, 'تعذّر فتح المعرض.', {'exception': e.toString()}));
    }
  }
}
