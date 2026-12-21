import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/tr.dart';
import '../models/scan_document.dart';
import 'export_service.dart';

enum ViewMode { grid, list, large }

enum GroupBy { none, month, folder }

enum SortBy {
  updated('آخر تعديل'),
  created('تاريخ الإنشاء'),
  name('الاسم'),
  pages('عدد الصفحات'),
  size('الحجم');

  const SortBy(this._label);
  final String _label;
  String get label => tr(_label);
}

T _enum<T extends Enum>(List<T> values, String? name, T fallback) {
  for (final v in values) {
    if (v.name == name) return v;
  }
  return fallback;
}

/// User preferences, persisted with shared_preferences. Listenable for UI.
class AppSettings extends ChangeNotifier {
  AppSettings._(this._p);
  final SharedPreferences _p;

  static Future<AppSettings> load() async => AppSettings._(await SharedPreferences.getInstance());

  // ---- capture
  PageFilter get cameraFilter => _enum(PageFilter.values, _p.getString('cameraFilter'), PageFilter.magic);
  set cameraFilter(PageFilter v) => _set('cameraFilter', v.name);

  bool get autoCrop => _p.getBool('autoCrop') ?? true;
  set autoCrop(bool v) => _setBool('autoCrop', v);

  bool get autoDeskew => _p.getBool('autoDeskew') ?? true;
  set autoDeskew(bool v) => _setBool('autoDeskew', v);

  bool get autoFingers => _p.getBool('autoFingers') ?? false;
  set autoFingers(bool v) => _setBool('autoFingers', v);

  // ---- saving / export
  ExportFormat get defaultFormat => _enum(ExportFormat.values, _p.getString('format'), ExportFormat.pdf);
  set defaultFormat(ExportFormat v) => _set('format', v.name);

  ExportQuality get defaultQuality => _enum(ExportQuality.values, _p.getString('quality'), ExportQuality.high);
  set defaultQuality(ExportQuality v) => _set('quality', v.name);

  PdfPageSize get pageSize => _enum(PdfPageSize.values, _p.getString('pageSize'), PdfPageSize.a4);
  set pageSize(PdfPageSize v) => _set('pageSize', v.name);

  String? get saveFolderUri => _p.getString('folderUri');
  String? get saveFolderName => _p.getString('folderName');
  Future<void> setSaveFolder(String? uri, String? name) async {
    if (uri == null) {
      await _p.remove('folderUri');
      await _p.remove('folderName');
    } else {
      await _p.setString('folderUri', uri);
      await _p.setString('folderName', name ?? '');
    }
    notifyListeners();
  }

  /// Also save a copy to the folder automatically after every new scan.
  bool get autoSaveAfterScan => _p.getBool('autoSave') ?? false;
  set autoSaveAfterScan(bool v) => _setBool('autoSave', v);

  // ---- text recognition
  /// Tesseract language string, e.g. "ara+eng+deu".
  String get ocrLanguages => _p.getString('ocrLangs') ?? 'ara+eng+deu';
  set ocrLanguages(String v) => _set('ocrLangs', v);

  bool get autoOcr => _p.getBool('autoOcr') ?? true;
  set autoOcr(bool v) => _setBool('autoOcr', v);

  /// UI language: "system", "ar", "en", "de".
  String get language => _p.getString('lang') ?? 'system';
  set language(String v) => _set('lang', v);

  // ---- browsing
  ViewMode get viewMode => _enum(ViewMode.values, _p.getString('view'), ViewMode.grid);
  set viewMode(ViewMode v) => _set('view', v.name);

  GroupBy get groupBy => _enum(GroupBy.values, _p.getString('group'), GroupBy.none);
  set groupBy(GroupBy v) => _set('group', v.name);

  SortBy get sortBy => _enum(SortBy.values, _p.getString('sort'), SortBy.updated);
  set sortBy(SortBy v) => _set('sort', v.name);

  bool get sortAscending => _p.getBool('sortAsc') ?? false;
  set sortAscending(bool v) => _setBool('sortAsc', v);

  ThemeMode get themeMode => _enum(ThemeMode.values, _p.getString('theme'), ThemeMode.system);
  set themeMode(ThemeMode v) => _set('theme', v.name);

  // ---- updates
  bool get autoCheckUpdates => _p.getBool('autoUpdates') ?? true;
  set autoCheckUpdates(bool v) => _setBool('autoUpdates', v);

  DateTime? get lastUpdateCheck {
    final ms = _p.getInt('lastUpdateCheck');
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  set lastUpdateCheck(DateTime? v) {
    if (v != null) _p.setInt('lastUpdateCheck', v.millisecondsSinceEpoch);
  }

  void _set(String k, String v) {
    _p.setString(k, v);
    notifyListeners();
  }

  void _setBool(String k, bool v) {
    _p.setBool(k, v);
    notifyListeners();
  }
}
