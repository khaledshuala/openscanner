import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../models/page_edits.dart';

/// Geometry, eraser/inpainting, finger detection and colour adjustments.
/// Pure and isolate-safe; operates on RGB uint8 images.
class PageOps {
  PageOps._();

  // ============================================================ perspective

  /// Homography mapping the unit square (0,0),(1,0),(1,1),(0,1) to [q] (pixel coords).
  static List<double> _squareToQuad(List<math.Point<double>> q) {
    final x0 = q[0].x, y0 = q[0].y, x1 = q[1].x, y1 = q[1].y;
    final x2 = q[2].x, y2 = q[2].y, x3 = q[3].x, y3 = q[3].y;
    final dx1 = x1 - x2, dx2 = x3 - x2, dy1 = y1 - y2, dy2 = y3 - y2;
    final sx = x0 - x1 + x2 - x3, sy = y0 - y1 + y2 - y3;
    double g = 0, h = 0;
    if (sx.abs() > 1e-9 || sy.abs() > 1e-9) {
      final den = dx1 * dy2 - dx2 * dy1;
      g = (sx * dy2 - dx2 * sy) / den;
      h = (dx1 * sy - sx * dy1) / den;
    }
    return [
      x1 - x0 + g * x1, x3 - x0 + h * x3, x0, //
      y1 - y0 + g * y1, y3 - y0 + h * y3, y0,
      g, h, 1,
    ];
  }

  /// Warps the quad [crop] of [src] to a flat rectangle (perspective correction).
  static img.Image warp(img.Image src, CropQuad crop) {
    if (crop.isFull) return src;
    final w = src.width - 1.0, h = src.height - 1.0;
    final q = crop.points.map((p) => math.Point(p.x * w, p.y * h)).toList();
    double d(math.Point<double> a, math.Point<double> b) => a.distanceTo(b);
    final outW = math.max(8, ((d(q[0], q[1]) + d(q[3], q[2])) / 2).round());
    final outH = math.max(8, ((d(q[0], q[3]) + d(q[1], q[2])) / 2).round());
    final m = _squareToQuad(q);
    final s = src.getBytes(order: img.ChannelOrder.rgb);
    final sw = src.width, sh = src.height;
    final out = Uint8List(outW * outH * 3);
    var o = 0;
    for (var y = 0; y < outH; y++) {
      final v = outH == 1 ? 0.0 : y / (outH - 1);
      for (var x = 0; x < outW; x++) {
        final u = outW == 1 ? 0.0 : x / (outW - 1);
        final z = m[6] * u + m[7] * v + m[8];
        var px = (m[0] * u + m[1] * v + m[2]) / z;
        var py = (m[3] * u + m[4] * v + m[5]) / z;
        px = px.clamp(0.0, w);
        py = py.clamp(0.0, h);
        final ix = px.floor(), iy = py.floor();
        final fx = px - ix, fy = py - iy;
        final ix1 = ix + 1 < sw ? ix + 1 : ix, iy1 = iy + 1 < sh ? iy + 1 : iy;
        final a = (iy * sw + ix) * 3, b = (iy * sw + ix1) * 3, c = (iy1 * sw + ix) * 3, e = (iy1 * sw + ix1) * 3;
        for (var k = 0; k < 3; k++) {
          final top = s[a + k] + (s[b + k] - s[a + k]) * fx;
          final bot = s[c + k] + (s[e + k] - s[c + k]) * fx;
          out[o++] = (top + (bot - top) * fy).round();
        }
      }
    }
    return img.Image.fromBytes(width: outW, height: outH, bytes: out.buffer, numChannels: 3);
  }

