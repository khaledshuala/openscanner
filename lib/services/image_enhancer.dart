import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../models/scan_document.dart';
import 'page_ops.dart';

/// Pure-Dart page enhancement. All functions are synchronous and isolate-safe:
/// call them through `compute`/`Isolate.run` from the UI.
class ImageEnhancer {
  ImageEnhancer._();

  /// Longest edge after processing (OOM guard for 50-200 MP Samsung photos).
  static const maxEdge = 3500;

  /// Decodes [bytes], applies [filter] and [rotation] and returns JPEG bytes.
  /// Throws [FormatException] if the image cannot be decoded.
  static Uint8List render(
    Uint8List bytes, {
    required PageFilter filter,
    int rotation = 0,
    PageEdits edits = PageEdits.none,
    int quality = 90,
    int maxEdgeOverride = maxEdge,
  }) {
    var image = decodeRgb(bytes, maxEdgeOverride);
    // Pipeline: crop/flatten → erase → filter → adjustments → rotate.
    if (edits.crop != null) image = PageOps.warp(image, edits.crop!);
    image = PageOps.rotateFine(image, edits.angle);
    image = PageOps.erase(image, edits.strokes, edits.autoRemoveFingers);
    image = applyFilter(image, filter);
    image = PageOps.adjust(image, edits.adjust);
    final turns = ((rotation % 4) + 4) % 4;
    if (turns != 0) image = img.copyRotate(image, angle: 90 * turns);
    return img.encodeJpg(image, quality: quality);
  }

  /// Decodes, applies EXIF orientation, limits size and converts to RGB8.
  static img.Image decodeRgb(Uint8List bytes, [int edge = maxEdge]) {
    final decoded = img.decodeImage(bytes);
    if (decoded == null) throw const FormatException('cannot decode image');
    var image = img.bakeOrientation(decoded);
    image = limitSize(image, edge);
    if (image.numChannels != 3 || image.format != img.Format.uint8) {
      image = image.convert(format: img.Format.uint8, numChannels: 3);
    }
    return image;
  }

  static img.Image limitSize(img.Image image, int edge) {
    final longest = math.max(image.width, image.height);
    if (longest <= edge) return image;
    final scale = edge / longest;
    return img.copyResize(
      image,
      width: (image.width * scale).round(),
      height: (image.height * scale).round(),
      interpolation: img.Interpolation.average,
    );
  }

  /// Applies [filter] to an RGB uint8 image and returns a new image.
  static img.Image applyFilter(img.Image src, PageFilter filter) {
    switch (filter) {
      case PageFilter.original:
        return src;
      case PageFilter.auto:
        return _autoContrast(src);
      case PageFilter.magic:
        return _magicColor(src);
      case PageFilter.gray:
        return _grayNormalized(src);
      case PageFilter.bw:
        return _blackWhite(src);
      case PageFilter.lighten:
        return _lighten(src);
    }
  }

  // ---------------------------------------------------------------- helpers

  /// Always a copy: getBytes may return a view of the image's own buffer.
  static Uint8List _rgb(img.Image i) => Uint8List.fromList(i.getBytes(order: img.ChannelOrder.rgb));

  static img.Image _fromRgb(int w, int h, Uint8List rgb) =>
      img.Image.fromBytes(width: w, height: h, bytes: rgb.buffer, numChannels: 3);

  /// Value at [p] percentile (0..1) of a 256-bin histogram.
  static int _percentile(List<int> hist, int total, double p) {
    final target = total * p;
    var acc = 0;
    for (var v = 0; v < 256; v++) {
      acc += hist[v];
      if (acc >= target) return v;
    }
    return 255;
  }

  static Uint8List _stretchLut(int lo, int hi, {double gamma = 1.0}) {
    final lut = Uint8List(256);
    final range = math.max(1, hi - lo);
    for (var v = 0; v < 256; v++) {
      var t = ((v - lo) / range).clamp(0.0, 1.0);
      if (gamma != 1.0) t = math.pow(t, gamma).toDouble();
      lut[v] = (t * 255).round();
    }
    return lut;
  }

  static img.Image _autoContrast(img.Image src) {
    final rgb = _rgb(src);
    final hist = List<int>.filled(256, 0);
    final n = rgb.length ~/ 3;
    for (var i = 0; i < rgb.length; i += 3) {
      hist[(rgb[i] * 77 + rgb[i + 1] * 150 + rgb[i + 2] * 29) >> 8]++;
    }
    final lut = _stretchLut(_percentile(hist, n, 0.01), _percentile(hist, n, 0.99));
    for (var i = 0; i < rgb.length; i++) {
      rgb[i] = lut[rgb[i]];
    }
    return _fromRgb(src.width, src.height, rgb);
  }

  static img.Image _lighten(img.Image src) {
    final rgb = _rgb(src);
    final lut = _stretchLut(0, 255, gamma: 0.7);
    for (var i = 0; i < rgb.length; i++) {
      rgb[i] = lut[rgb[i]];
    }
    return _fromRgb(src.width, src.height, rgb);
  }

  /// Estimates the paper (background) colour of every pixel: work at low
  /// resolution, remove ink with a max filter, smooth with a box blur, scale
  /// back up. Returns RGB bytes with the same size as [src].
  static Uint8List estimateBackground(img.Image src) {
    const smallEdge = 320;
    final scale = smallEdge / math.max(src.width, src.height);
    final sw = math.max(8, (src.width * math.min(1.0, scale)).round());
    final sh = math.max(8, (src.height * math.min(1.0, scale)).round());
    final small = img.copyResize(src, width: sw, height: sh, interpolation: img.Interpolation.average);
    final s = _rgb(small);
    final radius = math.max(2, (math.max(sw, sh) * 0.02).round());
    final out = Uint8List(s.length);
    for (var c = 0; c < 3; c++) {
      final ch = Uint8List(sw * sh);
      for (var i = 0; i < ch.length; i++) {
        ch[i] = s[i * 3 + c];
      }
      final maxed = _maxFilter(ch, sw, sh, radius);
      final blurred = _boxBlur(maxed, sw, sh, radius * 2);
      for (var i = 0; i < ch.length; i++) {
        out[i * 3 + c] = blurred[i];
      }
    }
    final bg = img.copyResize(_fromRgb(sw, sh, out),
        width: src.width, height: src.height, interpolation: img.Interpolation.linear);
    return _rgb(bg);
  }

