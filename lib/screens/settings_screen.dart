import 'package:material_ui/material_ui.dart';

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
        appBar: AppBar(title: const Text('الإعدادات')),
        body: ListView(children: [
          const _Header('مكان الحفظ'),
          ListTile(
            leading: const Icon(Icons.folder_outlined),
            title: const Text('مجلد الحفظ في الهاتف'),
            subtitle: Text(s.saveFolderName == null
                ? 'غير محدد: سيُسأل عن المكان في كل مرة'
                : 'الذاكرة الداخلية ← ${s.saveFolderName}'),
            trailing: const Icon(Icons.chevron_left),
            onTap: () async {
              final r = await AppServices.instance.native.pickFolder();
              if (!context.mounted) return;
              switch (r) {
                case Ok(value: final f?):
                  await s.setSaveFolder(f.uri, f.name);
                  if (context.mounted) showInfo(context, 'سيتم الحفظ في «${f.name}»');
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
              title: const Text('إلغاء المجلد الثابت'),
              onTap: () => s.setSaveFolder(null, null),
            ),
          SwitchListTile(
            secondary: const Icon(Icons.save_as_outlined),
            title: const Text('حفظ نسخة تلقائياً بعد كل مسح'),
            subtitle: const Text('في المجلد المختار وبالصيغة الافتراضية'),
            value: s.autoSaveAfterScan,
            onChanged: s.saveFolderUri == null ? null : (v) => s.autoSaveAfterScan = v,
          ),
          _choice<ExportFormat>(context, 'صيغة الحفظ الافتراضية', Icons.description_outlined, s.defaultFormat,
              ExportFormat.values, (f) => f.label, (v) => s.defaultFormat = v),
          _choice<ExportQuality>(context, 'الجودة الافتراضية', Icons.high_quality_outlined, s.defaultQuality,
              ExportQuality.values, (q) => q.label, (v) => s.defaultQuality = v),
          _choice<PdfPageSize>(context, 'حجم صفحة PDF', Icons.crop_portrait, s.pageSize, PdfPageSize.values,
              (p) => p.label, (v) => s.pageSize = v),
          const _Header('التصوير'),
          SwitchListTile(
            secondary: const Icon(Icons.crop_free),
            title: const Text('كشف حواف الورقة تلقائياً'),
            subtitle: const Text('للكاميرا العادية والصور المستوردة'),
            value: s.autoCrop,
            onChanged: (v) => s.autoCrop = v,
          ),
          SwitchListTile(
            secondary: const Icon(Icons.back_hand_outlined),
            title: const Text('إزالة الأصابع تلقائياً'),
            subtitle: const Text('يمكن تشغيلها أو إيقافها لكل صفحة من الممحاة'),
            value: s.autoFingers,
            onChanged: (v) => s.autoFingers = v,
          ),
          _choice<PageFilter>(context, 'الفلتر الافتراضي للصور', Icons.auto_fix_high, s.cameraFilter,
              PageFilter.values, (f) => f.label, (v) => s.cameraFilter = v),
          const _Header('المظهر'),
          _choice<ThemeMode>(context, 'السمة', Icons.dark_mode_outlined, s.themeMode, ThemeMode.values,
              (m) => switch (m) { ThemeMode.system => 'حسب الهاتف', ThemeMode.light => 'فاتح', ThemeMode.dark => 'داكن' },
              (v) => s.themeMode = v),
          const _Header('التحديثات'),
          SwitchListTile(
            secondary: const Icon(Icons.update),
            title: const Text('فحص التحديثات تلقائياً'),
            subtitle: const Text('مرة يومياً عند فتح التطبيق'),
            value: s.autoCheckUpdates,
            onChanged: (v) => s.autoCheckUpdates = v,
          ),
          ListTile(
            leading: const Icon(Icons.system_update),
            title: const Text('تحقق من وجود تحديث الآن'),
            subtitle: Text('النسخة الحالية ${AppServices.instance.version}'),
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
