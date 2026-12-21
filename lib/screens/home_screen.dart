import 'package:material_ui/material_ui.dart';

import '../app_services.dart';
import '../core/result.dart';
import '../models/scan_document.dart';
import '../widgets/capture_flow.dart';
import '../widgets/page_image.dart';
import '../widgets/ui_helpers.dart';
import '../services/settings.dart';
import '../widgets/update_flow.dart';
import 'about_screen.dart';
import 'settings_screen.dart';
import 'document_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _store = AppServices.instance.store;
  final _settings = AppServices.instance.settings;
  List<ScanDocument>? _docs;
  Map<String, int> _sizes = const {};
  String _query = '';
  bool _searching = false;

  @override
  void initState() {
    super.initState();
    _reload();
    _settings.addListener(_onSettings);
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeCheckUpdates());
  }

  @override
  void dispose() {
    _settings.removeListener(_onSettings);
    super.dispose();
  }

  void _onSettings() {
    if (mounted) setState(() {});
  }

  Future<void> _maybeCheckUpdates() async {
    if (!_settings.autoCheckUpdates) return;
    final last = _settings.lastUpdateCheck;
    if (last != null && DateTime.now().difference(last) < const Duration(hours: 20)) return;
    await checkForUpdates(context, silent: true);
  }

  List<ScanDocument> _sorted(List<ScanDocument> docs) {
    int cmp(ScanDocument a, ScanDocument b) => switch (_settings.sortBy) {
          SortBy.updated => a.updatedAt.compareTo(b.updatedAt),
          SortBy.created => a.createdAt.compareTo(b.createdAt),
          SortBy.name => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
          SortBy.pages => a.pages.length.compareTo(b.pages.length),
          SortBy.size => (_sizes[a.id] ?? 0).compareTo(_sizes[b.id] ?? 0),
        };
    final out = [...docs]..sort(cmp);
    return _settings.sortAscending ? out : out.reversed.toList();
  }

  Future<void> _chooseSort() async {
    final v = await showModalBottomSheet<SortBy>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final s in SortBy.values)
            ListTile(
              leading: Icon(s == _settings.sortBy ? Icons.radio_button_checked : Icons.radio_button_off),
              title: Text(s.label),
              onTap: () => Navigator.pop(ctx, s),
            ),
          SwitchListTile(
            title: const Text('ترتيب تصاعدي'),
            value: _settings.sortAscending,
            onChanged: (v) {
              _settings.sortAscending = v;
              Navigator.pop(ctx);
            },
          ),
        ]),
      ),
    );
    if (v != null) _settings.sortBy = v;
  }

  Future<void> _reload() async {
    final r = await _store.listDocuments();
    if (!mounted) return;
    switch (r) {
      case Ok(:final value):
        final sizes = <String, int>{};
        for (final d in value) {
          sizes[d.id] = await _store.documentSize(d.id);
        }
        if (!mounted) return;
        setState(() {
          _docs = value;
          _sizes = sizes;
        });
        if (_store.corruptIds.isNotEmpty) {
          showInfo(context, 'تعذّر فتح ${_store.corruptIds.length} مستند (ملف تالف).');
        }
      case Err(:final error):
        setState(() => _docs = const []);
        showError(context, error);
    }
  }

  Future<void> _capture([CaptureSource? preset]) async {
    final source = preset ?? await chooseCaptureSource(context);
    if (source == null || !mounted) return;
    final doc = await captureAndStore(context, source);
    if (doc == null || !mounted) return;
    await _open(doc);
  }

  Future<void> _open(ScanDocument doc) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => DocumentScreen(docId: doc.id)));
    await _reload();
  }

  Future<void> _delete(ScanDocument doc) async {
    if (!await confirm(context, 'حذف «${doc.title}» نهائياً؟')) return;
    final r = await _store.deleteDocument(doc.id);
    if (!mounted) return;
    if (r case Err(:final error)) showError(context, error);
    await _reload();
  }

  Future<void> _rename(ScanDocument doc) async {
    final t = await askText(context, title: 'إعادة التسمية', initial: doc.title);
    if (t == null || !mounted) return;
    final r = await _store.rename(doc.id, t);
    if (!mounted) return;
    if (r case Err(:final error)) showError(context, error);
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final docs = _sorted((_docs ?? const <ScanDocument>[])
        .where((d) => _query.isEmpty || d.title.toLowerCase().contains(_query.toLowerCase()))
        .toList());
    final isGrid = _settings.viewMode == ViewMode.grid;
    return Scaffold(
      appBar: AppBar(
        title: _searching
            ? TextField(
                autofocus: true,
                decoration: const InputDecoration(hintText: 'ابحث باسم المستند', border: InputBorder.none),
                onChanged: (v) => setState(() => _query = v),
              )
            : const Text('OpenScanner'),
        actions: [
          IconButton(
            tooltip: 'بحث',
            icon: Icon(_searching ? Icons.close : Icons.search),
            onPressed: () => setState(() {
              _searching = !_searching;
              _query = '';
            }),
          ),
          IconButton(
            tooltip: isGrid ? 'عرض كقائمة' : 'عرض كشبكة',
            icon: Icon(isGrid ? Icons.view_list : Icons.grid_view),
            onPressed: () => _settings.viewMode = isGrid ? ViewMode.list : ViewMode.grid,
          ),
          IconButton(tooltip: 'الترتيب', icon: const Icon(Icons.sort), onPressed: _chooseSort),
          PopupMenuButton<String>(
            onSelected: (v) async {
              final page = v == 'settings' ? const SettingsScreen() : const AboutScreen();
              await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
              await _reload();
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'settings', child: Text('الإعدادات')),
              PopupMenuItem(value: 'about', child: Text('حول التطبيق')),
            ],
          ),
        ],
      ),
      body: _docs == null
          ? const Center(child: CircularProgressIndicator())
          : docs.isEmpty
              ? _EmptyState(onScan: () => _capture(CaptureSource.smartScanner), searching: _query.isNotEmpty)
              : RefreshIndicator(
                  onRefresh: _reload,
                  child: isGrid
                      ? GridView.builder(
                          padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
                          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                            maxCrossAxisExtent: 220,
                            childAspectRatio: 0.66,
                            mainAxisSpacing: 12,
                            crossAxisSpacing: 12,
                          ),
                          itemCount: docs.length,
                          itemBuilder: (_, i) => _DocCard(
                            doc: docs[i],
                            onOpen: () => _open(docs[i]),
                            onDelete: () => _delete(docs[i]),
                            onRename: () => _rename(docs[i]),
                          ),
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.fromLTRB(8, 8, 8, 96),
                          itemCount: docs.length,
                          separatorBuilder: (_, _) => const Divider(height: 1),
                          itemBuilder: (_, i) => _DocRow(
                            doc: docs[i],
                            size: _sizes[docs[i].id] ?? 0,
                            onOpen: () => _open(docs[i]),
                            onDelete: () => _delete(docs[i]),
                            onRename: () => _rename(docs[i]),
                          ),
                        ),
                ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _capture(),
        icon: const Icon(Icons.document_scanner),
        label: const Text('مسح جديد'),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.onScan, required this.searching});
  final VoidCallback onScan;
  final bool searching;

  @override
  Widget build(BuildContext context) {
    if (searching) return const Center(child: Text('لا توجد نتائج'));
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.description_outlined, size: 96, color: Theme.of(context).colorScheme.primary),
          const SizedBox(height: 16),
          Text('لا توجد مستندات بعد', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          const Text(
            'صوّر أوراقك وسيتم قصّها وتسويتها وتحسينها تلقائياً، وكل شيء يبقى على جهازك.',
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 24),
          FilledButton.icon(onPressed: onScan, icon: const Icon(Icons.document_scanner), label: const Text('ابدأ المسح')),
        ]),
      ),
    );
  }
}

