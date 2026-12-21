import 'package:material_ui/material_ui.dart';

import '../app_services.dart';
import '../core/result.dart';
import '../models/scan_document.dart';
import '../widgets/export_sheet.dart';
import '../widgets/page_image.dart';
import '../widgets/ui_helpers.dart';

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

  Future<void> _update({PageFilter? filter, int? rotation}) async {
    final page = _page;
    if (page == null || _busy) return; // ignore taps while rendering (race guard)
    setState(() => _busy = true);
    final r = await _store.updatePage(widget.docId, page.id, filter: filter, rotation: rotation);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _doc = r.valueOrNull ?? _doc;
    });
    if (r case Err(:final error)) showError(context, error);
  }

  Future<void> _delete() async {
    final page = _page;
    if (page == null || !await confirm(context, 'حذف هذه الصفحة؟')) return;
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
          title: Text(doc == null ? '' : 'صفحة ${_index + 1} من ${doc.pages.length}'),
          leading: BackButton(onPressed: _busy ? null : () => Navigator.pop(context, _doc)),
          actions: [
            IconButton(
              tooltip: 'مشاركة هذه الصفحة',
              icon: const Icon(Icons.share),
              onPressed: doc == null || page == null
                  ? null
                  : () => runExport(context, doc, initialAction: OutputAction.share, onlyPageIds: [page.id]),
            ),
            IconButton(tooltip: 'حذف', icon: const Icon(Icons.delete_outline), onPressed: _busy ? null : _delete),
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
                      child: PageImage(file: _store.outputFile(doc.id, p.id), version: '${p.renderKey}'),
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
                    Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                      IconButton(
                        color: Colors.white,
                        tooltip: 'تدوير لليسار',
                        icon: const Icon(Icons.rotate_left),
                        onPressed: _busy ? null : () => _update(rotation: page.rotation - 1),
                      ),
                      IconButton(
                        color: Colors.white,
                        tooltip: 'تدوير لليمين',
                        icon: const Icon(Icons.rotate_right),
                        onPressed: _busy ? null : () => _update(rotation: page.rotation + 1),
                      ),
                    ]),
                  ]),
                ),
              ),
      ),
    );
  }
}
