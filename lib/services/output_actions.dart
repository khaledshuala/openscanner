import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_file_dialog/flutter_file_dialog.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';

import '../core/result.dart';
import 'export_service.dart';

/// What the user can do with exported files.
class OutputActions {
  Future<Result<void>> share(List<ExportedFile> files, {String? subject}) => guard(
        ErrorCode.shareFailed,
        'تعذّرت المشاركة.',
        () async {
          await SharePlus.instance.share(ShareParams(
            files: files.map((f) => XFile(f.path, mimeType: f.mimeType, name: f.name)).toList(),
            subject: subject,
          ));
        },
      );

  /// Saves via the Android system dialog (no storage permission needed).
  /// Returns the number of files saved (0 = cancelled).
  Future<Result<int>> saveToDevice(List<ExportedFile> files) => guard(
        ErrorCode.exportFailed,
        'تعذّر الحفظ في الجهاز.',
        () async {
          try {
            if (files.length == 1) {
              final path = await FlutterFileDialog.saveFile(
                params: SaveFileDialogParams(sourceFilePath: files.first.path, fileName: files.first.name),
              );
              return path == null ? 0 : 1;
            }
            final dir = await FlutterFileDialog.pickDirectory();
            if (dir == null) return 0;
            var saved = 0;
            for (final f in files) {
              final out = await FlutterFileDialog.saveFileToDirectory(
                directory: dir,
                data: await File(f.path).readAsBytes(),
                fileName: f.name,
                mimeType: f.mimeType,
              );
              if (out != null) saved++;
            }
            return saved;
          } on PlatformException catch (e) {
            throw AppErrorException(AppError(
              ErrorCode.exportFailed,
              'لا يوجد تطبيق ملفات لاختيار مكان الحفظ.',
              {'code': e.code, 'message': e.message},
            ));
          }
        },
      );

  Future<Result<bool>> printPdf(ExportedFile pdf) => guard(
        ErrorCode.printFailed,
        'تعذّرت الطباعة.',
        () async {
          final bytes = await File(pdf.path).readAsBytes();
          return Printing.layoutPdf(onLayout: (_) async => bytes, name: pdf.name);
        },
      );
}