class _DocCard extends StatelessWidget {
  const _DocCard({required this.doc, required this.onOpen, required this.onDelete, required this.onRename});
  final ScanDocument doc;
  final VoidCallback onOpen, onDelete, onRename;

  @override
  Widget build(BuildContext context) {
    final store = AppServices.instance.store;
    final first = doc.pages.isEmpty ? null : doc.pages.first;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpen,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(
            child: Container(
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              child: first == null
                  ? const Icon(Icons.insert_drive_file_outlined)
                  : PageImage(
                      file: store.outputFile(doc.id, first.id),
                      version: '${first.renderKey}_${doc.updatedAt.millisecondsSinceEpoch}',
                      thumbWidth: 360,
                      fit: BoxFit.cover,
                    ),
            ),
          ),
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(10, 6, 0, 6),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(doc.title, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.bold)),
                  Text('${doc.pages.length} صفحة · ${formatDate(doc.updatedAt)}',
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodySmall),
                ]),
              ),
              PopupMenuButton<String>(
                onSelected: (v) => v == 'rename' ? onRename() : onDelete(),
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'rename', child: Text('إعادة التسمية')),
                  PopupMenuItem(value: 'delete', child: Text('حذف')),
                ],
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}

String formatSize(int bytes) {
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} ك.ب';
  return '${(bytes / 1048576).toStringAsFixed(1)} م.ب';
}

class _DocRow extends StatelessWidget {
  const _DocRow({required this.doc, required this.size, required this.onOpen, required this.onDelete, required this.onRename});
  final ScanDocument doc;
  final int size;
  final VoidCallback onOpen, onDelete, onRename;

  @override
  Widget build(BuildContext context) {
    final store = AppServices.instance.store;
    final first = doc.pages.isEmpty ? null : doc.pages.first;
    return ListTile(
      onTap: onOpen,
      leading: SizedBox(
        width: 48,
        height: 64,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: first == null
              ? const Icon(Icons.insert_drive_file_outlined)
              : PageImage(
                  file: store.outputFile(doc.id, first.id),
                  version: '${first.renderKey}_${doc.updatedAt.millisecondsSinceEpoch}',
                  thumbWidth: 120,
                  fit: BoxFit.cover,
                ),
        ),
      ),
      title: Text(doc.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text('${doc.pages.length} صفحة · ${formatSize(size)} · ${formatDate(doc.updatedAt)}'),
      trailing: PopupMenuButton<String>(
        onSelected: (v) => v == 'rename' ? onRename() : onDelete(),
        itemBuilder: (_) => const [
          PopupMenuItem(value: 'rename', child: Text('إعادة التسمية')),
          PopupMenuItem(value: 'delete', child: Text('حذف')),
        ],
      ),
    );
  }
}