  static Uint8List _maxFilter(Uint8List a, int w, int h, int r) {
    final tmp = Uint8List(a.length);
    final out = Uint8List(a.length);
    for (var y = 0; y < h; y++) {
      final row = y * w;
      for (var x = 0; x < w; x++) {
        var m = 0;
        final x0 = math.max(0, x - r), x1 = math.min(w - 1, x + r);
        for (var k = x0; k <= x1; k++) {
          final v = a[row + k];
          if (v > m) m = v;
        }
        tmp[row + x] = m;
      }
    }
    for (var x = 0; x < w; x++) {
      for (var y = 0; y < h; y++) {
        var m = 0;
        final y0 = math.max(0, y - r), y1 = math.min(h - 1, y + r);
        for (var k = y0; k <= y1; k++) {
          final v = tmp[k * w + x];
          if (v > m) m = v;
        }
        out[y * w + x] = m;
      }
    }
    return out;
  }

  static Uint8List _boxBlur(Uint8List a, int w, int h, int r) {
    final tmp = Uint8List(a.length);
    final out = Uint8List(a.length);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        var sum = 0, cnt = 0;
        for (var k = math.max(0, x - r); k <= math.min(w - 1, x + r); k++) {
          sum += a[y * w + k];
          cnt++;
        }
        tmp[y * w + x] = sum ~/ cnt;
      }
    }
    for (var x = 0; x < w; x++) {
      for (var y = 0; y < h; y++) {
        var sum = 0, cnt = 0;
        for (var k = math.max(0, y - r); k <= math.min(h - 1, y + r); k++) {
          sum += tmp[k * w + x];
          cnt++;
        }
        out[y * w + x] = sum ~/ cnt;
      }
    }
    return out;
  }

  /// Divides every pixel by the background: removes shadows/uneven light and
  /// makes paper white while keeping coloured ink (stamps, signatures).
  static Uint8List _divideByBackground(Uint8List rgb, Uint8List bg) {
    final out = Uint8List(rgb.length);
    for (var i = 0; i < rgb.length; i++) {
      final b = bg[i] < 16 ? 16 : bg[i];
      final v = (rgb[i] * 255) ~/ b;
      out[i] = v > 255 ? 255 : v;
    }
    return out;
  }

  static img.Image _magicColor(img.Image src) {
    final rgb = _rgb(src);
    final norm = _divideByBackground(rgb, estimateBackground(src));
    // Deepen ink slightly, keep paper at pure white.
    final lut = _stretchLut(20, 245, gamma: 1.25);
    for (var i = 0; i < norm.length; i++) {
      norm[i] = lut[norm[i]];
    }
    return _fromRgb(src.width, src.height, norm);
  }

  static Uint8List _normalizedLuma(img.Image src) {
    final norm = _divideByBackground(_rgb(src), estimateBackground(src));
    final luma = Uint8List(src.width * src.height);
    for (var i = 0, j = 0; j < luma.length; i += 3, j++) {
      luma[j] = (norm[i] * 77 + norm[i + 1] * 150 + norm[i + 2] * 29) >> 8;
    }
    return luma;
  }

  static img.Image _grayFromLuma(int w, int h, Uint8List luma) {
    final rgb = Uint8List(luma.length * 3);
    for (var j = 0, i = 0; j < luma.length; j++, i += 3) {
      rgb[i] = rgb[i + 1] = rgb[i + 2] = luma[j];
    }
    return _fromRgb(w, h, rgb);
  }

  static img.Image _grayNormalized(img.Image src) {
    final luma = _normalizedLuma(src);
    final lut = _stretchLut(15, 245, gamma: 1.2);
    for (var i = 0; i < luma.length; i++) {
      luma[i] = lut[luma[i]];
    }
    return _grayFromLuma(src.width, src.height, luma);
  }

  /// Otsu threshold of a luma buffer.
  static int otsuThreshold(Uint8List luma) {
    final hist = List<int>.filled(256, 0);
    for (final v in luma) {
      hist[v]++;
    }
    final total = luma.length;
    var sumAll = 0.0;
    for (var i = 0; i < 256; i++) {
      sumAll += i * hist[i];
    }
    var sumB = 0.0, wB = 0, best = 0.0, threshold = 128;
    for (var t = 0; t < 256; t++) {
      wB += hist[t];
      if (wB == 0) continue;
      final wF = total - wB;
      if (wF == 0) break;
      sumB += t * hist[t];
      final mB = sumB / wB, mF = (sumAll - sumB) / wF;
      final between = wB * wF * (mB - mF) * (mB - mF);
      if (between > best) {
        best = between;
        threshold = t;
      }
    }
    return threshold;
  }

  static img.Image _blackWhite(img.Image src) {
    final luma = _normalizedLuma(src);
    // After background division paper is ~255; Otsu can drift high on
    // nearly-blank pages, so clamp the threshold to a sane band.
    final t = otsuThreshold(luma).clamp(120, 215);
    for (var i = 0; i < luma.length; i++) {
      luma[i] = luma[i] > t ? 255 : 0;
    }
    return _grayFromLuma(src.width, src.height, luma);
  }
}
