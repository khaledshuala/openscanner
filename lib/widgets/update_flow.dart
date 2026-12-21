import 'package:material_ui/material_ui.dart';

import '../l10n/tr.dart';

import '../app_services.dart';
import '../core/result.dart';
import '../services/update_service.dart';
import 'ui_helpers.dart';

/// Checks for a new version. [silent] = background check (no "up to date" toast).
Future<void> checkForUpdates(BuildContext context, {bool silent = false}) async {
  final s = AppServices.instance;
  final r = silent
      ? await s.updates.check(s.version)
      : await withProgress(context, tr('جارٍ البحث عن تحديث...'), () => s.updates.check(s.version));
  s.settings.lastUpdateCheck = DateTime.now();
  if (!context.mounted) return;
  switch (r) {
    case Err(:final error):
      if (!silent) showError(context, error);
    case Ok(value: null):
      if (!silent) showInfo(context, tr('لديك أحدث نسخة ({v})', {'v': s.version}));
    case Ok(value: final UpdateInfo info):
      final go = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(tr('تحديث جديد: {v}', {'v': info.version})),
          content: SingleChildScrollView(
            child: Text([
              tr('النسخة الحالية: {v}', {'v': s.version}),
              if (info.size > 0) tr('الحجم: {n} ميغا', {'n': (info.size / 1048576).toStringAsFixed(1)}),
              if (info.notes.trim().isNotEmpty) '\n${info.notes.trim()}',
            ].join('\n')),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('لاحقاً'))),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('تنزيل وتثبيت'))),
          ],
        ),
      );
      if (go == true && context.mounted) await _downloadAndInstall(context, info);
  }
}

Future<void> _downloadAndInstall(BuildContext context, UpdateInfo info) async {
  final s = AppServices.instance;
  final progress = ValueNotifier<double>(0);
  final nav = Navigator.of(context, rootNavigator: true);
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => PopScope(
      canPop: false,
      child: AlertDialog(
        title: Text(tr('جارٍ تنزيل التحديث')),
        content: ValueListenableBuilder<double>(
          valueListenable: progress,
          builder: (_, v, _) => Column(mainAxisSize: MainAxisSize.min, children: [
            LinearProgressIndicator(value: v == 0 ? null : v),
            const SizedBox(height: 8),
            Text('${(v * 100).round()}%'),
          ]),
        ),
      ),
    ),
  );
  final r = await s.updates.download(info, (v) => progress.value = v);
  if (nav.mounted) nav.pop();
  progress.dispose();
  if (!context.mounted) return;
  switch (r) {
    case Err(:final error):
      showError(context, error);
    case Ok(value: final file):
      if (!await s.native.canInstallPackages()) {
        if (!context.mounted) return;
        final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            content: Text(tr('اسمح لـ OpenScanner بتثبيت التحديثات من الشاشة التالية، ثم ارجع واضغط «تثبيت».')),
            actions: [
              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('فتح الإعداد'))),
            ],
          ),
        );
        if (ok == true) await s.native.openInstallPermission();
        if (!context.mounted) return;
        final again = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            content: Text(tr('بعد السماح اضغط «تثبيت».')),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('إلغاء'))),
              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('تثبيت'))),
            ],
          ),
        );
        if (again != true) return;
      }
      await s.native.installApk(file.path);
  }
}
