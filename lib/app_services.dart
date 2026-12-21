import 'dart:io';

import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

import 'services/document_store.dart';
import 'services/export_service.dart';
import 'services/form_painter.dart';
import 'services/native_bridge.dart';
import 'services/ocr_service.dart';
import 'services/output_actions.dart';
import 'services/profile.dart';
import 'services/scanner_service.dart';
import 'services/settings.dart';
import 'services/signature_store.dart';
import 'services/update_service.dart';

/// Simple service locator, created once at start-up.
class AppServices {
  AppServices._(this.store, this.exporter, this.scanner, this.actions, this.settings, this.native, this.updates,
      this.version, this.tempDir, this.ocr, this.signatures, this.profile, this.composer);

  /// GitHub repository whose Releases carry the update APKs.
  static const updateRepo = 'khaledshuala/openscanner';

  final DocumentStore store;
  final ExportService exporter;
  final ScannerService scanner;
  final OutputActions actions;
  final AppSettings settings;
  final NativeBridge native;
  final UpdateService updates;
  final String version;
  final Directory tempDir;
  final OcrService ocr;
  final SignatureStore signatures;
  final ProfileStore profile;
  final FormComposer composer;

  static late final AppServices instance;

  static Future<void> init() async {
    final docs = await getApplicationDocumentsDirectory();
    final root = Directory('${docs.path}/openscanner');
    await root.create(recursive: true);
    final cache = await getTemporaryDirectory();
    final tmp = Directory('${cache.path}/openscanner_exports');
    // Old exports are only needed while sharing; clear them on every start.
    try {
      if (await tmp.exists()) await tmp.delete(recursive: true);
    } catch (_) {}
    await tmp.create(recursive: true);
    final settings = await AppSettings.load();
    final native = NativeBridge();
    final info = await PackageInfo.fromPlatform();
    final store = DocumentStore(root);
    final support = await getApplicationSupportDirectory();
    final signatures = SignatureStore(support);
    final profile = ProfileStore(support);
    await profile.load();
    instance = AppServices._(
      store,
      ExportService(tmp),
      ScannerService(),
      OutputActions(native, settings),
      settings,
      native,
      UpdateService(repo: updateRepo, cacheDir: cache),
      info.version,
      tmp,
      OcrService(store, support, languages: settings.ocrLanguages),
      signatures,
      profile,
      FormComposer(store, signatures, tmp),
    );
  }
}
