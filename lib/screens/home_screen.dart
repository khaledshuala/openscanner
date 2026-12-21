import 'package:material_ui/material_ui.dart';

import '../app_services.dart';
import '../core/result.dart';
import '../l10n/tr.dart';
import '../models/scan_document.dart';
import '../services/settings.dart';
import '../services/text_tools.dart';
import '../widgets/capture_flow.dart';
import '../widgets/export_sheet.dart';
import '../widgets/page_image.dart';
import '../widgets/ui_helpers.dart';
import '../widgets/update_flow.dart';
import 'about_screen.dart';
import 'assistant_screen.dart';
import 'document_screen.dart';
import 'forms/profile_screen.dart';
import 'settings_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _s = AppServices.instance;
  List<ScanDocument>? _docs;
  List<DocFolder> _folders = const [];
  Map<String, int> _sizes = const {};
  String? _folderId; // current folder, null = top level
  final _selected = <String>{};
  String _query = '';
  bool _searching = false;
  List<SearchHit> _textHits = const [];

  AppSettings get _settings => _s.settings;

  @override
  void initState() {
    super.initState();
    _reload();
    _settings.addListener(_onSettings);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await _maybeCheckUpdates();
      if (_settings.autoOcr) _s.ocr.indexAll();
    });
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
    if (mounted) await checkForUpdates(context, silent: true);
  }

  Future<void> _reload() async {
    final r = await _s.store.listDocuments();
    final f = await _s.store.listFolders();
    if (!mounted) return;
    switch (r) {
      case Ok(:final value):
        final sizes = <String, int>{};
        for (final d in value) {
          sizes[d.id] = await _s.store.documentSize(d.id);
        }
        if (!mounted) return;
        setState(() {
          _docs = value;
          _sizes = sizes;
          _folders = f.valueOrNull ?? const [];
          if (_folderId != null && !_folders.any((x) => x.id == _folderId)) _folderId = null;
          _selected.removeWhere((id) => !value.any((d) => d.id == id));
        });
        if (_s.store.corruptIds.isNotEmpty) {
          showInfo(context, tr('تعذّر فتح {n} مستند (ملف تالف).', {'n': _s.store.corruptIds.length}));
        }
      case Err(:final error):
        setState(() => _docs = const []);
        showError(context, error);
    }
  }

  // ----------------------------------------------------------------- search

  Future<void> _onQuery(String q) async {
    setState(() => _query = q);
    if (q.trim().length < 2) {
      setState(() => _textHits = const []);
      return;
    }
    final corpus = await _s.ocr.corpus();
    final hits = search(q, corpus, limit: 30);
    if (mounted && q == _query) setState(() => _textHits = hits);
  }

  // ------------------------------------------------------------ data views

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

  List<DocFolder> get _subFolders {
    final list = _folders.where((f) => f.parentId == _folderId).toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return list;
  }

  int _countIn(String folderId) => (_docs ?? const []).where((d) => d.folderId == folderId).length;

  List<DocFolder> get _breadcrumb {
    final out = <DocFolder>[];
    var id = _folderId;
    while (id != null) {
      final f = _folders.where((x) => x.id == id).firstOrNull;
      if (f == null) break;
      out.insert(0, f);
      id = f.parentId;
    }
    return out;
  }

  /// Sections of (header, docs) according to the grouping setting.
  List<(String?, List<ScanDocument>)> _sections(List<ScanDocument> docs) {
    switch (_settings.groupBy) {
      case GroupBy.none:
        return [(null, docs)];
      case GroupBy.month:
        final map = <String, List<ScanDocument>>{};
        for (final d in docs) {
          final t = _settings.sortBy == SortBy.created ? d.createdAt : d.updatedAt;
          map.putIfAbsent('${t.year}/${t.month.toString().padLeft(2, '0')}', () => []).add(d);
        }
        return [for (final e in map.entries) (e.key, e.value)];
      case GroupBy.folder:
        // Only meaningful at top level when showing everything: group by folder name.
        final map = <String, List<ScanDocument>>{};
        for (final d in docs) {
          final name = _folders.where((f) => f.id == d.folderId).firstOrNull?.name ?? tr('بدون مجلد');
          map.putIfAbsent(name, () => []).add(d);
        }
        return [for (final e in map.entries) (e.key, e.value)];
    }
  }

  // --------------------------------------------------------------- actions

  Future<void> _capture([CaptureSource? preset]) async {
    final source = preset ?? await chooseCaptureSource(context);
    if (source == null || !mounted) return;
    final doc = await captureAndStore(context, source, folderId: _folderId);
    if (doc == null || !mounted) return;
    if (_settings.autoOcr) _s.ocr.enqueue(doc.id);
    await _open(doc);
  }

  Future<void> _open(ScanDocument doc) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => DocumentScreen(docId: doc.id)));
    await _reload();
  }

  void _toggle(String id) => setState(() => _selected.contains(id) ? _selected.remove(id) : _selected.add(id));

  List<ScanDocument> get _selectedDocs {
    final all = _docs ?? const [];
    // Keep the on-screen order so merges follow what the user sees.
    return _sorted(all).where((d) => _selected.contains(d.id)).toList();
  }

  Future<void> _newFolder() async {
    final name = await askText(context, title: tr('مجلد جديد'), initial: '');
    if (name == null || name.trim().isEmpty) return;
    final r = await _s.store.createFolder(name, parentId: _folderId);
    if (!mounted) return;
    if (r case Err(:final error)) showError(context, error);
    await _reload();
  }

  Future<void> _folderMenu(DocFolder f) async {
    final v = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(leading: const Icon(Icons.edit), title: Text(tr('إعادة التسمية')), onTap: () => Navigator.pop(ctx, 'rename')),
          ListTile(
            leading: const Icon(Icons.folder_delete_outlined),
            title: Text(tr('حذف المجلد (تبقى المستندات)')),
            onTap: () => Navigator.pop(ctx, 'delete'),
          ),
        ]),
      ),
    );
    if (!mounted || v == null) return;
    if (v == 'rename') {
      final n = await askText(context, title: tr('اسم المجلد'), initial: f.name);
      if (n == null) return;
      await _s.store.renameFolder(f.id, n);
    } else {
      if (!await confirm(context, tr('حذف المجلد «{n}»؟ المستندات بداخله تنتقل إلى المجلد الأعلى.', {'n': f.name}))) return;
      await _s.store.deleteFolder(f.id);
    }
    await _reload();
  }

  Future<String?> _pickFolder({String? exclude}) async {
    const top = '__top__';
    final v = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          ListTile(leading: const Icon(Icons.home_outlined), title: Text(tr('الرئيسية (بدون مجلد)')), onTap: () => Navigator.pop(ctx, top)),
          for (final f in _folders)
            if (f.id != exclude)
              ListTile(
                leading: const Icon(Icons.folder_outlined),
                title: Text(_pathOf(f)),
                onTap: () => Navigator.pop(ctx, f.id),
              ),
          ListTile(
            leading: const Icon(Icons.create_new_folder_outlined),
            title: Text(tr('مجلد جديد...')),
            onTap: () async {
              final n = await askText(ctx, title: tr('مجلد جديد'), initial: '');
              if (n == null || n.trim().isEmpty) return;
              final r = await _s.store.createFolder(n);
              if (ctx.mounted) Navigator.pop(ctx, r.valueOrNull?.id);
            },
          ),
        ]),
      ),
    );
    if (v == null) return null;
    return v;
  }

  String _pathOf(DocFolder f) {
    final parts = <String>[f.name];
    var p = f.parentId;
    while (p != null) {
      final x = _folders.where((e) => e.id == p).firstOrNull;
      if (x == null) break;
      parts.insert(0, x.name);
      p = x.parentId;
    }
    return parts.join(' / ');
  }

  Future<void> _moveSelected() async {
    final target = await _pickFolder();
    if (target == null || !mounted) return;
    final r = await _s.store.moveDocuments(_selected.toList(), target == '__top__' ? null : target);
    if (!mounted) return;
    if (r case Err(:final error)) showError(context, error);
    setState(_selected.clear);
    await _reload();
  }

  Future<void> _mergeSelected() async {
    final docs = _selectedDocs;
    if (docs.length < 2) return showInfo(context, tr('اختر مستندين على الأقل للدمج.'));
    final title = await askText(context, title: tr('اسم الملف المدمج'), initial: docs.first.title);
    if (title == null || !mounted) return;
    final r = await withProgress(
        context, tr('جارٍ دمج {n} مستندات...', {'n': docs.length}), () => _s.store.mergeDocuments(docs.map((d) => d.id).toList(), title: title));
    if (!mounted) return;
    switch (r) {
      case Ok(:final value):
        setState(_selected.clear);
        if (_settings.autoOcr) _s.ocr.enqueue(value.id);
        await _open(value);
      case Err(:final error):
        showError(context, error);
    }
  }

  Future<void> _exportSelected(OutputAction action) async {
    final docs = _selectedDocs;
    if (docs.isEmpty) return;
    // Treat the selection as one combined document for export.
    final combined = ScanDocument(
      id: '_combined',
      title: docs.length == 1 ? docs.first.title : tr('{n} مستندات', {'n': docs.length}),
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
      pages: const [],
    );
    final files = [for (final d in docs) ...await _s.composer.pageFiles(d.id, d.pages)];
    if (!mounted) return;
    await runExportFiles(context, combined.title, files, initialAction: action);
  }

  Future<void> _deleteSelected() async {
    final n = _selected.length;
    if (!await confirm(context, tr('حذف {n} مستند نهائياً؟', {'n': n}))) return;
    for (final id in _selected.toList()) {
      await _s.store.deleteDocument(id);
    }
    setState(_selected.clear);
    await _reload();
  }

  Future<void> _chooseView() async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => ListenableBuilder(
        listenable: _settings,
        builder: (ctx, _) => SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(tr('طريقة العرض'), style: Theme.of(ctx).textTheme.titleMedium),
              const SizedBox(height: 8),
              SegmentedButton<ViewMode>(
                segments: [
                  ButtonSegment(value: ViewMode.grid, icon: const Icon(Icons.grid_view), label: Text(tr('شبكة'))),
                  ButtonSegment(value: ViewMode.list, icon: const Icon(Icons.view_list), label: Text(tr('قائمة'))),
                  ButtonSegment(value: ViewMode.large, icon: const Icon(Icons.view_agenda_outlined), label: Text(tr('كبير'))),
                ],
                selected: {_settings.viewMode},
                onSelectionChanged: (v) => _settings.viewMode = v.first,
              ),
              const SizedBox(height: 16),
              Text(tr('الترتيب'), style: Theme.of(ctx).textTheme.titleMedium),
              Wrap(spacing: 8, children: [
                for (final s in SortBy.values)
                  ChoiceChip(label: Text(s.label), selected: _settings.sortBy == s, onSelected: (_) => _settings.sortBy = s),
              ]),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(tr('ترتيب تصاعدي')),
                value: _settings.sortAscending,
                onChanged: (v) => _settings.sortAscending = v,
              ),
              Text(tr('التجميع'), style: Theme.of(ctx).textTheme.titleMedium),
              Wrap(spacing: 8, children: [
                ChoiceChip(label: Text(tr('بدون')), selected: _settings.groupBy == GroupBy.none, onSelected: (_) => _settings.groupBy = GroupBy.none),
                ChoiceChip(label: Text(tr('حسب الشهر')), selected: _settings.groupBy == GroupBy.month, onSelected: (_) => _settings.groupBy = GroupBy.month),
                ChoiceChip(
                    label: Text(tr('كل المستندات حسب المجلد')),
                    selected: _settings.groupBy == GroupBy.folder,
                    onSelected: (_) => _settings.groupBy = GroupBy.folder),
              ]),
            ]),
          ),
        ),
      ),
    );
  }

  // ------------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    final all = _docs ?? const <ScanDocument>[];
    final byFolder = _settings.groupBy == GroupBy.folder && _folderId == null;
    var docs = all.where((d) => byFolder || d.folderId == _folderId).toList();
    if (_query.isNotEmpty) {
      final q = normalizeText(_query);
      final textIds = _textHits.map((h) => h.doc.docId).toSet();
      docs = all.where((d) => normalizeText(d.title).contains(q) || textIds.contains(d.id)).toList();
    }
    docs = _sorted(docs);
    final selecting = _selected.isNotEmpty;
    final crumbs = _breadcrumb;

    return PopScope(
      canPop: !selecting && _folderId == null && !_searching,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        setState(() {
          if (selecting) {
            _selected.clear();
          } else if (_searching) {
            _searching = false;
            _query = '';
          } else {
            _folderId = crumbs.length > 1 ? crumbs[crumbs.length - 2].id : null;
          }
        });
      },
      child: Scaffold(
        appBar: selecting ? _selectionBar() : _normalBar(crumbs),
        body: _docs == null
            ? const Center(child: CircularProgressIndicator())
            : RefreshIndicator(
                onRefresh: _reload,
                child: CustomScrollView(slivers: [
                  if (_query.isEmpty && !byFolder && _subFolders.isNotEmpty)
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
                      sliver: SliverGrid.builder(
                        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: 220,
                          mainAxisExtent: 64,
                          mainAxisSpacing: 8,
                          crossAxisSpacing: 8,
                        ),
                        itemCount: _subFolders.length,
                        itemBuilder: (_, i) {
                          final f = _subFolders[i];
                          return Card(
                            child: InkWell(
                              onTap: () => setState(() => _folderId = f.id),
                              onLongPress: () => _folderMenu(f),
                              child: Row(children: [
                                const SizedBox(width: 12),
                                Icon(Icons.folder, color: Theme.of(context).colorScheme.primary),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                                    Text(f.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.bold)),
                                    Text(tr('{n} مستند', {'n': _countIn(f.id)}), style: Theme.of(context).textTheme.bodySmall),
                                  ]),
                                ),
                                IconButton(icon: const Icon(Icons.more_vert, size: 20), onPressed: () => _folderMenu(f)),
                              ]),
                            ),
                          );
                        },
                      ),
                    ),
                  if (docs.isEmpty)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: _EmptyState(
                        onScan: () => _capture(CaptureSource.smartScanner),
                        searching: _query.isNotEmpty,
                        inFolder: _folderId != null,
                      ),
                    )
                  else
                    for (final (header, list) in _sections(docs)) ...[
                      if (header != null)
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsetsDirectional.fromSTEB(16, 16, 16, 4),
                            child: Text(header,
                                style: TextStyle(color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.bold)),
                          ),
                        ),
                      _docsSliver(list),
                    ],
                  const SliverToBoxAdapter(child: SizedBox(height: 96)),
                ]),
              ),
        floatingActionButton: selecting
            ? null
            : FloatingActionButton.extended(
                onPressed: () => _capture(),
                icon: const Icon(Icons.document_scanner),
                label: Text(tr('مسح جديد')),
              ),
      ),
    );
  }

  Widget _docsSliver(List<ScanDocument> list) {
    Widget item(ScanDocument d, {required bool row, bool large = false}) {
      final hit = _textHits.where((h) => h.doc.docId == d.id).firstOrNull;
      final common = _DocTileData(
        doc: d,
        size: _sizes[d.id] ?? 0,
        selected: _selected.contains(d.id),
        selecting: _selected.isNotEmpty,
        snippet: _query.isEmpty ? null : hit?.snippet,
        onTap: () => _selected.isNotEmpty ? _toggle(d.id) : _open(d),
        onLongPress: () => _toggle(d.id),
      );
      return row ? _DocRow(common) : _DocCard(common, large: large);
    }

    switch (_settings.viewMode) {
      case ViewMode.grid:
        return SliverPadding(
          padding: const EdgeInsets.all(12),
          sliver: SliverGrid.builder(
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 200, childAspectRatio: 0.66, mainAxisSpacing: 12, crossAxisSpacing: 12),
            itemCount: list.length,
            itemBuilder: (_, i) => item(list[i], row: false),
          ),
        );
      case ViewMode.large:
        return SliverPadding(
          padding: const EdgeInsets.all(12),
          sliver: SliverGrid.builder(
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 520, childAspectRatio: 0.78, mainAxisSpacing: 12, crossAxisSpacing: 12),
            itemCount: list.length,
            itemBuilder: (_, i) => item(list[i], row: false, large: true),
          ),
        );
      case ViewMode.list:
        return SliverList.separated(
          itemCount: list.length,
          separatorBuilder: (_, _) => const Divider(height: 1),
          itemBuilder: (_, i) => item(list[i], row: true),
        );
    }
  }

  PreferredSizeWidget _normalBar(List<DocFolder> crumbs) => AppBar(
        leading: _folderId == null
            ? null
            : BackButton(onPressed: () => setState(() => _folderId = crumbs.length > 1 ? crumbs[crumbs.length - 2].id : null)),
        title: _searching
            ? TextField(
                autofocus: true,
                decoration: InputDecoration(hintText: tr('ابحث في الأسماء والنصوص'), border: InputBorder.none),
                onChanged: _onQuery,
              )
            : Text(crumbs.isEmpty ? 'OpenScanner' : crumbs.map((c) => c.name).join(' / '), overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: tr('بحث'),
            icon: Icon(_searching ? Icons.close : Icons.search),
            onPressed: () => setState(() {
              _searching = !_searching;
              _query = '';
              _textHits = const [];
            }),
          ),
          if (!_searching) ...[
            IconButton(
              tooltip: tr('المساعد'),
              icon: const Icon(Icons.auto_awesome),
              onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AssistantScreen())),
            ),
            IconButton(tooltip: tr('العرض والترتيب'), icon: const Icon(Icons.tune), onPressed: _chooseView),
            PopupMenuButton<String>(
              onSelected: (v) async {
                if (v == 'folder') return _newFolder();
                final Widget page = switch (v) {
                  'settings' => SettingsScreen(),
                  'profile' => const ProfileScreen(),
                  _ => AboutScreen(),
                };
                await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
                await _reload();
              },
              itemBuilder: (_) => [
                PopupMenuItem(value: 'folder', child: Text(tr('مجلد جديد'))),
                PopupMenuItem(value: 'profile', child: Text(tr('معلوماتي وتواقيعي'))),
                PopupMenuItem(value: 'settings', child: Text(tr('الإعدادات'))),
                PopupMenuItem(value: 'about', child: Text(tr('حول التطبيق'))),
              ],
            ),
          ],
        ],
      );

  PreferredSizeWidget _selectionBar() => AppBar(
        leading: IconButton(icon: const Icon(Icons.close), onPressed: () => setState(_selected.clear)),
        title: Text(tr('{n} محدد', {'n': _selected.length})),
        actions: [
          IconButton(
            tooltip: tr('تحديد الكل'),
            icon: const Icon(Icons.select_all),
            onPressed: () => setState(() => _selected.addAll((_docs ?? const []).where((d) => d.folderId == _folderId).map((d) => d.id))),
          ),
          IconButton(tooltip: tr('دمج في ملف واحد'), icon: const Icon(Icons.merge_type), onPressed: _mergeSelected),
          IconButton(tooltip: tr('نقل إلى مجلد'), icon: const Icon(Icons.drive_file_move_outline), onPressed: _moveSelected),
          PopupMenuButton<String>(
            onSelected: (v) => switch (v) {
              'share' => _exportSelected(OutputAction.share),
              'save' => _exportSelected(OutputAction.save),
              'print' => _exportSelected(OutputAction.print),
              _ => _deleteSelected(),
            },
            itemBuilder: (_) => [
              PopupMenuItem(value: 'share', child: Text(tr('مشاركة كملف واحد'))),
              PopupMenuItem(value: 'save', child: Text(tr('حفظ كملف واحد'))),
              PopupMenuItem(value: 'print', child: Text(tr('طباعة'))),
              PopupMenuItem(value: 'delete', child: Text(tr('حذف'))),
            ],
          ),
        ],
      );
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.onScan, required this.searching, required this.inFolder});
  final VoidCallback onScan;
  final bool searching, inFolder;

  @override
  Widget build(BuildContext context) {
    if (searching) return Center(child: Text(tr('لا توجد نتائج')));
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(inFolder ? Icons.folder_open : Icons.description_outlined, size: 96, color: Theme.of(context).colorScheme.primary),
          const SizedBox(height: 16),
          Text(inFolder ? tr('المجلد فارغ') : tr('لا توجد مستندات بعد'), style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          Text(tr('صوّر أوراقك وسيتم قصّها وتسويتها وتحسينها تلقائياً، وكل شيء يبقى على جهازك.'), textAlign: TextAlign.center),
          const SizedBox(height: 24),
          FilledButton.icon(onPressed: onScan, icon: const Icon(Icons.document_scanner), label: Text(tr('ابدأ المسح'))),
        ]),
      ),
    );
  }
}

