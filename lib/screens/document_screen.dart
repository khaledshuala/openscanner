import 'package:material_ui/material_ui.dart';

import '../app_services.dart';
import '../core/result.dart';
import '../models/scan_document.dart';
import '../widgets/capture_flow.dart';
import '../widgets/export_sheet.dart';
import '../widgets/page_image.dart';
import '../widgets/ui_helpers.dart';
import 'page_screen.dart';

class DocumentScreen extends StatefulWidget {
  const DocumentScreen({super.key, required this.docId});
  final String docId;

  @override
  State<DocumentScreen> createState() => _DocumentScreenState();
}

class _DocumentScreenState extends State<DocumentScreen> {
  final _store = AppServices.instance.store;
  ScanDocument? _doc;
  AppError? _loadError;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    // ensureRendered repairs pages whose output went missing (app killed mid-render).
    final r = await _store.ensureRendered(widget.docId);
    if (!mounted) return;
    setState(() {
      _doc = r.valueOrNull ?? _doc;
      _loadError = r.errorOrNull;
    });
  }

  void _apply(Result<ScanDocument> r) {
    if (!mounted) return;
    switch (r) {
      case Ok(:final value):
        setState(() => _doc = value);
      case Err(:final error):
        showError(context, error);
    }
  }

  Future<void> _rename() async {
    final doc = _doc;
    if (doc == null) return;
    final t = await askText(context, title: 'اسم المستند', initial: doc.title);
    if (t == null) return;
    _apply(await _store.rename(doc.id, t));
  }

  Future<void> _addPages() async {
    final source = await chooseCaptureSource(context);
    if (source == null || !mounted) return;
    final doc = await captureAndStore(context, source, docId: widget.docId);
    if (doc != null && mounted) setState(() => _doc = doc);
  }

  Future<void> _filterAll() async {
    final f = await showModalBottomSheet<PageFilter>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Padding(padding: EdgeInsets.only(bottom: 8), child: Text('تطبيق فلتر على كل الصفحات')),
          for (final f in PageFilter.values)
            ListTile(title: Text(f.label), onTap: () => Navigator.pop(ctx, f)),
        ]),
      ),
    );
    if (f == null || !mounted) return;
    _apply(await withProgress(context, 'جارٍ تحسين الصفحات...', () => _store.applyFilterToAll(widget.docId, f)));
  }

  Future<void> _openPage(int index) async {
    final updated = await Navigator.of(context).push<ScanDocument>(
      MaterialPageRoute(builder: (_) => PageScreen(docId: widget.docId, initialIndex: index)),
    );
    if (!mounted) return;
    if (updated != null) setState(() => _doc = updated);
    await _load();
  }

  Future<void> _reorder(int oldIndex, int newIndex) async {
    final doc = _doc;
    if (doc == null) return;
    final ids = doc.pages.map((p) => p.id).toList();
    ids.insert(newIndex, ids.removeAt(oldIndex));
    // Optimistic update, then persist.
    final byId = {for (final p in doc.pages) p.id: p};
    setState(() => _doc = doc.copyWith(pages: [for (final id in ids) byId[id]!]));
    _apply(await _store.reorderPages(doc.id, ids));
  }

  @override
  Widget build(BuildContext context) {
    final doc = _doc;
    if (doc == null) {
      return Scaffold(
        appBar: AppBar(),
        body: Center(
          child: _loadError == null ? const CircularProgressIndicator() : Text(_loadError!.message),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: GestureDetector(onTap: _rename, child: Text(doc.title, overflow: TextOverflow.ellipsis)),
        actions: [
          IconButton(tooltip: 'إعادة التسمية', onPressed: _rename, icon: const Icon(Icons.edit_outlined)),
          IconButton(tooltip: 'فلتر لكل الصفحات', onPressed: _filterAll, icon: const Icon(Icons.auto_fix_high)),
        ],
      ),
      body: doc.pages.isEmpty
          ? const Center(child: Text('لا توجد صفحات. أضف صفحة.'))
          : ReorderableListView.builder(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
              itemCount: doc.pages.length,
              onReorderItem: _reorder,
              itemBuilder: (_, i) {
                final p = doc.pages[i];
                return Card(
                  key: ValueKey(p.id),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () => _openPage(i),
                    child: SizedBox(
                      height: 150,
                      child: Row(children: [
                        SizedBox(
                          width: 110,
                          child: PageImage(
                            file: _store.outputFile(doc.id, p.id),
                            version: '${p.renderKey}',
                            thumbWidth: 260,
                            fit: BoxFit.cover,
                          ),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('صفحة ${i + 1}', style: Theme.of(context).textTheme.titleMedium),
                              Text(p.filter.label, style: Theme.of(context).textTheme.bodySmall),
                            ],
                          ),
                        ),
                        const Icon(Icons.drag_handle),
                        const SizedBox(width: 12),
                      ]),
                    ),
                  ),
                );
              },
            ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
          child: Row(mainAxisAlignment: MainAxisAlignment.spaceAround, children: [
            _BarButton(icon: Icons.add_a_photo_outlined, label: 'إضافة', onTap: _addPages),
            _BarButton(
              icon: Icons.share,
              label: 'مشاركة',
              onTap: doc.pages.isEmpty ? null : () => runExport(context, doc, initialAction: OutputAction.share),
            ),
            _BarButton(
              icon: Icons.save_alt,
              label: 'حفظ',
              onTap: doc.pages.isEmpty ? null : () => runExport(context, doc, initialAction: OutputAction.save),
            ),
            _BarButton(
              icon: Icons.print,
              label: 'طباعة',
              onTap: doc.pages.isEmpty ? null : () => runExport(context, doc, initialAction: OutputAction.print),
            ),
          ]),
        ),
      ),
    );
  }
}

class _BarButton extends StatelessWidget {
  const _BarButton({required this.icon, required this.label, required this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => TextButton(
        onPressed: onTap,
        child: Column(mainAxisSize: MainAxisSize.min, children: [Icon(icon), Text(label)]),
      );
}
