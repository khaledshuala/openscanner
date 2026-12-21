import 'package:flutter_test/flutter_test.dart';
import 'dart:ui' show Size;
import 'package:image/image.dart' as img;
import 'package:openscanner/models/scan_document.dart';
import 'package:openscanner/services/form_painter.dart';

void main() {
  testWidgets('composeJpeg draws the form onto the page at full size', (tester) async {
    final base = img.encodeJpg(img.Image(width: 400, height: 300)..clear(img.ColorRgb8(255, 255, 255)), quality: 95);
    const layer = FormLayer([
      MarkAnnotation(id: 'm', cx: 0.5, cy: 0.5, kind: MarkKind.dot, size: 0.1, color: 0xFF000000),
      TextAnnotation(id: 't', cx: 0.05, cy: 0.1, text: 'Wuppertal', size: 0.05),
    ]);
    final out = await tester.runAsync(() => FormComposer.composeJpeg(base, layer, const {}));
    final im = img.decodeJpg(out!)!;
    expect(im.width, 400);
    expect(im.height, 300);
    expect(img.getLuminance(im.getPixel(200, 150)), lessThan(60), reason: 'dot drawn in the centre');
    expect(img.getLuminance(im.getPixel(390, 290)), greaterThan(240), reason: 'rest of the page untouched');
  });

  test('bounds follow the anchor rules', () {
    const p = FormPainter(FormLayer(), {});
    const t = TextAnnotation(id: 't', cx: 0.5, cy: 0.5, text: 'abc', align: TextAlignKind.end);
    final r = p.boundsOf(t, const Size(1000, 1400));
    expect(r.right, closeTo(500, 0.01));
    final s = p.boundsOf(const SignatureAnnotation(id: 's', cx: 0.5, cy: 0.5, signatureId: 'x', width: 0.2), const Size(1000, 1400));
    expect(s.width, closeTo(200, 0.01));
  });
}
