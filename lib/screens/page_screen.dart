import 'package:material_ui/material_ui.dart';

import '../l10n/tr.dart';

import '../app_services.dart';
import '../core/result.dart';
import '../models/scan_document.dart';
import '../widgets/export_sheet.dart';
import '../widgets/page_image.dart';
import '../widgets/ui_helpers.dart';
import 'editors/adjust_screen.dart';
import 'editors/crop_screen.dart';
import 'editors/erase_screen.dart';
import 'forms/form_editor_screen.dart';
import 'text_screen.dart';

/// Full-screen page viewer/editor: zoom, filters, rotation, delete.
class PageScreen extends StatefulWidget {
  const PageScreen({super.key, required this.docId, required this.initialIndex});
  final String docId;
  final int initialIndex;

  @override
  State<PageScreen> createState() => _PageScreenState();
}

class _PageScreenState extends State<PageScreen> {
  final _store = AppServices.instance.store;
  late final _controller = PageController(initialPage: widget.initialIndex);
  ScanDocument? _doc;
  late int _index = widget.initialIndex;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _store.getDocument(widget.docId).then((r) {
      if (mounted) setState(() => _doc = r.valueOrNull);
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  ScanPage? get _page {
    final d = _doc;
    if (d == null || d.pages.isEmpty) return null;
    return d.pages[_index.clamp(0, d.pages.length - 1)];
  }

  Future<void> _openEditor(String tool) async {
    final page = _page;
    if (page == null || _busy) return;
    final original = await _store.readOriginal(widget.docId, page.id);
    if (!mounted) return;
    switch (tool) {
      case 'crop':
        final r = await Navigator.of(context).push<({CropQuad crop, double angle})>(MaterialPageRoute(
            builder: (_) => CropScreen(original: original, initial: page.edits.crop, initialAngle: page.edits.angle)));
        if (r != null) {
          final changed = r.crop != (page.edits.crop ?? CropQuad.full) || r.angle != page.edits.angle;
          // Strokes were drawn on the old geometry; they no longer line up.
          await _update(
              edits: page.edits.copyWith(
                  crop: r.crop,
                  clearCrop: r.crop.isFull,
                  angle: r.angle,
                  strokes: changed ? const [] : page.edits.strokes));
        }
      case 'erase':
        final e = await Navigator.of(context).push<PageEdits>(
            MaterialPageRoute(builder: (_) => EraseScreen(original: original, edits: page.edits)));
        if (e != null) await _update(edits: e);
      case 'adjust':
        final r = await Navigator.of(context).push<({PageFilter filter, Adjustments adjust})>(
            MaterialPageRoute(builder: (_) => AdjustScreen(original: original, page: page)));
        if (r != null) await _update(filter: r.filter, edits: page.edits.copyWith(adjust: r.adjust));
    }
  }

  Future<void> _openForm() async {
    final page = _page;
    if (page == null || _busy) return;
    final saved = await Navigator.of(context)
        .push<bool>(MaterialPageRoute(builder: (_) => FormEditorScreen(docId: widget.docId, pageId: page.id)));
    if (saved != true || !mounted) return;
    final r = await _store.getDocument(widget.docId);
    if (mounted) setState(() => _doc = r.valueOrNull ?? _doc);
  }

  Future<void> _update({PageFilter? filter, int? rotation, PageEdits? edits}) async {
    final page = _page;
    if (page == null || _busy) return; // ignore taps while rendering (race guard)
    setState(() => _busy = true);
    final r = await _store.updatePage(widget.docId, page.id, filter: filter, rotation: rotation, edits: edits);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _doc = r.valueOrNull ?? _doc;
    });
    if (r case Err(:final error)) showError(context, error);
  }

