import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../app_services.dart';
import '../../core/result.dart';
import '../../l10n/tr.dart';
import '../../models/scan_document.dart';
import '../../services/autofill.dart';
import '../../services/form_painter.dart';
import '../../services/signature_store.dart';
import '../../widgets/ui_helpers.dart';
import 'profile_screen.dart';
import 'signature_pad_screen.dart';

enum _Tool { select, text, check, cross, dot, date, sign }

enum _Drag { none, move, resize, pinch }

/// Fill & sign: typed text, marks, dates and signatures on a page, by hand
/// or automatically from "My details". Pops with true when saved.
class FormEditorScreen extends StatefulWidget {
  const FormEditorScreen({super.key, required this.docId, required this.pageId});
  final String docId;
  final String pageId;

  @override
  State<FormEditorScreen> createState() => _FormEditorScreenState();
}

class _FormEditorScreenState extends State<FormEditorScreen> {
  final _s = AppServices.instance;
  static const _uuid = Uuid();
  final _view = TransformationController();

  File? _base;
  Size? _imageSize;
  List<Annotation> _items = [];
  List<Annotation> _saved = [];
  final _history = <List<Annotation>>[];
  Map<String, ui.Image> _sigs = {};
  String? _selected;
  _Tool _tool = _Tool.select;
  String? _pendingSignature;

  // Last used text style.
  FormFont _font = FormFont.sans;
  double _size = 0.02;
  int _color = formColors.first;
  bool _bold = false;

  // Gesture state.
  _Drag _drag = _Drag.none;
  Annotation? _dragStart;
  Offset _dragFocal = Offset.zero;
  Size _box = Size.zero;

