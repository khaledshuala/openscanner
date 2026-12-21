import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:openscanner/models/scan_document.dart';
import 'package:openscanner/services/image_enhancer.dart';

import 'test_images.dart';

double _lumaAt(img.Image i, int x, int y) => img.getLuminance(i.getPixel(x, y)).toDouble();

void main() {
  test('magic colour removes the shadow: paper becomes near-white on both sides', () {
    final out = ImageEnhancer.applyFilter(shadowedPage(), PageFilter.magic);
    // Row 5 is paper only (no text).
    expect(_lumaAt(out, 20, 5), greaterThan(240));
    expect(_lumaAt(out, 580, 5), greaterThan(240), reason: 'shadowed side must be whitened');
    // Text stays dark on the shadowed side.
    expect(_lumaAt(out, 520, 30), lessThan(90));
  });

  test('black & white produces only pure black/white, text kept', () {
    final out = ImageEnhancer.applyFilter(shadowedPage(), PageFilter.bw);
    final values = <int>{};
    for (final p in out) {
      values.add(p.r.toInt());
    }
    expect(values.difference({0, 255}), isEmpty);
    expect(_lumaAt(out, 580, 5), 255);
    expect(_lumaAt(out, 520, 30), 0);
  });

  test('gray filter is grayscale', () {
    final out = ImageEnhancer.applyFilter(shadowedPage(), PageFilter.gray);
    final p = out.getPixel(300, 30);
    expect(p.r, p.g);
    expect(p.g, p.b);
  });

  test('auto contrast widens the range', () {
    final out = ImageEnhancer.applyFilter(shadowedPage(), PageFilter.auto);
    expect(_lumaAt(out, 20, 5), greaterThan(_lumaAt(shadowedPage(), 20, 5)));
  });

  test('render rotates by quarter turns and returns a JPEG', () {
    final jpg = ImageEnhancer.render(shadowedPageJpeg(), filter: PageFilter.original, rotation: 1);
    final decoded = img.decodeJpg(jpg)!;
    expect(decoded.width, 800);
    expect(decoded.height, 600);
  });

  test('render downsizes huge images (OOM guard)', () {
    final big = img.encodeJpg(img.Image(width: 5000, height: 2000), quality: 50);
    final decoded = img.decodeJpg(ImageEnhancer.render(big, filter: PageFilter.magic))!;
    expect(decoded.width, ImageEnhancer.maxEdge);
  });

  test('render throws FormatException on garbage', () {
    expect(
      () => ImageEnhancer.render(Uint8List.fromList(List.generate(100, (i) => i)), filter: PageFilter.original),
      throwsFormatException,
    );
  });

  test('otsu finds a threshold between two peaks', () {
    final t = ImageEnhancer.otsuThreshold(
        Uint8List.fromList([...List.filled(500, 30), ...List.filled(500, 200)]));
    expect(t, inInclusiveRange(30, 199));
  });
}

