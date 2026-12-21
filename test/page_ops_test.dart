import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:openscanner/models/scan_document.dart';
import 'package:openscanner/services/image_enhancer.dart';
import 'package:openscanner/services/page_ops.dart';

/// Dark table with a white sheet whose corners are known.
img.Image paperOnTable() {
  final im = img.Image(width: 400, height: 500)..clear(img.ColorRgb8(60, 50, 40));
  img.fillPolygon(im,
      vertices: [img.Point(80, 60), img.Point(330, 90), img.Point(350, 450), img.Point(50, 420)],
      color: img.ColorRgb8(240, 240, 235));
  return im;
}

/// White page with text bars and a skin-coloured finger entering from the left edge.
img.Image pageWithFinger() {
  final im = img.Image(width: 400, height: 400)..clear(img.ColorRgb8(245, 245, 240));
  img.fillRect(im, x1: 100, y1: 50, x2: 300, y2: 60, color: img.ColorRgb8(20, 20, 20));
  img.fillRect(im, x1: 0, y1: 180, x2: 90, y2: 230, color: img.ColorRgb8(224, 172, 140));
  return im;
}

double luma(img.Image i, int x, int y) => img.getLuminance(i.getPixel(x, y)).toDouble();

void main() {
  test('detectDocument finds the four paper corners', () {
    final q = PageOps.detectDocument(paperOnTable());
    expect(q.isFull, isFalse);
    expect(q.tl.x, closeTo(80 / 399, 0.03));
    expect(q.tl.y, closeTo(60 / 499, 0.03));
    expect(q.br.x, closeTo(350 / 399, 0.03));
    expect(q.bl.y, closeTo(420 / 499, 0.03));
  });

  test('detectDocument returns full frame when there is no page', () {
    final flat = img.Image(width: 200, height: 200)..clear(img.ColorRgb8(200, 200, 200));
    expect(PageOps.detectDocument(flat).isFull, isTrue);
  });

  test('warp flattens the quad: output is all paper', () {
    final src = paperOnTable();
    final q = PageOps.detectDocument(src);
    final out = PageOps.warp(src, q);
    expect(out.width, inInclusiveRange(240, 330));
    expect(out.height, inInclusiveRange(320, 380));
    // Inner points must be paper, not table.
    for (final (x, y) in [(10, 10), (out.width - 10, 10), (10, out.height - 10), (out.width - 10, out.height - 10)]) {
      expect(luma(out, x, y), greaterThan(200), reason: 'at $x,$y');
    }
  });

  test('crop quad validation rejects degenerate/self-crossing quads', () {
    expect(CropQuad.full.isValid, isTrue);
    const crossed = CropQuad(NPoint(0, 0), NPoint(1, 1), NPoint(1, 0), NPoint(0, 1));
    expect(crossed.isValid, isFalse);
    const tiny = CropQuad(NPoint(0.5, 0.5), NPoint(0.51, 0.5), NPoint(0.51, 0.51), NPoint(0.5, 0.51));
    expect(tiny.isValid, isFalse);
    expect(CropQuad.fromJson(crossed.toJson()), isNull);
  });

  test('auto finger removal replaces the finger with paper and keeps text', () {
    final out = PageOps.erase(pageWithFinger(), const [], true);
    expect(luma(out, 40, 205), greaterThan(225), reason: 'finger gone');
    expect(luma(out, 200, 55), lessThan(60), reason: 'text kept');
  });

  test('skin rule: paper and black ink are not skin, finger is', () {
    expect(PageOps.isSkin(245, 245, 240), isFalse);
    expect(PageOps.isSkin(20, 20, 20), isFalse);
    expect(PageOps.isSkin(224, 172, 140), isTrue);
  });

  test('manual eraser stroke removes a blot', () {
    final im = img.Image(width: 300, height: 300)..clear(img.ColorRgb8(240, 240, 240));
    img.fillCircle(im, x: 150, y: 150, radius: 15, color: img.ColorRgb8(30, 60, 200));
    final stroke = EraseStroke(const [NPoint(0.5, 0.5)], 0.08);
    final out = PageOps.erase(im, [stroke], false);
    expect(luma(out, 150, 150), greaterThan(220));
  });

  test('adjustments: brightness up, saturation down to gray, sharpen keeps size', () {
    final im = img.Image(width: 50, height: 50)..clear(img.ColorRgb8(100, 80, 60));
    final bright = PageOps.adjust(im, const Adjustments(brightness: 50));
    expect(luma(bright, 10, 10), greaterThan(luma(im, 10, 10) + 30));
    final gray = PageOps.adjust(im, const Adjustments(saturation: -100));
    final p = gray.getPixel(5, 5);
    expect((p.r - p.b).abs(), lessThanOrEqualTo(1));
    expect(PageOps.adjust(im, const Adjustments(sharpness: 80)).width, 50);
  });

  test('autoAdjust brightens a dark photo', () {
    final dark = img.Image(width: 100, height: 100)..clear(img.ColorRgb8(70, 70, 70));
    expect(PageOps.autoAdjust(dark).brightness, greaterThan(20));
  });

  test('render applies crop + fingers + filter end to end', () {
    final jpg = img.encodeJpg(paperOnTable(), quality: 95);
    final q = PageOps.detectDocument(paperOnTable());
    final out = img.decodeJpg(ImageEnhancer.render(jpg,
        filter: PageFilter.magic, edits: PageEdits(crop: q, autoRemoveFingers: true)))!;
    expect(out.width, lessThan(400));
    expect(luma(out, out.width ~/ 2, out.height ~/ 2), greaterThan(230));
  });

  test('edits JSON round-trip and fingerprint changes with edits', () {
    final e = PageEdits(
      crop: const CropQuad(NPoint(0.1, 0.1), NPoint(0.9, 0.1), NPoint(0.9, 0.9), NPoint(0.1, 0.9)),
      strokes: const [EraseStroke([NPoint(0.2, 0.3)], 0.05)],
      autoRemoveFingers: true,
      adjust: const Adjustments(contrast: 20),
    );
    final back = PageEdits.fromJson(e.toJson());
    expect(back.crop, e.crop);
    expect(back.strokes.single.points.single, const NPoint(0.2, 0.3));
    expect(back.adjust, e.adjust);
    expect(back.fingerprint, e.fingerprint);
    expect(PageEdits.none.fingerprint, isNot(e.fingerprint));
  });

  test('v1 documents (no edits field) still load', () {
    final v1 = {
      'schemaVersion': 1,
      'id': 'd',
      'title': 't',
      'pages': [
        {'id': 'p', 'filter': 'magic', 'rotation': 0, 'renderKey': 'magic_0'}
      ],
    };
    final doc = ScanDocument.fromJson(v1);
    expect(doc.pages.single.edits.crop, isNull);
    expect(doc.pages.single.isRenderFresh, isFalse, reason: 'old key format forces one re-render');
  });
}
