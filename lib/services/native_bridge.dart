import 'package:flutter/services.dart';

import '../core/result.dart';

class SaveFolder {
  const SaveFolder(this.uri, this.name);
  final String uri;
  final String name;
}

/// Thin wrapper over the Kotlin side (MainActivity.kt).
class NativeBridge {
  static const _ch = MethodChannel('openscanner/native');

  Future<Result<SaveFolder?>> pickFolder() => guard(ErrorCode.storageIo, 'تعذّر اختيار المجلد.', () async {
        final r = await _ch.invokeMapMethod<String, Object?>('pickFolder');
        if (r == null) return null;
        return SaveFolder(r['uri']! as String, r['name']! as String);
      });

  Future<bool> hasFolderAccess(String uri) async {
    try {
      return await _ch.invokeMethod<bool>('hasFolderAccess', {'uri': uri}) ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Copies [path] into the chosen folder. Returns the final file name
  /// (Android adds " (1)" when the name already exists).
  Future<Result<String>> saveToFolder(String folderUri, String path, String name, String mime) =>
      guard(ErrorCode.storageIo, 'تعذّر الحفظ في المجلد المختار. اختر المجلد من جديد في الإعدادات.', () async {
        final n = await _ch.invokeMethod<String>(
            'saveToFolder', {'uri': folderUri, 'path': path, 'name': name, 'mime': mime});
        return n ?? name;
      });

  Future<bool> canInstallPackages() async => await _ch.invokeMethod<bool>('canInstallPackages') ?? false;
  Future<void> openInstallPermission() => _ch.invokeMethod<void>('openInstallPermission');
  Future<void> installApk(String path) => _ch.invokeMethod<void>('installApk', {'path': path});
}
