import 'package:material_ui/material_ui.dart';

import '../l10n/tr.dart';

import '../app_services.dart';
import '../core/result.dart';
import '../models/scan_document.dart';
import '../services/export_service.dart';
import '../widgets/ui_helpers.dart';
import '../widgets/update_flow.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppServices.instance.settings;
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) => Scaffold(
        appBar: AppBar(title: Text(tr('الإعدادات'))),
        body: ListView(children: [
          _Header(tr('اللغة')),
          _choice<String>(context, tr('لغة التطبيق'), Icons.language, s.language, const ['system', 'ar', 'en', 'de'],
              (v) => switch (v) { 'ar' => 'العربية', 'en' => 'English', 'de' => 'Deutsch', _ => tr('لغة الهاتف') },
              (v) => s.language = v),
          _Header(tr('قراءة النصوص')),
          SwitchListTile(
            secondary: const Icon(Icons.text_snippet_outlined),
            title: Text(tr('قراءة نصوص الصفحات تلقائياً')),
            subtitle: Text(tr('للبحث والمساعد، داخل الهاتف بدون إنترنت')),
            value: s.autoOcr,
            onChanged: (v) => s.autoOcr = v,
          ),
          _choice<String>(context, tr('لغات النصوص'), Icons.translate, s.ocrLanguages,
              const ['ara+eng+deu', 'ara+eng', 'ara', 'eng+deu', 'eng', 'deu'],
              (v) => v.split('+').map((l) => switch (l) { 'ara' => 'العربية', 'eng' => 'English', _ => 'Deutsch' }).join(' + '),
              (v) {
                s.ocrLanguages = v;
                AppServices.instance.ocr.languages = v;
              }),
          _Header(tr('مكان الحفظ')),
          ListTile(
            leading: const Icon(Icons.folder_outlined),
            title: Text(tr('مجلد الحفظ في الهاتف')),
            subtitle: Text(s.saveFolderName == null
                ? tr('غير محدد: سيُسأل عن المكان في كل مرة')
                : tr('الذاكرة الداخلية ← {f}', {'f': s.saveFolderName})),
            trailing: const Icon(Icons.chevron_left),
            onTap: () async {
              final r = await AppServices.instance.native.pickFolder();
              if (!context.mounted) return;
              switch (r) {
                case Ok(value: final f?):
                  await s.setSaveFolder(f.uri, f.name);
                  if (context.mounted) showInfo(context, tr('سيتم الحفظ في «{f}»', {'f': f.name}));
                case Ok():
                  break;
                case Err(:final error):
                  showError(context, error);
              }
            },
          ),
          if (s.saveFolderName != null)
            ListTile(
              leading: const Icon(Icons.folder_off_outlined),
              title: Text(tr('إلغاء المجلد الثابت')),
              onTap: () => s.setSaveFolder(null, null),
            ),
          SwitchListTile(
            secondary: const Icon(Icons.save_as_outlined),
            title: Text(tr('حفظ نسخة تلقائياً بعد كل مسح')),
            subtitle: Text(tr('في المجلد المختار وبالصيغة الافتراضية')),
            value: s.autoSaveAfterScan,
            onChanged: s.saveFolderUri == null ? null : (v) => s.autoSaveAfterScan = v,
          ),
          _choice<ExportFormat>(context, tr('صيغة الحفظ الافتراضية'), Icons.description_outlined, s.defaultFormat,
              ExportFormat.values, (f) => f.label, (v) => s.defaultFormat = v),
          _choice<ExportQuality>(context, tr('الجودة الافتراضية'), Icons.high_quality_outlined, s.defaultQuality,
              ExportQuality.values, (q) => q.label, (v) => s.defaultQuality = v),
          _choice<PdfPageSize>(context, tr('حجم صفحة PDF'), Icons.crop_portrait, s.pageSize, PdfPageSize.values,
              (p) => p.label, (v) => s.pageSize = v),
          _Header(tr('التصوير')),
          SwitchListTile(
            secondary: const Icon(Icons.crop_free),
            title: Text(tr('كشف حواف الورقة تلقائياً')),
            subtitle: Text(tr('للكاميرا العادية والصور المستوردة')),
            value: s.autoCrop,
            onChanged: (v) => s.autoCrop = v,
          ),
          SwitchListTile(
            secondary: const Icon(Icons.align_horizontal_center),
            title: Text(tr('تقويم ميل النص تلقائياً')),
            subtitle: Text(tr('لكل الصفحات الجديدة، ومنها صفحات الماسح الذكي')),
            value: s.autoDeskew,
            onChanged: (v) => s.autoDeskew = v,
          ),
          SwitchListTile(
            secondary: const Icon(Icons.back_hand_outlined),
            title: Text(tr('إزالة العناصر المتداخلة تلقائياً')),
            subtitle: Text(tr('مثل الأصابع واليد عند أطراف الورقة، ويمكن تغييرها لكل صفحة من أداة «إزالة»')),
            value: s.autoFingers,
            onChanged: (v) => s.autoFingers = v,
          ),
          _choice<PageFilter>(context, tr('الفلتر الافتراضي للصور'), Icons.auto_fix_high, s.cameraFilter,
              PageFilter.values, (f) => f.label, (v) => s.cameraFilter = v),
          _Header(tr('المظهر')),
          _choice<ThemeMode>(context, tr('السمة'), Icons.dark_mode_outlined, s.themeMode, ThemeMode.values,
              (m) => switch (m) { ThemeMode.system => tr('حسب الهاتف'), ThemeMode.light => tr('فاتح'), ThemeMode.dark => tr('داكن') },
              (v) => s.themeMode = v),
          _Header(tr('التحديثات')),
          SwitchListTile(
            secondary: const Icon(Icons.update),
            title: Text(tr('فحص التحديثات تلقائياً')),
            subtitle: Text(tr('مرة يومياً عند فتح التطبيق')),
            value: s.autoCheckUpdates,
            onChanged: (v) => s.autoCheckUpdates = v,
          ),
          ListTile(
            leading: const Icon(Icons.system_update),
            title: Text(tr('تحقق من وجود تحديث الآن')),
            subtitle: Text(tr('النسخة الحالية {v}', {'v': AppServices.instance.version})),
            onTap: () => checkForUpdates(context),
          ),
          const SizedBox(height: 24),
        ]),
      ),
    );
  }

  Widget _choice<T>(BuildContext context, String title, IconData icon, T value, List<T> values,
          String Function(T) label, void Function(T) set) =>
      ListTile(
        leading: Icon(icon),
        title: Text(title),
        subtitle: Text(label(value)),
        onTap: () async {
          final v = await showDialog<T>(
            context: context,
            builder: (ctx) => SimpleDialog(
              title: Text(title),
              children: [
                for (final v in values)
                  SimpleDialogOption(
                    onPressed: () => Navigator.pop(ctx, v),
                    child: Row(children: [
                      Icon(v == value ? Icons.radio_button_checked : Icons.radio_button_off, size: 20),
                      const SizedBox(width: 12),
                      Text(label(v)),
                    ]),
                  ),
              ],
            ),
          );
          if (v != null) set(v);
        },
      );
}

class _Header extends StatelessWidget {
  const _Header(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 20, 16, 4),
        child: Text(text,
            style: TextStyle(color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.bold)),
      );
}