class _DocTileData {
  const _DocTileData({
    required this.doc,
    required this.size,
    required this.selected,
    required this.selecting,
    required this.snippet,
    required this.onTap,
    required this.onLongPress,
  });
  final ScanDocument doc;
  final int size;
  final bool selected, selecting;
  final String? snippet;
  final VoidCallback onTap, onLongPress;
}

String formatSize(int bytes) {
  if (bytes < 1024 * 1024) return tr('{n} ك.ب', {'n': (bytes / 1024).toStringAsFixed(0)});
  return tr('{n} م.ب', {'n': (bytes / 1048576).toStringAsFixed(1)});
}

Widget _thumb(ScanDocument doc, int width, BoxFit fit) {
  final first = doc.pages.isEmpty ? null : doc.pages.first;
  if (first == null) return const Icon(Icons.insert_drive_file_outlined);
  return FilledPageImage(
    docId: doc.id,
    page: first,
    extraVersion: '_${doc.updatedAt.millisecondsSinceEpoch}',
    thumbWidth: width,
    fit: fit,
  );
}

class _DocCard extends StatelessWidget {
  const _DocCard(this.d, {this.large = false});
  final _DocTileData d;
  final bool large;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      clipBehavior: Clip.antiAlias,
      shape: d.selected
          ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: scheme.primary, width: 3))
          : null,
      child: InkWell(
        onTap: d.onTap,
        onLongPress: d.onLongPress,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(
            child: Stack(fit: StackFit.expand, children: [
              Container(color: scheme.surfaceContainerHighest, child: _thumb(d.doc, large ? 900 : 360, BoxFit.cover)),
              if (d.selecting)
                PositionedDirectional(
                  top: 6,
                  start: 6,
                  child: Icon(d.selected ? Icons.check_circle : Icons.radio_button_unchecked, color: scheme.primary),
                ),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 6, 10, 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(d.doc.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.bold)),
              Text(
                '${tr('{n} صفحة', {'n': d.doc.pages.length})} · ${large ? '${formatSize(d.size)} · ' : ''}${formatDate(d.doc.updatedAt)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              if (d.snippet != null && d.snippet!.isNotEmpty)
                Text(d.snippet!, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: scheme.primary, fontSize: 12)),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _DocRow extends StatelessWidget {
  const _DocRow(this.d);
  final _DocTileData d;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListTile(
      selected: d.selected,
      onTap: d.onTap,
      onLongPress: d.onLongPress,
      leading: SizedBox(
        width: 48,
        height: 64,
        child: ClipRRect(borderRadius: BorderRadius.circular(4), child: _thumb(d.doc, 120, BoxFit.cover)),
      ),
      title: Text(d.doc.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        d.snippet?.isNotEmpty == true
            ? d.snippet!
            : '${tr('{n} صفحة', {'n': d.doc.pages.length})} · ${formatSize(d.size)} · ${formatDate(d.doc.updatedAt)}',
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: d.selecting ? Icon(d.selected ? Icons.check_circle : Icons.radio_button_unchecked, color: scheme.primary) : null,
    );
  }
}
