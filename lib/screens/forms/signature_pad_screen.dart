import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../app_services.dart';
import '../../core/result.dart';
import '../../l10n/tr.dart';
import '../../services/signature_store.dart';
import '../../widgets/ui_helpers.dart';

/// Draw a signature with the finger, or lift it from a photo of paper.
/// Pops with the saved [SavedSignature].
class SignaturePadScreen extends StatefulWidget {
  const SignaturePadScreen({super.key});

  @override
  State<SignaturePadScreen> createState() => _SignaturePadScreenState();
}

class _Stroke {
  _Stroke(this.width);
  final double width;
  final points = <Offset>[];
}

class _SignaturePadScreenState extends State<SignaturePadScreen> {
  final _strokes = <_Stroke>[];
  double _width = 3.5;
  int _color = 0xFF0B2A8C;
  Uint8List? _fromPhoto;
  bool _saving = false;

  static const _colors = [0xFF111111, 0xFF0B2A8C, 0xFF1565C0];

  bool get _empty => _fromPhoto == null && _strokes.every((s) => s.points.isEmpty);

  Future<void> _photo(ImageSource source) async {
    final x = await ImagePicker().pickImage(source: source, imageQuality: 95, maxWidth: 2400);
    if (x == null || !mounted) return;
    try {
      final png = await withProgress(context, tr('جارٍ استخراج التوقيع...'),
          () async => signatureFromPhotoInIsolate(await x.readAsBytes()));
      if (!mounted) return;
      setState(() {
        _fromPhoto = png;
        _strokes.clear();
      });
    } on AppErrorException catch (e) {
      if (mounted) showError(context, e.error);
    } catch (_) {
      if (mounted) showError(context, const AppError(ErrorCode.signatureInvalid, 'لم أجد توقيعاً واضحاً في الصورة.'));
    }
  }

  /// Renders the strokes to a transparent PNG trimmed to the ink.
  Future<Uint8List?> _renderStrokes() async {
    final pts = [for (final s in _strokes) ...s.points];
    if (pts.length < 2) return null;
    var minX = double.infinity, minY = double.infinity, maxX = -double.infinity, maxY = -double.infinity;
    for (final p in pts) {
      minX = math.min(minX, p.dx);
      minY = math.min(minY, p.dy);
      maxX = math.max(maxX, p.dx);
      maxY = math.max(maxY, p.dy);
    }
    final pad = _width * 2 + 4;
    final w = maxX - minX + pad * 2, h = maxY - minY + pad * 2;
    if (w < 20 || h < 8) return null;
    final scale = math.min(4.0, 1400 / w);
    final rec = ui.PictureRecorder();
    final c = Canvas(rec)
      ..scale(scale)
      ..translate(pad - minX, pad - minY);
    for (final s in _strokes) {
      _paintStroke(c, s, Color(_color));
    }
    final image = await rec.endRecording().toImage((w * scale).ceil(), (h * scale).ceil());
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return data?.buffer.asUint8List();
  }

