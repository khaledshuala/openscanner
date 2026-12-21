import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// Synthetic "photo of a page": paper with a strong shadow gradient and black text bars.
img.Image shadowedPage({int w = 600, int h = 800}) {
  final image = img.Image(width: w, height: h);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      // Paper brightness falls from 235 (left) to 120 (right) – a shadow.
      final paper = (235 - 115 * x / w).round();
      var v = paper;
      final isText = (y ~/ 20) % 3 == 1 && x % 100 < 70 && x > 40 && x < w - 40;
      if (isText) v = (paper * 0.25).round();
      image.setPixelRgb(x, y, v, v, (v * 0.95).round());
    }
  }
  return image;
}

Uint8List shadowedPageJpeg() => img.encodeJpg(shadowedPage(), quality: 92);