  bool get _dirty => FormLayer(_items) != FormLayer(_saved);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _view.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final doc = (await _s.store.getDocument(widget.docId)).valueOrNull;
    final page = doc?.pages.where((p) => p.id == widget.pageId).firstOrNull;
    if (page == null) {
      if (mounted) Navigator.of(context).pop();
      return;
    }
    final base = _s.store.outputFile(widget.docId, page.id);
    final bytes = await base.readAsBytes();
    final desc = await ui.ImageDescriptor.encoded(await ui.ImmutableBuffer.fromUint8List(bytes));
    final size = Size(desc.width.toDouble(), desc.height.toDouble());
    desc.dispose();
    final sigs = await _s.composer.signatures(page.form.signatureIds);
    if (!mounted) return;
    setState(() {
      _base = base;
      _imageSize = size;
      _items = [...page.form.items];
      _saved = [...page.form.items];
      _sigs = sigs;
    });
  }

  Annotation? get _sel => _items.where((a) => a.id == _selected).firstOrNull;

  void _snapshot() {
    _history.add([..._items]);
    if (_history.length > 100) _history.removeAt(0);
  }

  void _undo() {
    if (_history.isEmpty) return;
    setState(() {
      _items = _history.removeLast();
      if (_sel == null) _selected = null;
    });
  }

  void _replace(Annotation a, {bool snapshot = true}) {
    if (snapshot) _snapshot();
    setState(() => _items = [for (final x in _items) x.id == a.id ? a : x]);
  }

  void _add(Annotation a) {
    _snapshot();
    setState(() {
      _items = [..._items, a];
      _selected = a.id;
      _tool = _Tool.select;
    });
  }

  void _delete() {
    final id = _selected;
    if (id == null) return;
    _snapshot();
    setState(() {
      _items = _items.where((a) => a.id != id).toList();
      _selected = null;
    });
  }

  Future<void> _save() async {
    final r = await _s.store.updatePage(widget.docId, widget.pageId, form: FormLayer(List.unmodifiable(_items)));
    if (!mounted) return;
    switch (r) {
      case Ok():
        _saved = [..._items];
        Navigator.of(context).pop(true);
      case Err(:final error):
        showError(context, error);
    }
  }

  // ---------- placing ----------

  Future<String?> _askText(String initial) {
    final c = TextEditingController(text: initial);
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('النص')),
        content: TextField(controller: c, autofocus: true, minLines: 1, maxLines: 4, maxLength: 300),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('إلغاء'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: Text(tr('تم'))),
        ],
      ),
    );
  }

  String _today() {
    final d = DateTime.now();
    return '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}.${d.year}';
  }

  Future<void> _placeAt(Offset p) async {
    final nx = (p.dx / _box.width).clamp(0.0, 1.0), ny = (p.dy / _box.height).clamp(0.0, 1.0);
    switch (_tool) {
      case _Tool.select:
        return;
      case _Tool.text:
      case _Tool.date:
        final text = _tool == _Tool.date ? _today() : await _askText('');
        if (text == null || text.trim().isEmpty) return;
        _add(TextAnnotation(
            id: _uuid.v4(), cx: nx, cy: ny, text: text.trim(), font: _font, size: _size, color: _color, bold: _bold));
      case _Tool.check:
      case _Tool.cross:
      case _Tool.dot:
        _add(MarkAnnotation(
          id: _uuid.v4(),
          cx: nx,
          cy: ny,
          kind: switch (_tool) { _Tool.cross => MarkKind.cross, _Tool.dot => MarkKind.dot, _ => MarkKind.check },
          size: math.max(0.018, _size * 1.2),
          color: _color,
        ));
      case _Tool.sign:
        final id = _pendingSignature;
        if (id == null) return;
        _add(SignatureAnnotation(id: _uuid.v4(), cx: nx, cy: ny, signatureId: id, width: 0.25));
    }
  }

  Future<SavedSignature?> _chooseSignature() async {
    final list = await _s.signatures.list();
    if (!mounted) return null;
    if (list.isEmpty) {
      return Navigator.of(context).push<SavedSignature>(MaterialPageRoute(builder: (_) => const SignaturePadScreen()));
    }
    if (list.length == 1) return list.first;
    return showModalBottomSheet<SavedSignature>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          for (final s in list)
            ListTile(
              leading: Container(
                  width: 100, height: 44, color: Colors.white, child: Image.file(_s.signatures.file(s.id), fit: BoxFit.contain)),
              title: Text(s.name.isEmpty ? tr('توقيع') : s.name),
              onTap: () => Navigator.pop(ctx, s),
            ),
          ListTile(
            leading: const Icon(Icons.add),
            title: Text(tr('توقيع جديد')),
            onTap: () async {
              final n = await Navigator.of(ctx)
                  .push<SavedSignature>(MaterialPageRoute(builder: (_) => const SignaturePadScreen()));
              if (ctx.mounted) Navigator.pop(ctx, n);
            },
          ),
        ]),
      ),
    );
  }

  Future<void> _pickTool(_Tool t) async {
    if (t == _Tool.sign) {
      final sig = await _chooseSignature();
      if (sig == null || !mounted) return;
      final images = await _s.composer.signatures({sig.id});
      if (!mounted) return;
      setState(() {
        _sigs = {..._sigs, ...images};
        _pendingSignature = sig.id;
      });
    }
    setState(() {
      _tool = _tool == t ? _Tool.select : t;
      _selected = null;
    });
  }

  // ---------- auto fill ----------

  Future<void> _autoFill() async {
    final profile = _s.profile.current;
    final sigList = await _s.signatures.list();
    if (!mounted) return;
    if (profile.isEmpty) {
      final go = await confirm(context, tr('أضف معلوماتك أولاً (الاسم، العنوان...) ليستطيع المساعد تعبئة النماذج.'),
          ok: tr('معلوماتي'));
      if (go && mounted) {
        await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ProfileScreen()));
      }
      return;
    }
    final base = _base, size = _imageSize;
    if (base == null || size == null) return;
    final r = await withProgress(context, tr('أقرأ النموذج وأبحث عن الخانات...'), () => _s.ocr.words(base.path));
    if (!mounted) return;
    final (List<OcrWord> words, double aspect) = switch (r) {
      Ok(:final value) => value,
      Err(:final error) => () {
          showError(context, error);
          return (const <OcrWord>[], 1.0);
        }(),
    };
    if (words.isEmpty) return;
    final sig = sigList.firstOrNull;
    if (sig != null) {
      final images = await _s.composer.signatures({sig.id});
      _sigs = {..._sigs, ...images};
    }
    final result = autoFill(
      words: words,
      aspect: aspect,
      profile: profile,
      now: DateTime.now(),
      signatureId: sig?.id,
      signatureAspect: sig?.aspect ?? 0.4,
      newId: _uuid.v4,
    );
    if (!mounted) return;
    if (result.proposals.isEmpty) {
      showInfo(
          context,
          result.missing.isEmpty
              ? tr('لم أجد خانات فارغة أعرف قيمتها في هذه الصفحة.')
              : tr('وجدت خانات لا توجد قيمتها في معلوماتي: {f}', {'f': result.missing.map(tr).toSet().join('، ')}));
      return;
    }
    final accepted = await _review(result);
    if (accepted == null || accepted.isEmpty || !mounted) return;
    _snapshot();
    setState(() {
      _items = [..._items, ...accepted];
      _selected = null;
      _tool = _Tool.select;
    });
    showInfo(context, tr('أضفت {n} خانة. يمكنك تحريك أي خانة أو تعديلها، أو الضغط على «تراجع» لإلغاء التعبئة كلها.', {'n': accepted.length}));
  }

  Future<List<Annotation>?> _review(AutoFillResult result) {
    final keep = List<bool>.filled(result.proposals.length, true);
    final controllers = [
      for (final p in result.proposals)
        TextEditingController(text: p.annotation is TextAnnotation ? (p.annotation as TextAnnotation).text : '')
    ];
    return showModalBottomSheet<List<Annotation>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
          child: DraggableScrollableSheet(
            expand: false,
            initialChildSize: 0.75,
            builder: (_, scroll) => Column(children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Text(tr('راجع التعبئة: أبقِ الصحيح، أزل العلامة عن الخطأ، أو عدّل القيمة.'),
                    style: Theme.of(ctx).textTheme.titleSmall),
              ),
              Expanded(
                child: ListView(controller: scroll, padding: const EdgeInsets.symmetric(horizontal: 8), children: [
                  for (var i = 0; i < result.proposals.length; i++)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(4, 4, 12, 8),
                        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Checkbox(value: keep[i], onChanged: (v) => set(() => keep[i] = v ?? false)),
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              const SizedBox(height: 8),
                              Text('${tr(result.proposals[i].label)} · «${result.proposals[i].labelText}»',
                                  style: Theme.of(ctx).textTheme.labelMedium),
                              const SizedBox(height: 6),
                              if (result.proposals[i].annotation is TextAnnotation)
                                TextField(
                                  controller: controllers[i],
                                  enabled: keep[i],
                                  decoration: const InputDecoration(isDense: true, border: OutlineInputBorder()),
                                )
                              else
                                Container(
                                  height: 48,
                                  color: Colors.white,
                                  child: Image.file(
                                      _s.signatures.file((result.proposals[i].annotation as SignatureAnnotation).signatureId)),
                                ),
                            ]),
                          ),
                        ]),
                      ),
                    ),
                  if (result.missing.isNotEmpty)
                    ListTile(
                      leading: const Icon(Icons.info_outline),
                      title: Text(tr('خانات بلا قيمة في معلوماتي: {f}', {'f': result.missing.map(tr).toSet().join('، ')})),
                    ),
                ]),
              ),
              SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(children: [
                    Expanded(child: OutlinedButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('إلغاء')))),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton(
                        onPressed: () {
                          final out = <Annotation>[];
                          for (var i = 0; i < result.proposals.length; i++) {
                            if (!keep[i]) continue;
                            final a = result.proposals[i].annotation;
                            if (a is TextAnnotation) {
                              final t = controllers[i].text.trim();
                              if (t.isEmpty) continue;
                              out.add(a.copyWith(text: t));
                            } else {
                              out.add(a);
                            }
                          }
                          Navigator.pop(ctx, out);
                        },
                        child: Text(tr('إضافة المحدد')),
                      ),
                    ),
                  ]),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  // ---------- gestures ----------

  FormPainter get _painter => FormPainter(FormLayer(_items), _sigs);

  Annotation? _hit(Offset p) {
    for (final a in _items.reversed) {
      if (_painter.boundsOf(a, _box).inflate(14).contains(p)) return a;
    }
    return null;
  }

  void _onTap(TapUpDetails d) {
    final hit = _hit(d.localPosition);
    if (_tool != _Tool.select && hit == null) {
      _placeAt(d.localPosition);
      return;
    }
    setState(() => _selected = hit?.id);
  }

  void _onScaleStart(ScaleStartDetails d) {
    final sel = _sel;
    _drag = _Drag.none;
    if (sel == null) return;
    final r = _painter.boundsOf(sel, _box);
    if (d.pointerCount >= 2) {
      _drag = _Drag.pinch;
    } else if ((d.localFocalPoint - r.bottomRight).distance < 28) {
      _drag = _Drag.resize;
    } else if (r.inflate(14).contains(d.localFocalPoint)) {
      _drag = _Drag.move;
    }
    if (_drag != _Drag.none) {
      _snapshot();
      _dragStart = sel;
      _dragFocal = d.localFocalPoint;
    }
  }

  Annotation _withSize(Annotation a, double f) => switch (a) {
        TextAnnotation() => a.copyWith(size: a.size * f),
        MarkAnnotation() => a.copyWith(size: a.size * f),
        SignatureAnnotation() => a.copyWith(width: a.width * f),
      };

  void _onScaleUpdate(ScaleUpdateDetails d) {
    final start = _dragStart;
    if (start == null || _drag == _Drag.none) return;
    switch (_drag) {
      case _Drag.move:
        final delta = d.localFocalPoint - _dragFocal;
        _replace(start.moved(start.cx + delta.dx / _box.width, start.cy + delta.dy / _box.height), snapshot: false);
      case _Drag.resize:
        final r = _painter.boundsOf(start, _box);
        final from = (_dragFocal - r.center).distance, to = (d.localFocalPoint - r.center).distance;
        if (from > 4) _replace(_withSize(start, to / from), snapshot: false);
      case _Drag.pinch:
        var a = _withSize(start, d.scale);
        if (a is SignatureAnnotation) a = a.copyWith(angle: start is SignatureAnnotation ? start.angle + d.rotation * 180 / math.pi : 0);
        _replace(a, snapshot: false);
      case _Drag.none:
        break;
    }
  }

  void _onScaleEnd(ScaleEndDetails d) {
    final sel = _sel;
    if (sel is TextAnnotation) _size = sel.size;
    _drag = _Drag.none;
    _dragStart = null;
  }

  // ---------- UI ----------

  @override
  Widget build(BuildContext context) {
    final size = _imageSize, base = _base;
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final leave = await confirm(context, tr('الخروج بدون حفظ التعبئة؟'), ok: tr('خروج'));
        if (leave && context.mounted) {
          _saved = [..._items];
          Navigator.of(context).pop(false);
        }
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          title: Text(tr('تعبئة وتوقيع')),
          actions: [
            IconButton(tooltip: tr('تراجع'), icon: const Icon(Icons.undo), onPressed: _history.isEmpty ? null : _undo),
            TextButton(onPressed: _save, child: Text(tr('حفظ'))),
          ],
        ),
        body: size == null || base == null
            ? const Center(child: CircularProgressIndicator())
            : Column(children: [
                Expanded(
                  child: LayoutBuilder(builder: (ctx, c) {
                    final scale = math.min(c.maxWidth / size.width, c.maxHeight / size.height);
                    _box = Size(size.width * scale, size.height * scale);
                    final selecting = _sel != null;
                    return InteractiveViewer(
                      transformationController: _view,
                      maxScale: 6,
                      panEnabled: !selecting,
                      scaleEnabled: !selecting,
                      child: Center(
                        child: SizedBox.fromSize(
                          size: _box,
                          child: Directionality(
                            textDirection: TextDirection.ltr,
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTapUp: _onTap,
                              onScaleStart: selecting ? _onScaleStart : null,
                              onScaleUpdate: selecting ? _onScaleUpdate : null,
                              onScaleEnd: selecting ? _onScaleEnd : null,
                              child: Stack(fit: StackFit.expand, children: [
                                Image.file(base, fit: BoxFit.fill, gaplessPlayback: true),
                                CustomPaint(painter: _EditorPainter(_painter, _sel)),
                              ]),
                            ),
                          ),
                        ),
                      ),
                    );
                  }),
                ),
                Container(
                  color: Theme.of(context).colorScheme.surface,
                  child: SafeArea(top: false, child: _sel == null ? _toolbar() : _properties(_sel!)),
                ),
              ]),
      ),
    );
  }

  Widget _toolbar() {
    final hint = switch (_tool) {
      _Tool.select => tr('اختر أداة ثم اضغط على مكانها في الصفحة، أو اضغط على عنصر لتعديله.'),
      _Tool.sign => tr('اضغط حيث تريد وضع التوقيع.'),
      _ => tr('اضغط على مكان الكتابة في الصفحة.'),
    };
    Widget tool(_Tool t, IconData icon, String label) => _ToolButton(
          icon: icon,
          label: label,
          active: _tool == t,
          onTap: () => _pickTool(t),
        );
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
        child: Text(hint, style: Theme.of(context).textTheme.bodySmall, textAlign: TextAlign.center),
      ),
      SizedBox(
        height: 74,
        child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 8), children: [
          _ToolButton(icon: Icons.auto_awesome, label: tr('تعبئة تلقائية'), active: false, onTap: _autoFill),
          tool(_Tool.text, Icons.text_fields, tr('نص')),
          tool(_Tool.sign, Icons.draw_outlined, tr('توقيع')),
          tool(_Tool.date, Icons.today_outlined, tr('تاريخ')),
          tool(_Tool.check, Icons.check, tr('صح')),
          tool(_Tool.cross, Icons.close, tr('خطأ')),
          tool(_Tool.dot, Icons.circle, tr('نقطة')),
          _ToolButton(
            icon: Icons.person_outline,
            label: tr('معلوماتي'),
            active: false,
            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ProfileScreen())),
          ),
        ]),
      ),
    ]);
  }

  Widget _colors(int current, void Function(int) onPick) => Row(mainAxisSize: MainAxisSize.min, children: [
        for (final c in formColors)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 3),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: () => onPick(c),
              child: CircleAvatar(
                radius: 14,
                backgroundColor: Color(c),
                child: current == c ? const Icon(Icons.check, size: 16, color: Colors.white) : null,
              ),
            ),
          ),
      ]);

  Widget _properties(Annotation a) {
    final common = Row(children: [
      IconButton(tooltip: tr('حذف'), icon: const Icon(Icons.delete_outline), onPressed: _delete),
      IconButton(
        tooltip: tr('نسخ'),
        icon: const Icon(Icons.copy_all_outlined),
        onPressed: () {
          final copy = Annotation.fromJson({...a.toJson(), 'id': _uuid.v4()}).moved(a.cx + 0.02, a.cy + 0.02);
          _add(copy);
        },
      ),
      const Spacer(),
      TextButton(onPressed: () => setState(() => _selected = null), child: Text(tr('تم'))),
    ]);
    final List<Widget> rows;
    switch (a) {
      case TextAnnotation():
        rows = [
          Row(children: [
            Expanded(
              child: OutlinedButton.icon(
                icon: const Icon(Icons.edit_outlined),
                label: Text(a.text, maxLines: 1, overflow: TextOverflow.ellipsis),
                onPressed: () async {
                  final t = await _askText(a.text);
                  if (t != null && t.trim().isNotEmpty) _replace(a.copyWith(text: t.trim()));
                },
              ),
            ),
          ]),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [
              for (final f in FormFont.values)
                Padding(
                  padding: const EdgeInsets.only(left: 4, right: 4),
                  child: ChoiceChip(
                    label: Text(tr(f.arLabel),
                        style: TextStyle(
                            fontFamily: switch (f) {
                              FormFont.sans => null,
                              FormFont.serif => 'serif',
                              FormFont.mono => 'monospace',
                              FormFont.hand => 'ArefRuqaa',
                            })),
                    selected: a.font == f,
                    onSelected: (_) {
                      _font = f;
                      _replace(a.copyWith(font: f));
                    },
                  ),
                ),
            ]),
          ),
          Row(children: [
            const Icon(Icons.format_size, size: 20),
            Expanded(
              child: Slider(
                value: a.size.clamp(0.008, 0.08),
                min: 0.008,
                max: 0.08,
                onChangeStart: (_) => _snapshot(),
                onChanged: (v) {
                  _size = v;
                  _replace(a.copyWith(size: v), snapshot: false);
                },
              ),
            ),
            IconButton(
              isSelected: a.bold,
              icon: const Icon(Icons.format_bold),
              onPressed: () {
                _bold = !a.bold;
                _replace(a.copyWith(bold: !a.bold));
              },
            ),
            IconButton(
              icon: Icon(switch (a.align) {
                TextAlignKind.start => Icons.format_align_left,
                TextAlignKind.center => Icons.format_align_center,
                TextAlignKind.end => Icons.format_align_right,
              }),
              onPressed: () {
                // Keep the text where it is while changing the anchor.
                final r = _painter.boundsOf(a, _box);
                final next = TextAlignKind.values[(a.align.index + 1) % 3];
                final x = switch (next) {
                  TextAlignKind.start => r.left,
                  TextAlignKind.center => r.center.dx,
                  TextAlignKind.end => r.right,
                };
                _replace(a.copyWith(align: next, cx: x / _box.width));
              },
            ),
          ]),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: _colors(a.color, (c) {
              _color = c;
              _replace(a.copyWith(color: c));
            }),
          ),
        ];
      case MarkAnnotation():
        rows = [
          Row(children: [
            for (final k in MarkKind.values)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: ChoiceChip(
                  label: Icon(switch (k) { MarkKind.check => Icons.check, MarkKind.cross => Icons.close, MarkKind.dot => Icons.circle }, size: 18),
                  selected: a.kind == k,
                  onSelected: (_) => _replace(a.copyWith(kind: k)),
                ),
              ),
            const Spacer(),
            _colors(a.color, (c) {
              _color = c;
              _replace(a.copyWith(color: c));
            }),
          ]),
          Row(children: [
            const Icon(Icons.photo_size_select_small, size: 20),
            Expanded(
              child: Slider(
                value: a.size.clamp(0.008, 0.08),
                min: 0.008,
                max: 0.08,
                onChangeStart: (_) => _snapshot(),
                onChanged: (v) => _replace(a.copyWith(size: v), snapshot: false),
              ),
            ),
          ]),
        ];
      case SignatureAnnotation():
        rows = [
          Row(children: [
            const Icon(Icons.photo_size_select_large, size: 20),
            Expanded(
              child: Slider(
                value: a.width.clamp(0.05, 0.8),
                min: 0.05,
                max: 0.8,
                onChangeStart: (_) => _snapshot(),
                onChanged: (v) => _replace(a.copyWith(width: v), snapshot: false),
              ),
            ),
          ]),
          Row(children: [
            const Icon(Icons.rotate_right, size: 20),
            Expanded(
              child: Slider(
                value: a.angle,
                min: -45,
                max: 45,
                onChangeStart: (_) => _snapshot(),
                onChanged: (v) => _replace(a.copyWith(angle: v), snapshot: false),
              ),
            ),
          ]),
        ];
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      child: Column(mainAxisSize: MainAxisSize.min, children: [...rows, common]),
    );
  }
}

class _EditorPainter extends CustomPainter {
  _EditorPainter(this.form, this.selected);
  final FormPainter form;
  final Annotation? selected;

  @override
  void paint(Canvas canvas, Size size) {
    form.paint(canvas, size, placeholders: true);
    final s = selected;
    if (s == null) return;
    final r = form.boundsOf(s, size).inflate(6);
    final p = Paint()
      ..color = const Color(0xFF1E88E5)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    canvas.drawRRect(RRect.fromRectAndRadius(r, const Radius.circular(4)), p);
    canvas.drawCircle(r.bottomRight, 9, Paint()..color = const Color(0xFF1E88E5));
    canvas.drawCircle(r.bottomRight, 4, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(_EditorPainter old) => true;
}

class _ToolButton extends StatelessWidget {
  const _ToolButton({required this.icon, required this.label, required this.active, required this.onTap});
  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
      child: Material(
        color: active ? cs.primaryContainer : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon),
              const SizedBox(height: 2),
              Text(label, style: const TextStyle(fontSize: 12)),
            ]),
          ),
        ),
      ),
    );
  }
}