  Future<void> _save() async {
    if (_empty || _saving) return;
    setState(() => _saving = true);
    final png = _fromPhoto ?? await _renderStrokes();
    if (!mounted) return;
    if (png == null) {
      setState(() => _saving = false);
      showError(context, const AppError(ErrorCode.signatureInvalid, 'التوقيع فارغ أو غير صالح.'));
      return;
    }
    final store = AppServices.instance.signatures;
    final count = (await store.list()).length;
    final r = await store.add(png, tr('توقيع {n}', {'n': count + 1}));
    if (!mounted) return;
    setState(() => _saving = false);
    switch (r) {
      case Ok(:final value):
        Navigator.of(context).pop(value);
      case Err(:final error):
        showError(context, error);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('توقيع جديد')),
        actions: [
          IconButton(
            tooltip: tr('تراجع'),
            icon: const Icon(Icons.undo),
            onPressed: _strokes.isEmpty ? null : () => setState(() => _strokes.removeLast()),
          ),
          IconButton(
            tooltip: tr('مسح'),
            icon: const Icon(Icons.delete_outline),
            onPressed: _empty
                ? null
                : () => setState(() {
                      _strokes.clear();
                      _fromPhoto = null;
                    }),
          ),
          TextButton(onPressed: _empty || _saving ? null : _save, child: Text(tr('حفظ'))),
        ],
      ),
      body: Column(children: [
        Expanded(
          child: Container(
            margin: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
            ),
            clipBehavior: Clip.antiAlias,
            child: _fromPhoto != null
                ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Image.memory(_fromPhoto!)))
                : Directionality(
                    textDirection: TextDirection.ltr,
                    child: Stack(children: [
                      Positioned(
                        left: 24,
                        right: 24,
                        bottom: 60,
                        child: Container(height: 1.5, color: Colors.black26),
                      ),
                      Positioned(
                        left: 24,
                        bottom: 66,
                        child: Text('✕', style: TextStyle(color: Colors.black38, fontSize: 18)),
                      ),
                      GestureDetector(
                        onPanStart: (d) => setState(() => _strokes.add(_Stroke(_width)..points.add(d.localPosition))),
                        onPanUpdate: (d) => setState(() => _strokes.last.points.add(d.localPosition)),
                        child: CustomPaint(
                          painter: _PadPainter(_strokes, Color(_color)),
                          size: Size.infinite,
                        ),
                      ),
                    ]),
                  ),
          ),
        ),
        if (_fromPhoto == null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(children: [
              for (final c in _colors)
                Padding(
                  padding: const EdgeInsets.only(left: 6, right: 6),
                  child: InkWell(
                    onTap: () => setState(() => _color = c),
                    customBorder: const CircleBorder(),
                    child: CircleAvatar(
                      radius: 16,
                      backgroundColor: Color(c),
                      child: _color == c ? const Icon(Icons.check, color: Colors.white, size: 18) : null,
                    ),
                  ),
                ),
              const SizedBox(width: 8),
              const Icon(Icons.line_weight),
              Expanded(
                child: Slider(
                  value: _width,
                  min: 1.5,
                  max: 8,
                  onChanged: (v) => setState(() => _width = v),
                ),
              ),
            ]),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.center, children: [
            OutlinedButton.icon(
              icon: const Icon(Icons.photo_camera_outlined),
              label: Text(tr('من صورة توقيع على ورق')),
              onPressed: () => _photo(ImageSource.camera),
            ),
            OutlinedButton.icon(
              icon: const Icon(Icons.photo_library_outlined),
              label: Text(tr('من المعرض')),
              onPressed: () => _photo(ImageSource.gallery),
            ),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
          child: Text(tr('يُحفظ التوقيع داخل التطبيق فقط، ولا يظهر إلا في الصفحات التي تضعه عليها.'),
              textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall),
        ),
      ]),
    );
  }
}

void _paintStroke(Canvas c, _Stroke s, Color color) {
  final p = Paint()
    ..color = color
    ..strokeWidth = s.width
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round
    ..isAntiAlias = true;
  final pts = s.points;
  if (pts.isEmpty) return;
  if (pts.length == 1) {
    c.drawCircle(pts.first, s.width / 2, p..style = PaintingStyle.fill);
    return;
  }
  // Smooth: quadratic curves through mid-points.
  final path = Path()..moveTo(pts.first.dx, pts.first.dy);
  for (var i = 1; i < pts.length - 1; i++) {
    final mid = Offset((pts[i].dx + pts[i + 1].dx) / 2, (pts[i].dy + pts[i + 1].dy) / 2);
    path.quadraticBezierTo(pts[i].dx, pts[i].dy, mid.dx, mid.dy);
  }
  path.lineTo(pts.last.dx, pts.last.dy);
  c.drawPath(path, p);
}

class _PadPainter extends CustomPainter {
  _PadPainter(this.strokes, this.color);
  final List<_Stroke> strokes;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    for (final s in strokes) {
      _paintStroke(canvas, s, color);
    }
  }

  @override
  bool shouldRepaint(_PadPainter old) => true;
}
