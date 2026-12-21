import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../l10n/tr.dart';

import '../../models/scan_document.dart';
import '../../services/preview.dart';

/// Paint over fingers, hands, stains or marks; they are replaced by the
/// surrounding paper. "Auto" detects fingers/hands touching the page edge.
class EraseScreen extends StatefulWidget {
  const EraseScreen({super.key, required this.original, required this.edits});
  final Uint8List original;
  final PageEdits edits;

  @override
  State<EraseScreen> createState() => _EraseScreenState();
}

class _EraseScreenState extends State<EraseScreen> {
  PreviewImage? _base; // cropped, nothing erased
  PreviewImage? _result; // with erasing applied
  late final List<EraseStroke> _strokes = [...widget.edits.strokes];
  late bool _auto = widget.edits.autoRemoveFingers;
  List<NPoint>? _current;
  double _radius = 0.03;
  bool _showResult = true;
  int _seq = 0;

  PageEdits get _cropOnly => PageEdits(crop: widget.edits.crop, angle: widget.edits.angle);

  @override
  void initState() {
    super.initState();
    renderPreview(widget.original, edits: _cropOnly, edge: 1400).then((p) {
      if (mounted) setState(() => _base = p);
      _refresh();
    });
  }

  Future<void> _refresh() async {
    final seq = ++_seq;
    if (_strokes.isEmpty && !_auto) {
      setState(() => _result = null);
      return;
    }
    final r = await renderPreview(widget.original,
        edits: _cropOnly.copyWith(strokes: _strokes, autoRemoveFingers: _auto), edge: 1400);
    if (mounted && seq == _seq) setState(() => _result = r);
  }

  @override
  Widget build(BuildContext context) {
    final base = _base;
    final shown = _showResult && _result != null ? _result! : base;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(tr('إزالة العناصر المتداخلة')),
        actions: [
          IconButton(
            tooltip: tr('تراجع'),
            onPressed: _strokes.isEmpty
                ? null
                : () {
                    setState(() => _strokes.removeLast());
                    _refresh();
                  },
            icon: const Icon(Icons.undo),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, widget.edits.copyWith(strokes: _strokes, autoRemoveFingers: _auto)),
            child: Text(tr('تم'), style: TextStyle(fontSize: 18)),
          ),
        ],
      ),
      body: shown == null
          ? const Center(child: CircularProgressIndicator())
          : Padding(
              padding: const EdgeInsets.all(12),
              child: Center(
                child: AspectRatio(
                  aspectRatio: shown.aspect,
                  child: LayoutBuilder(builder: (context, box) {
                    final size = Size(box.maxWidth, box.maxHeight);
                    NPoint toN(Offset o) => NPoint(o.dx / size.width, o.dy / size.height).clamp();
                    return GestureDetector(
                      onPanStart: (d) => setState(() {
                        _showResult = false;
                        _current = [toN(d.localPosition)];
                      }),
                      onPanUpdate: (d) => setState(() => _current = [..._current!, toN(d.localPosition)]),
                      onPanEnd: (_) {
                        final pts = _current;
                        setState(() {
                          if (pts != null && pts.isNotEmpty) _strokes.add(EraseStroke(List.unmodifiable(pts), _radius));
                          _current = null;
                          _showResult = true;
                        });
                        _refresh();
                      },
                      child: Stack(fit: StackFit.expand, children: [
                        Image.memory(shown.bytes, fit: BoxFit.fill, gaplessPlayback: true),
                        CustomPaint(
                          painter: _StrokePainter(
                            [
                              if (!_showResult) ..._strokes,
                              if (_current != null) EraseStroke(_current!, _radius),
                            ],
                          ),
                        ),
                      ]),
                    );
                  }),
                ),
              ),
            ),
      bottomNavigationBar: Container(
        color: Colors.black,
        child: SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            SwitchListTile(
              title: Text(tr('إزالة العناصر المتداخلة تلقائياً'), style: TextStyle(color: Colors.white)),
              subtitle: Text(tr('مثل الأصابع واليد عند أطراف الورقة'), style: TextStyle(color: Colors.white70)),
              value: _auto,
              onChanged: (v) {
                setState(() => _auto = v);
                _refresh();
              },
            ),
            Row(children: [
              const SizedBox(width: 16),
              const Icon(Icons.brush, color: Colors.white70),
              Expanded(
                child: Slider(
                  value: _radius,
                  min: 0.008,
                  max: 0.09,
                  label: tr('حجم الفرشاة'),
                  onChanged: (v) => setState(() => _radius = v),
                ),
              ),
              TextButton(
                onPressed: _result == null ? null : () => setState(() => _showResult = !_showResult),
                child: Text(_showResult ? tr('قبل') : tr('بعد')),
              ),
            ]),
            Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: Text(tr('امسح بإصبعك فوق ما تريد إزالته'), style: TextStyle(color: Colors.white70)),
            ),
          ]),
        ),
      ),
    );
  }
}

class _StrokePainter extends CustomPainter {
  _StrokePainter(this.strokes);
  final List<EraseStroke> strokes;

  @override
  void paint(Canvas canvas, Size size) {
    final longest = size.width > size.height ? size.width : size.height;
    for (final s in strokes) {
      final paint = Paint()
        ..color = Colors.redAccent.withValues(alpha: 0.45)
        ..strokeWidth = s.radius * longest * 2
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke;
      final pts = s.points.map((p) => Offset(p.x * size.width, p.y * size.height)).toList();
      if (pts.length == 1) {
        canvas.drawCircle(pts.first, s.radius * longest, paint..style = PaintingStyle.fill);
      } else {
        canvas.drawPath(Path()..addPolygon(pts, false), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_StrokePainter old) => true;
}
