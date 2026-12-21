import 'package:material_ui/material_ui.dart';

import '../l10n/tr.dart';

import '../app_services.dart';
import '../core/result.dart';
import '../models/scan_document.dart';
import '../services/export_service.dart';
import 'ui_helpers.dart';

enum OutputAction {
  share('مشاركة (إيميل، واتساب...)', Icons.share),
  save('حفظ / تحويل الصيغة', Icons.save_alt),
  print('طباعة', Icons.print);

  const OutputAction(this._label, this.icon);
  final String _label;
  String get label => tr(_label);
  final IconData icon;
}

class ExportChoice {
  const ExportChoice(this.format, this.quality, this.pageSize, this.action, {this.askLocation = false});
  final bool askLocation;
  final ExportFormat format;
  final ExportQuality quality;
  final PdfPageSize pageSize;
  final OutputAction action;
}

/// Asks for format/quality, then exports [doc] (or some of its pages) and runs the action.
Future<void> runExport(BuildContext context, ScanDocument doc,
    {required OutputAction initialAction, List<String>? onlyPageIds}) async {
  final pages = doc.pages.where((p) => onlyPageIds == null || onlyPageIds.contains(p.id)).toList();
  final files = await AppServices.instance.composer.pageFiles(doc.id, pages);
  if (!context.mounted) return;
  return runExportFiles(context, doc.title, files, initialAction: initialAction);
}

/// Exports any list of page images as one output (one PDF / one ZIP / images).
Future<void> runExportFiles(BuildContext context, String title, List<String> pageFiles,
    {required OutputAction initialAction}) async {
  final choice = await showModalBottomSheet<ExportChoice>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => _ExportSheet(initialAction: initialAction),
  );
  if (choice == null || !context.mounted) return;
  final services = AppServices.instance;
  final req = ExportRequest(
    title: title,
    pageFiles: pageFiles,
    format: choice.action == OutputAction.print ? ExportFormat.pdf : choice.format,
    quality: choice.quality,
    pageSize: choice.pageSize,
  );
  final exported = await withProgress(context, tr('جارٍ تجهيز الملف...'), () => services.exporter.export(req));
  if (!context.mounted) return;
  switch (exported) {
    case Err(:final error):
      showError(context, error);
    case Ok(value: final files):
      switch (choice.action) {
        case OutputAction.share:
          final r = await services.actions.share(files, subject: title);
          if (r case Err(:final error) when context.mounted) showError(context, error);
        case OutputAction.save:
          final r = await services.actions.saveToDevice(files, askLocation: choice.askLocation);
          if (!context.mounted) return;
          switch (r) {
            case Ok(:final value) when value > 0:
              final where = choice.askLocation ? '' : (services.settings.saveFolderName ?? '');
              showInfo(context,
                  '${value == 1 ? tr('تم الحفظ') : tr('تم حفظ {n} ملفات', {'n': value})}${where.isEmpty ? '' : tr(' في «{f}»', {'f': where})}');
            case Ok():
              break;
            case Err(:final error):
              showError(context, error);
          }
        case OutputAction.print:
          final r = await services.actions.printPdf(files.first);
          if (r case Err(:final error) when context.mounted) showError(context, error);
      }
  }
}

class _ExportSheet extends StatefulWidget {
  const _ExportSheet({required this.initialAction});
  final OutputAction initialAction;

  @override
  State<_ExportSheet> createState() => _ExportSheetState();
}

class _ExportSheetState extends State<_ExportSheet> {
  final _settings = AppServices.instance.settings;
  late var _format = _settings.defaultFormat;
  late var _quality = _settings.defaultQuality;
  late var _size = _settings.pageSize;
  late var _action = widget.initialAction;
  var _askLocation = false;

  @override
  Widget build(BuildContext context) {
    final isPrint = _action == OutputAction.print;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(tr('تصدير المستند'), style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 12),
          SegmentedButton<OutputAction>(
            segments: [
              for (final a in OutputAction.values)
                ButtonSegment(value: a, icon: Icon(a.icon), label: Text(a.label.split(' ').first)),
            ],
            selected: {_action},
            onSelectionChanged: (s) => setState(() => _action = s.first),
          ),
          if (!isPrint) ...[
            const SizedBox(height: 16),
            Text(tr('نوع الملف')),
            Wrap(spacing: 8, children: [
              for (final f in ExportFormat.values)
                ChoiceChip(label: Text(f.label), selected: _format == f, onSelected: (_) => setState(() => _format = f)),
            ]),
          ],
          const SizedBox(height: 12),
          Text(tr('الجودة')),
          Wrap(spacing: 8, children: [
            for (final q in ExportQuality.values)
              ChoiceChip(label: Text(q.label), selected: _quality == q, onSelected: (_) => setState(() => _quality = q)),
          ]),
          if (isPrint || _format == ExportFormat.pdf) ...[
            const SizedBox(height: 12),
            Text(tr('حجم صفحة PDF')),
            Wrap(spacing: 8, children: [
              for (final s in PdfPageSize.values)
                ChoiceChip(label: Text(s.label), selected: _size == s, onSelected: (_) => setState(() => _size = s)),
            ]),
          ],
          if (_action == OutputAction.save) ...[
            const SizedBox(height: 8),
            if (_settings.saveFolderName != null)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(tr('اختيار مكان آخر (الافتراضي: {f})', {'f': _settings.saveFolderName})),
                value: _askLocation,
                onChanged: (v) => setState(() => _askLocation = v),
              )
            else
              Text(tr('سيُطلب منك اختيار المكان. يمكنك تحديد مجلد ثابت من الإعدادات.'),
                  style: TextStyle(fontSize: 12)),
          ],
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              icon: Icon(_action.icon),
              label: Text(_action.label),
              onPressed: () => Navigator.pop(
                  context, ExportChoice(_format, _quality, _size, _action, askLocation: _askLocation)),
            ),
          ),
        ]),
      ),
    );
  }
}