  /// Finds the page outline (a bright paper on a darker surface).
  /// Returns [CropQuad.full] when nothing convincing is found.
  static CropQuad detectDocument(img.Image src) {
    const edge = 256;
    final scale = edge / math.max(src.width, src.height);
    final w = math.max(8, (src.width * scale).round()), h = math.max(8, (src.height * scale).round());
    final small = img.copyResize(src, width: w, height: h, interpolation: img.Interpolation.average);
    final rgb = small.getBytes(order: img.ChannelOrder.rgb);
    final luma = Uint8List(w * h);
    for (var i = 0; i < luma.length; i++) {
      luma[i] = (rgb[i * 3] * 77 + rgb[i * 3 + 1] * 150 + rgb[i * 3 + 2] * 29) >> 8;
    }
    final t = otsu(luma);
    // Largest bright connected component.
    final label = Int32List(w * h);
    var best = 0, bestLabel = 0, next = 0;
    final stack = <int>[];
    for (var i = 0; i < luma.length; i++) {
      if (luma[i] <= t || label[i] != 0) continue;
      next++;
      var size = 0;
      stack.add(i);
      label[i] = next;
      while (stack.isNotEmpty) {
        final p = stack.removeLast();
        size++;
        final px = p % w, py = p ~/ w;
        for (final n in [if (px > 0) p - 1, if (px < w - 1) p + 1, if (py > 0) p - w, if (py < h - 1) p + w]) {
          if (label[n] == 0 && luma[n] > t) {
            label[n] = next;
            stack.add(n);
          }
        }
      }
      if (size > best) {
        best = size;
        bestLabel = next;
      }
    }
    final frac = best / (w * h);
    if (bestLabel == 0 || frac < 0.15 || frac > 0.97) return CropQuad.full;
    // Corners = extremes of x+y and x-y.
    var tl = 0, br = 0, tr = 0, bl = 0;
    double minS = 1e9, maxS = -1e9, minD = 1e9, maxD = -1e9;
    for (var i = 0; i < label.length; i++) {
      if (label[i] != bestLabel) continue;
      final x = i % w, y = i ~/ w;
      final s = (x + y).toDouble(), d = (x - y).toDouble();
      if (s < minS) { minS = s; tl = i; }
      if (s > maxS) { maxS = s; br = i; }
      if (d > maxD) { maxD = d; tr = i; }
      if (d < minD) { minD = d; bl = i; }
    }
    NPoint np(int i) => NPoint((i % w) / (w - 1), (i ~/ w) / (h - 1));
    final q = CropQuad(np(tl), np(tr), np(br), np(bl));
    return q.isValid ? q : CropQuad.full;
  }

  // =============================================================== erasing

  /// Skin-tone mask (YCbCr rule). Paper, ink and most stamps are not skin.
  static bool isSkin(int r, int g, int b) {
    final y = 0.299 * r + 0.587 * g + 0.114 * b;
    final cb = 128 - 0.168736 * r - 0.331264 * g + 0.5 * b;
    final cr = 128 + 0.5 * r - 0.418688 * g - 0.081312 * b;
    return y > 45 && cr >= 137 && cr <= 180 && cb >= 77 && cb <= 127 && r > g && r > b;
  }

  /// Mask (1 = remove) of skin regions that touch the image border — fingers
  /// and hands holding the page always enter from an edge.
  static Uint8List fingerMask(Uint8List rgb, int w, int h) {
    final skin = Uint8List(w * h);
    for (var i = 0; i < skin.length; i++) {
      if (isSkin(rgb[i * 3], rgb[i * 3 + 1], rgb[i * 3 + 2])) skin[i] = 1;
    }
    final mask = Uint8List(w * h);
    final stack = <int>[];
    final minArea = (w * h * 0.002).ceil();
    void flood(int seed) {
      if (skin[seed] != 1) return;
      final comp = <int>[];
      stack.add(seed);
      skin[seed] = 2;
      while (stack.isNotEmpty) {
        final p = stack.removeLast();
        comp.add(p);
        final px = p % w, py = p ~/ w;
        for (final n in [if (px > 0) p - 1, if (px < w - 1) p + 1, if (py > 0) p - w, if (py < h - 1) p + w]) {
          if (skin[n] == 1) {
            skin[n] = 2;
            stack.add(n);
          }
        }
      }
      if (comp.length >= minArea && comp.length < w * h * 0.5) {
        for (final p in comp) {
          mask[p] = 1;
        }
      }
    }

    for (var x = 0; x < w; x++) {
      flood(x);
      flood((h - 1) * w + x);
    }
    for (var y = 0; y < h; y++) {
      flood(y * w);
      flood(y * w + w - 1);
    }
    return dilate(mask, w, h, math.max(1, (math.max(w, h) * 0.012).round()));
  }

