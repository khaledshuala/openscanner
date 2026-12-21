import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../models/scan_document.dart';
import '../../services/preview.dart';
import '../../widgets/ui_helpers.dart';

/// Drag the four corners onto the page edges; the page is flattened on save.
class CropScreen extends StatefulWidget {
  const CropScreen({super.key, required this.original, required this.initial});
  final Uint8List original;
  final CropQuad? initial;

  @override
  State<CropScreen> createState() => _CropScreenState();
}

class _CropScreenState extends State<CropScreen> {
  PreviewImage? _preview;
  late CropQuad _quad = widget.initial ?? CropQuad.full;
  int? _drag;
  bool _detecting = false;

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
    if (q.isFull) showInfo(context, 'لم أجد حواف واضحة. حرّك الزوايا يدوياً.');
  }

  @override
  Widget build(BuildContext context) {
    final p = _preview;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: const Text('قص وتسوية'),
        actions: [
          TextButton(
            onPressed: _quad.isValid ? () => Navigator.pop(context, _quad) : null,
            child: const Text('تم', style: TextStyle(fontSize: 18)),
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
                        var bestDist = 60.0;
                        for (var i = 0; i < 4; i++) {
                          final dist = (toPx(_quad.points[i]) - d.localPosition).distance;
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
                        setState(() => _quad = _quad.withPoint(
                            i, NPoint(d.localPosition.dx / size.width, d.localPosition.dy / size.height)));
                      },
                      onPanEnd: (_) => _drag = null,
                      child: Stack(fit: StackFit.expand, children: [
                        Image.memory(p.bytes, fit: BoxFit.fill, gaplessPlayback: true),
                        CustomPaint(painter: _QuadPainter(_quad.points.map(toPx).toList(), _quad.isValid, _drag)),
                      ]),
                    );
                  }),
                ),
              ),
            ),
      bottomNavigationBar: SafeArea(
        child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
          TextButton.icon(
            onPressed: _detecting ? null : _auto,
            icon: _detecting
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.auto_awesome),
            label: const Text('كشف تلقائي'),
          ),
          TextButton.icon(
            onPressed: () => setState(() => _quad = CropQuad.full),
            icon: const Icon(Icons.fullscreen),
            label: const Text('الصورة كاملة'),
          ),
        ]),
      ),
    );
  }
}

class _QuadPainter extends CustomPainter {
  _QuadPainter(this.pts, this.valid, this.active);
  final List<Offset> pts;
  final bool valid;
  final int? active;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()..addPolygon(pts, true);
    final shade = Path.combine(PathOperation.difference, Path()..addRect(Offset.zero & size), path);
    canvas.drawPath(shade, Paint()..color = Colors.black54);
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..color = valid ? Colors.lightBlueAccent : Colors.redAccent,
    );
    for (var i = 0; i < pts.length; i++) {
      canvas.drawCircle(pts[i], i == active ? 18 : 13, Paint()..color = Colors.white);
      canvas.drawCircle(pts[i], i == active ? 14 : 10, Paint()..color = Colors.lightBlue);
    }
  }

  @override
  bool shouldRepaint(_QuadPainter old) => old.pts != pts || old.valid != valid || old.active != active;
}
