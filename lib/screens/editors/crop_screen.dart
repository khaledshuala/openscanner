import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../l10n/tr.dart';

import '../../models/scan_document.dart';
import '../../services/preview.dart';
import '../../widgets/ui_helpers.dart';

/// Drag the four corners onto the page edges; the page is flattened on save.
class CropScreen extends StatefulWidget {
  const CropScreen({super.key, required this.original, required this.initial, this.initialAngle = 0});
  final Uint8List original;
  final CropQuad? initial;
  final double initialAngle;

  @override
  State<CropScreen> createState() => _CropScreenState();
}

class _CropScreenState extends State<CropScreen> {
  PreviewImage? _preview;
  late CropQuad _quad = widget.initial ?? CropQuad.full;
  int? _drag; // 0..3 corners, 4..7 edge mid-points
  bool _detecting = false;
  late double _angle = widget.initialAngle;
  bool _straightening = false;

  Future<void> _autoStraighten() async {
    setState(() => _straightening = true);
    final a = await detectSkewAngle(widget.original, _quad.isFull ? null : _quad);
    if (!mounted) return;
    setState(() {
      _straightening = false;
      _angle = a;
    });
    showInfo(context, a == 0 ? tr('الصفحة مستقيمة') : tr('تم تقويم الميل {a}°', {'a': a.toStringAsFixed(1)}));
  }

  @override
  void initState() {
    super.initState();
    renderPreview(widget.original, edge: 1600).then((p) {
      if (mounted) setState(() => _preview = p);
    });
  }

  Future<void> _auto() async {
    setState(() => _detecting = true);
    final q = await detectQuad(widget.original);
    if (!mounted) return;
    setState(() {
      _detecting = false;
      _quad = q;
    });
    if (q.isFull) showInfo(context, tr('لم أجد حواف واضحة. حرّك الزوايا يدوياً.'));
  }

  @override
  Widget build(BuildContext context) {
    final p = _preview;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(tr('قص وتسوية')),
        actions: [
          TextButton(
            onPressed: _quad.isValid ? () => Navigator.pop(context, (crop: _quad, angle: _angle)) : null,
            child: Text(tr('تم'), style: TextStyle(fontSize: 18)),
          ),
        ],
      ),
      body: p == null
          ? const Center(child: CircularProgressIndicator())
          : Padding(
              padding: const EdgeInsets.all(24),
              child: Center(
                child: AspectRatio(
                  aspectRatio: p.aspect,
                  child: LayoutBuilder(builder: (context, box) {
                    final size = Size(box.maxWidth, box.maxHeight);
                    Offset toPx(NPoint n) => Offset(n.x * size.width, n.y * size.height);
                    return GestureDetector(
                      onPanStart: (d) {
                        var best = -1;
                        var bestDist = 48.0;
                        final handles = [..._quad.points, ..._quad.edgeMids];
                        for (var i = 0; i < handles.length; i++) {
                          final dist = (toPx(handles[i]) - d.localPosition).distance;
                          if (dist < bestDist) {
                            bestDist = dist;
                            best = i;
                          }
                        }
                        _drag = best < 0 ? null : best;
                      },
                      onPanUpdate: (d) {
                        final i = _drag;
                        if (i == null) return;
                        final n = NPoint(d.localPosition.dx / size.width, d.localPosition.dy / size.height);
                        setState(() => _quad = i < 4 ? _quad.withPoint(i, n) : _quad.withMid(i - 4, n));
                      },
                      onPanEnd: (_) => _drag = null,
                      child: Stack(fit: StackFit.expand, children: [
                        Image.memory(p.bytes, fit: BoxFit.fill, gaplessPlayback: true),
                        CustomPaint(
                          painter: _QuadPainter(
                            _quad.points.map(toPx).toList(),
                            _quad.edgeMids.map(toPx).toList(),
                            _quad.isValid,
                            _drag,
                          ),
                        ),
                      ]),
                    );
                  }),
                ),
              ),
            ),
      bottomNavigationBar: SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            const SizedBox(width: 12),
            const Icon(Icons.straighten, color: Colors.white70),
            Expanded(
              child: Slider(
                value: _angle,
                min: -20,
                max: 20,
                divisions: 400,
                label: '${_angle.toStringAsFixed(1)}°',
                onChanged: (v) => setState(() => _angle = double.parse(v.toStringAsFixed(1))),
              ),
            ),
            SizedBox(width: 52, child: Text('${_angle.toStringAsFixed(1)}°', style: const TextStyle(color: Colors.white))),
          ]),
          Text(tr('اسحب النقاط في منتصف الحواف لتتبع الورقة المثنية'), style: TextStyle(color: Colors.white70, fontSize: 12)),
          Wrap(alignment: WrapAlignment.center, spacing: 4, children: [
          TextButton.icon(
            onPressed: _straightening ? null : _autoStraighten,
            icon: const Icon(Icons.align_horizontal_center),
            label: Text(tr('تقويم الميل')),
          ),
          TextButton.icon(
            onPressed: _detecting ? null : _auto,
            icon: _detecting
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.auto_awesome),
            label: Text(tr('كشف تلقائي')),
          ),
          TextButton.icon(
            onPressed: () => setState(() {
              _quad = CropQuad.full;
              _angle = 0;
            }),
            icon: const Icon(Icons.fullscreen),
            label: Text(tr('الصورة كاملة')),
          ),
          TextButton.icon(
            onPressed: _quad.isCurved ? () => setState(() => _quad = _quad.straightened) : null,
            icon: const Icon(Icons.horizontal_rule),
            label: Text(tr('حواف مستقيمة')),
          ),
          ]),
        ]),
      ),
    );
  }
}

class _QuadPainter extends CustomPainter {
  _QuadPainter(this.pts, this.mids, this.valid, this.active);
  final List<Offset> pts;
  final List<Offset> mids;
  final bool valid;
  final int? active;

  @override
  void paint(Canvas canvas, Size size) {
    // Each edge: quadratic curve through its mid-point (control = 2*mid - (a+b)/2).
    final path = Path()..moveTo(pts[0].dx, pts[0].dy);
    for (var i = 0; i < 4; i++) {
      final a = pts[i], b = pts[(i + 1) % 4], m = mids[i];
      final c = m * 2 - (a + b) / 2;
      path.quadraticBezierTo(c.dx, c.dy, b.dx, b.dy);
    }
    path.close();
    final shade = Path.combine(PathOperation.difference, Path()..addRect(Offset.zero & size), path);
    canvas.drawPath(shade, Paint()..color = Colors.black54);
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..color = valid ? Colors.lightBlueAccent : Colors.redAccent,
    );
    for (var i = 0; i < 4; i++) {
      canvas.drawCircle(pts[i], i == active ? 18 : 13, Paint()..color = Colors.white);
      canvas.drawCircle(pts[i], i == active ? 14 : 10, Paint()..color = Colors.lightBlue);
    }
    for (var i = 0; i < 4; i++) {
      final r = Rect.fromCenter(center: mids[i], width: i + 4 == active ? 22 : 16, height: i + 4 == active ? 22 : 16);
      canvas.drawRRect(RRect.fromRectAndRadius(r, const Radius.circular(4)), Paint()..color = Colors.white);
      canvas.drawRRect(RRect.fromRectAndRadius(r.deflate(3), const Radius.circular(3)), Paint()..color = Colors.amber);
    }
  }

  @override
  bool shouldRepaint(_QuadPainter old) => true;
}