  Future<void> _delete() async {
    final page = _page;
    if (page == null || !await confirm(context, tr('حذف هذه الصفحة؟'))) return;
    final r = await _store.deletePage(widget.docId, page.id);
    if (!mounted) return;
    switch (r) {
      case Ok(:final value):
        if (value.pages.isEmpty) {
          Navigator.pop(context, value);
          return;
        }
        setState(() {
          _doc = value;
          _index = _index.clamp(0, value.pages.length - 1);
        });
      case Err(:final error):
        showError(context, error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final doc = _doc;
    final page = _page;
    return PopScope(
      canPop: !_busy,
      onPopInvokedWithResult: (didPop, _) {},
      child: Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black,
          foregroundColor: Colors.white,
          title: Text(doc == null ? '' : tr('صفحة {a} من {b}', {'a': _index + 1, 'b': doc.pages.length})),
          leading: BackButton(onPressed: _busy ? null : () => Navigator.pop(context, _doc)),
          actions: [
            IconButton(
              tooltip: tr('مشاركة هذه الصفحة'),
              icon: const Icon(Icons.share),
              onPressed: doc == null || page == null
                  ? null
                  : () => runExport(context, doc, initialAction: OutputAction.share, onlyPageIds: [page.id]),
            ),
            IconButton(tooltip: tr('حذف'), icon: const Icon(Icons.delete_outline), onPressed: _busy ? null : _delete),
          ],
        ),
        body: doc == null
            ? const Center(child: CircularProgressIndicator())
            : Stack(children: [
                PageView.builder(
                  controller: _controller,
                  itemCount: doc.pages.length,
                  onPageChanged: (i) => setState(() => _index = i),
                  itemBuilder: (_, i) {
                    final p = doc.pages[i];
                    return InteractiveViewer(
                      maxScale: 6,
                      child: FilledPageImage(docId: doc.id, page: p),
                    );
                  },
                ),
                if (_busy) const Center(child: CircularProgressIndicator()),
              ]),
        bottomNavigationBar: page == null
            ? null
            : Container(
                color: Colors.black,
                child: SafeArea(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    SizedBox(
                      height: 48,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        children: [
                          for (final f in PageFilter.values)
                            Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 4),
                              child: ChoiceChip(
                                label: Text(f.label),
                                selected: page.filter == f,
                                onSelected: _busy ? null : (_) => _update(filter: f),
                              ),
                            ),
                        ],
                      ),
                    ),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(children: [
                      _Tool(icon: Icons.crop_rotate, label: tr('قص'), onTap: _busy ? null : () => _openEditor('crop')),
                      _Tool(icon: Icons.edit_document, label: tr('تعبئة وتوقيع'), onTap: _busy ? null : _openForm),
                      _Tool(icon: Icons.auto_fix_normal, label: tr('إزالة'), onTap: _busy ? null : () => _openEditor('erase')),
                      _Tool(icon: Icons.tune, label: tr('ألوان'), onTap: _busy ? null : () => _openEditor('adjust')),
                      _Tool(
                          icon: Icons.article_outlined,
                          label: tr('النص'),
                          onTap: _busy || doc == null
                              ? null
                              : () => Navigator.of(context).push(
                                  MaterialPageRoute<void>(builder: (_) => TextScreen(doc: doc, pageIndex: _index)))),
                      _Tool(
                          icon: Icons.rotate_left,
                          label: tr('يسار'),
                          onTap: _busy ? null : () => _update(rotation: page.rotation - 1)),
                      _Tool(
                          icon: Icons.rotate_right,
                          label: tr('يمين'),
                          onTap: _busy ? null : () => _update(rotation: page.rotation + 1)),
                    ])),
                  ]),
                ),
              ),
      ),
    );
  }
}

class _Tool extends StatelessWidget {
  const _Tool({required this.icon, required this.label, required this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, color: onTap == null ? Colors.white38 : Colors.white),
            const SizedBox(height: 2),
            Text(label, style: TextStyle(color: onTap == null ? Colors.white38 : Colors.white, fontSize: 12)),
          ]),
        ),
      );
}