  static Uint8List dilate(Uint8List m, int w, int h, int r) {
    final tmp = Uint8List(m.length), out = Uint8List(m.length);
    for (var y = 0; y < h; y++) {
      var last = -1 << 30;
      for (var x = 0; x < w; x++) {
        if (m[y * w + x] == 1) last = x;
        if (x - last <= r) tmp[y * w + x] = 1;
      }
      last = 1 << 30;
      for (var x = w - 1; x >= 0; x--) {
        if (m[y * w + x] == 1) last = x;
        if (last - x <= r) tmp[y * w + x] = 1;
      }
    }
    for (var x = 0; x < w; x++) {
      var last = -1 << 30;
      for (var y = 0; y < h; y++) {
        if (tmp[y * w + x] == 1) last = y;
        if (y - last <= r) out[y * w + x] = 1;
      }
      last = 1 << 30;
      for (var y = h - 1; y >= 0; y--) {
        if (tmp[y * w + x] == 1) last = y;
        if (last - y <= r) out[y * w + x] = 1;
      }
    }
    return out;
  }

  static void _paintStrokes(Uint8List mask, int w, int h, List<EraseStroke> strokes) {
    final longest = math.max(w, h);
    void disc(double cx, double cy, double r) {
      final x0 = math.max(0, (cx - r).floor()), x1 = math.min(w - 1, (cx + r).ceil());
      final y0 = math.max(0, (cy - r).floor()), y1 = math.min(h - 1, (cy + r).ceil());
      final r2 = r * r;
      for (var y = y0; y <= y1; y++) {
        for (var x = x0; x <= x1; x++) {
          final dx = x - cx, dy = y - cy;
          if (dx * dx + dy * dy <= r2) mask[y * w + x] = 1;
        }
      }
    }

    for (final s in strokes) {
      final r = math.max(1.0, s.radius * longest);
      for (var i = 0; i < s.points.length; i++) {
        final a = s.points[i];
        final b = i + 1 < s.points.length ? s.points[i + 1] : a;
        final ax = a.x * (w - 1), ay = a.y * (h - 1), bx = b.x * (w - 1), by = b.y * (h - 1);
        final steps = math.max(1, (math.sqrt((bx - ax) * (bx - ax) + (by - ay) * (by - ay)) / (r / 2)).ceil());
        for (var k = 0; k <= steps; k++) {
          disc(ax + (bx - ax) * k / steps, ay + (by - ay) * k / steps, r);
        }
      }
    }
  }

