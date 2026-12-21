import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:openscanner/models/scan_document.dart';
import 'package:openscanner/services/page_ops.dart';

double luma(img.Image i, int x, int y) => img.getLuminance(i.getPixel(x, y)).toDouble();

/// White page on a dark table whose top and bottom edges bow downwards (bent page).
img.Image bentPage() {
  final im = img.Image(width: 500, height: 600)..clear(img.ColorRgb8(50, 45, 40));
  for (var x = 60; x <= 440; x++) {
    final t = (x - 60) / 380;
    final bow = (4 * t * (1 - t) * 40).round(); // 40 px bulge in the middle
    for (var y = 60 + bow; y <= 540 + bow; y++) {
      im.setPixelRgb(x, y, 240, 240, 235);
    }
  }
  return im;
}

img.Image textLines() {
  final im = img.Image(width: 600, height: 600)..clear(img.ColorRgb8(255, 255, 255));
  for (var y = 80; y < 540; y += 30) {
    img.fillRect(im, x1: 80, y1: y, x2: 520, y2: y + 8, color: img.ColorRgb8(0, 0, 0));
  }
  return im;
}

void main() {
  test('bent page: edges detected as curved and flattened to pure paper', () {
    final src = bentPage();
    final q = PageOps.detectDocument(src);
    expect(q.isCurved, isTrue, reason: 'top/bottom bulge must be found');
    final out = PageOps.warp(src, q);
    var dark = 0;
    for (var x = 3; x < out.width - 3; x += 4) {
      for (final y in [3, out.height - 4]) {
        if (luma(out, x, y) < 150) dark++;
      }
    }
    expect(dark, 0, reason: 'no table visible along the flattened top/bottom edges');

    final straight = PageOps.warp(src, q.straightened);
    var darkStraight = 0;
    for (var x = 3; x < straight.width - 3; x += 4) {
      if (luma(straight, x, 3) < 150) darkStraight++;
    }
    expect(darkStraight, greaterThan(5), reason: 'a straight crop cannot fix the bend');
  });

  test('curved crop JSON round-trip and backwards compatible list format', () {
    final q = CropQuad.full.withPoint(0, const NPoint(0.1, 0.1)).withMid(0, const NPoint(0.55, 0.12));
    expect(q.isCurved, isTrue);
    final back = CropQuad.fromJson(q.toJson())!;
    expect(back, q);
    final old = CropQuad.fromJson([
      [0.1, 0.1], [0.9, 0.1], [0.9, 0.9], [0.1, 0.9]
    ])!;
    expect(old.isCurved, isFalse);
  });

  test('moving a corner keeps the bend', () {
    final q = CropQuad.full.withMid(0, const NPoint(0.5, 0.1));
    final moved = q.withPoint(0, const NPoint(0.1, 0.0));
    expect(moved.isCurved, isTrue);
    expect(moved.edgeMids[0].y, closeTo(0.1, 1e-6));
  });

  test('skew detection finds the tilt and rotateFine straightens it', () {
    final tilted = PageOps.rotateFine(textLines(), 6);
    final fix = PageOps.detectSkew(tilted);
    expect(fix, closeTo(-6, 0.6));
    expect(PageOps.detectSkew(textLines()).abs(), lessThan(0.6));
  });

  test('straight form page is not "corrected" (regression: false 12-14° tilt)', () {
    // A4-like form: table frame, many short words, a dark clip at the top.
    final im = img.Image(width: 900, height: 1270)..clear(img.ColorRgb8(235, 235, 230));
    img.fillRect(im, x1: 330, y1: 0, x2: 570, y2: 40, color: img.ColorRgb8(20, 20, 20));
    img.drawRect(im, x1: 70, y1: 80, x2: 830, y2: 1150, color: img.ColorRgb8(60, 60, 60), thickness: 3);
    img.drawLine(im, x1: 450, y1: 80, x2: 450, y2: 600, color: img.ColorRgb8(60, 60, 60), thickness: 2);
    final rnd = math.Random(7);
    for (var y = 100; y < 1130; y += 19) {
      var x = 85;
      while (x < 800) {
        final len = 12 + rnd.nextInt(50);
        img.fillRect(im, x1: x, y1: y, x2: math.min(x + len, 815), y2: y + 7, color: img.ColorRgb8(30, 30, 30));
        x += len + 6 + rnd.nextInt(6);
      }
    }
    expect(PageOps.detectSkew(im), 0);
    expect(PageOps.detectSkew(PageOps.rotateFine(im, -9)), closeTo(9, 0.6));
  });

  test('rotateFine keeps size and white corners', () {
    final out = PageOps.rotateFine(textLines(), 10);
    expect(out.width, 600);
    expect(luma(out, 1, 1), greaterThan(250));
    expect(math.max(out.width, out.height), 600);
  });

  test('angle is stored and clamped', () {
    final e = PageEdits.fromJson({'angle': 45});
    expect(e.angle, 20);
    expect(PageEdits.fromJson(const PageEdits(angle: -3.5).toJson()).angle, -3.5);
  });
}
