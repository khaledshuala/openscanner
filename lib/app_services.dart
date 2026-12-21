import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'services/document_store.dart';
import 'services/export_service.dart';
import 'services/output_actions.dart';
import 'services/scanner_service.dart';

/// Simple service locator, created once at start-up.
class AppServices {
  AppServices._(this.store, this.exporter, this.scanner, this.actions);

  final DocumentStore store;
  final ExportService exporter;
  final ScannerService scanner;
  final OutputActions actions;

  static late final AppServices instance;

  static Future<void> init() async {
    final docs = await getApplicationDocumentsDirectory();
    final root = Directory('${docs.path}/openscanner');
    await root.create(recursive: true);
    final tmp = Directory('${(await getTemporaryDirectory()).path}/openscanner_exports');
    // Old exports are only needed while sharing; clear them on every start.
    try {
      if (await tmp.exists()) await tmp.delete(recursive: true);
    } catch (_) {}
    await tmp.create(recursive: true);
    instance = AppServices._(DocumentStore(root), ExportService(tmp), ScannerService(), OutputActions());
  }
}