  /// Push-pull inpainting: fills masked pixels from their surroundings.
  static Uint8List inpaint(Uint8List rgb, Uint8List mask, int w, int h) {
    // Level 0 as floats with weights.
    final levels = <({Float32List c, Float32List wt, int w, int h})>[];
    var c = Float32List(w * h * 3), wt = Float32List(w * h);
    for (var i = 0; i < w * h; i++) {
      if (mask[i] == 0) {
        wt[i] = 1;
        c[i * 3] = rgb[i * 3].toDouble();
        c[i * 3 + 1] = rgb[i * 3 + 1].toDouble();
        c[i * 3 + 2] = rgb[i * 3 + 2].toDouble();
      }
    }
    levels.add((c: c, wt: wt, w: w, h: h));
    // Pull: downsample (premultiplied by weight).
    while (levels.last.w > 1 || levels.last.h > 1) {
      final p = levels.last;
      final nw = (p.w + 1) ~/ 2, nh = (p.h + 1) ~/ 2;
      final nc = Float32List(nw * nh * 3), nwt = Float32List(nw * nh);
      for (var y = 0; y < p.h; y++) {
        for (var x = 0; x < p.w; x++) {
          final i = y * p.w + x, j = (y ~/ 2) * nw + (x ~/ 2);
          final ww = p.wt[i];
          if (ww == 0) continue;
          nwt[j] += ww;
          nc[j * 3] += p.c[i * 3] * ww;
          nc[j * 3 + 1] += p.c[i * 3 + 1] * ww;
          nc[j * 3 + 2] += p.c[i * 3 + 2] * ww;
        }
      }
      for (var j = 0; j < nwt.length; j++) {
        if (nwt[j] > 0) {
          nc[j * 3] /= nwt[j];
          nc[j * 3 + 1] /= nwt[j];
          nc[j * 3 + 2] /= nwt[j];
          nwt[j] = math.min(1.0, nwt[j]);
        }
      }
      levels.add((c: nc, wt: nwt, w: nw, h: nh));
    }
    // Push: fill holes from the coarser level (bilinear).
    for (var l = levels.length - 2; l >= 0; l--) {
      final f = levels[l], g = levels[l + 1];
      for (var y = 0; y < f.h; y++) {
        for (var x = 0; x < f.w; x++) {
          final i = y * f.w + x;
          final ww = f.wt[i];
          if (ww >= 1) continue;
          final gx = math.min(g.w - 1.0, math.max(0.0, (x - 0.5) / 2)), gy = math.min(g.h - 1.0, math.max(0.0, (y - 0.5) / 2));
          final x0 = gx.floor(), y0 = gy.floor();
          final x1 = math.min(g.w - 1, x0 + 1), y1 = math.min(g.h - 1, y0 + 1);
          final fx = gx - x0, fy = gy - y0;
          for (var k = 0; k < 3; k++) {
            final a = g.c[(y0 * g.w + x0) * 3 + k], b = g.c[(y0 * g.w + x1) * 3 + k];
            final cc = g.c[(y1 * g.w + x0) * 3 + k], d = g.c[(y1 * g.w + x1) * 3 + k];
            final v = (a + (b - a) * fx) + ((cc + (d - cc) * fx) - (a + (b - a) * fx)) * fy;
            f.c[i * 3 + k] = f.c[i * 3 + k] * ww + v * (1 - ww);
          }
          f.wt[i] = 1;
        }
      }
    }
    final out = Uint8List.fromList(rgb);
    final top = levels.first.c;
    for (var i = 0; i < w * h; i++) {
      if (mask[i] == 1) {
        out[i * 3] = top[i * 3].round().clamp(0, 255);
        out[i * 3 + 1] = top[i * 3 + 1].round().clamp(0, 255);
        out[i * 3 + 2] = top[i * 3 + 2].round().clamp(0, 255);
      }
    }
    return out;
  }

  /// Removes painted strokes and (optionally) fingers. Works at reduced
  /// resolution for the mask/fill and composites back at full resolution.
  static img.Image erase(img.Image src, List<EraseStroke> strokes, bool autoFingers) {
    if (strokes.isEmpty && !autoFingers) return src;
    const work = 640;
    final scale = math.min(1.0, work / math.max(src.width, src.height));
    final sw = math.max(4, (src.width * scale).round()), sh = math.max(4, (src.height * scale).round());
    final small = img.copyResize(src, width: sw, height: sh, interpolation: img.Interpolation.average);
    final srgb = small.getBytes(order: img.ChannelOrder.rgb);
    final mask = autoFingers ? fingerMask(srgb, sw, sh) : Uint8List(sw * sh);
    _paintStrokes(mask, sw, sh, strokes);
    if (!mask.contains(1)) return src;
    final filled = inpaint(srgb, mask, sw, sh);
    // Upscale fill + mask, then composite.
    final fillBig = img.copyResize(
      img.Image.fromBytes(width: sw, height: sh, bytes: filled.buffer, numChannels: 3),
      width: src.width, height: src.height, interpolation: img.Interpolation.linear,
    ).getBytes(order: img.ChannelOrder.rgb);
    final mImg = img.Image(width: sw, height: sh, numChannels: 1);
    for (var i = 0; i < mask.length; i++) {
      mImg.setPixelR(i % sw, i ~/ sw, mask[i] * 255);
    }
    final mBig = img.copyResize(mImg, width: src.width, height: src.height, interpolation: img.Interpolation.linear);
    final alpha = mBig.getBytes(order: img.ChannelOrder.red);
    final out = Uint8List.fromList(src.getBytes(order: img.ChannelOrder.rgb));
    for (var i = 0; i < alpha.length; i++) {
      final a = alpha[i];
      if (a == 0) continue;
      for (var k = 0; k < 3; k++) {
        final j = i * 3 + k;
        out[j] = (out[j] * (255 - a) + fillBig[j] * a) ~/ 255;
      }
    }
    return img.Image.fromBytes(width: src.width, height: src.height, bytes: out.buffer, numChannels: 3);
  }

  // ============================================================ adjustments

  static img.Image adjust(img.Image src, Adjustments a) {
    if (a.isNone) return src;
    final rgb = Uint8List.fromList(src.getBytes(order: img.ChannelOrder.rgb));
    // Per-channel tone LUTs (brightness, contrast, shadows, warmth).
    final contrast = a.contrast >= 0 ? 1 + a.contrast / 50 : 1 + a.contrast / 125;
    final bright = a.brightness * 1.1;
    final shadowGamma = a.shadows >= 0 ? 1 / (1 + a.shadows / 80) : 1 + (-a.shadows) / 80;
    final luts = List.generate(3, (_) => Uint8List(256));
    for (var v = 0; v < 256; v++) {
      var t = v / 255.0;
      t = math.pow(t, shadowGamma).toDouble();
      var x = (t * 255 - 128) * contrast + 128 + bright;
      luts[0][v] = (x + a.warmth * 0.35).round().clamp(0, 255);
      luts[1][v] = (x + a.warmth * 0.08).round().clamp(0, 255);
      luts[2][v] = (x - a.warmth * 0.35).round().clamp(0, 255);
    }
    final sat = 1 + a.saturation / 100;
    for (var i = 0; i < rgb.length; i += 3) {
      var r = luts[0][rgb[i]], g = luts[1][rgb[i + 1]], b = luts[2][rgb[i + 2]];
      if (sat != 1) {
        final l = (r * 77 + g * 150 + b * 29) >> 8;
        r = (l + (r - l) * sat).round().clamp(0, 255);
        g = (l + (g - l) * sat).round().clamp(0, 255);
        b = (l + (b - l) * sat).round().clamp(0, 255);
      }
      rgb[i] = r;
      rgb[i + 1] = g;
      rgb[i + 2] = b;
    }
    var out = img.Image.fromBytes(width: src.width, height: src.height, bytes: rgb.buffer, numChannels: 3);
    if (a.sharpness > 0) out = _sharpen(out, a.sharpness / 100 * 1.5);
    return out;
  }

  static img.Image _sharpen(img.Image src, double amount) {
    final w = src.width, h = src.height;
    final s = src.getBytes(order: img.ChannelOrder.rgb);
    final out = Uint8List.fromList(s);
    for (var y = 1; y < h - 1; y++) {
      for (var x = 1; x < w - 1; x++) {
        for (var k = 0; k < 3; k++) {
          final i = (y * w + x) * 3 + k;
          final blur = (s[i - 3] + s[i + 3] + s[i - w * 3] + s[i + w * 3] + s[i] * 4) / 8;
          out[i] = (s[i] + (s[i] - blur) * amount * 2).round().clamp(0, 255);
        }
      }
    }
    return img.Image.fromBytes(width: w, height: h, bytes: out.buffer, numChannels: 3);
  }

  /// Suggests adjustments from the histogram ("auto" button).
  static Adjustments autoAdjust(img.Image src) {
    final small = img.copyResize(src, width: math.min(src.width, 400));
    final rgb = small.getBytes(order: img.ChannelOrder.rgb);
    final hist = List<int>.filled(256, 0);
    var rs = 0, bs = 0;
    final n = rgb.length ~/ 3;
    for (var i = 0; i < rgb.length; i += 3) {
      hist[(rgb[i] * 77 + rgb[i + 1] * 150 + rgb[i + 2] * 29) >> 8]++;
      rs += rgb[i];
      bs += rgb[i + 2];
    }
    int pct(double p) {
      var acc = 0;
      for (var v = 0; v < 256; v++) {
        acc += hist[v];
        if (acc >= n * p) return v;
      }
      return 255;
    }

    final lo = pct(0.02), hi = pct(0.98), mid = pct(0.5);
    final spread = math.max(1, hi - lo);
    final contrast = ((200 / spread - 1) * 50).round().clamp(-20, 60);
    final brightness = ((175 - mid) / 1.6).round().clamp(-40, 50);
    final cast = (rs - bs) / n; // >0 = warm cast
    final warmth = (-cast / 1.5).round().clamp(-40, 40);
    return Adjustments(contrast: contrast, brightness: brightness, warmth: warmth, sharpness: 25, shadows: lo > 40 ? 0 : 20);
  }

  /// Otsu threshold of a luma buffer.
  static int otsu(Uint8List luma) {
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
}
