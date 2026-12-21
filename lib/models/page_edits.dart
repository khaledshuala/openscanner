import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

/// Normalised point (0..1) in image coordinates.
@immutable
class NPoint {
  const NPoint(this.x, this.y);
  final double x, y;

  static double _c(num v) => v.isFinite ? v.toDouble().clamp(0.0, 1.0) : 0.0;
  NPoint clamp() => NPoint(_c(x), _c(y));

  List<double> toJson() => [double.parse(x.toStringAsFixed(5)), double.parse(y.toStringAsFixed(5))];
  static NPoint fromJson(Object? j) {
    if (j is List && j.length == 2 && j[0] is num && j[1] is num) {
      return NPoint(_c(j[0] as num), _c(j[1] as num));
    }
    throw const FormatException('bad point');
  }

  @override
  bool operator ==(Object other) => other is NPoint && other.x == x && other.y == y;
  @override
  int get hashCode => Object.hash(x, y);
}

/// Crop outline: four corners (top-left, top-right, bottom-right, bottom-left)
/// plus optional edge mid-points (top, right, bottom, left). A mid-point
/// that is not on the straight edge bends that edge, which lets a curved
/// (bent) page be flattened.
@immutable
class CropQuad {
  const CropQuad(this.tl, this.tr, this.br, this.bl, [this.mids]);
  final NPoint tl, tr, br, bl;

  /// null = straight edges. Otherwise exactly 4 points: top, right, bottom, left.
  final List<NPoint>? mids;

  static const full = CropQuad(NPoint(0, 0), NPoint(1, 0), NPoint(1, 1), NPoint(0, 1));
  List<NPoint> get points => [tl, tr, br, bl];
  bool get isFull => this == full;

  /// Straight-line mid-points of the four edges.
  List<NPoint> get straightMids => [
        NPoint((tl.x + tr.x) / 2, (tl.y + tr.y) / 2),
        NPoint((tr.x + br.x) / 2, (tr.y + br.y) / 2),
        NPoint((br.x + bl.x) / 2, (br.y + bl.y) / 2),
        NPoint((bl.x + tl.x) / 2, (bl.y + tl.y) / 2),
      ];

  /// Effective mid-points (straight ones when not bent).
  List<NPoint> get edgeMids => mids ?? straightMids;

  bool get isCurved {
    final m = mids;
    if (m == null) return false;
    final s = straightMids;
    for (var i = 0; i < 4; i++) {
      if ((m[i].x - s[i].x).abs() > 0.002 || (m[i].y - s[i].y).abs() > 0.002) return true;
    }
    return false;
  }

  /// Rejects degenerate (collapsed or self-crossing) quads.
  bool get isValid {
    final p = points;
    double cross(NPoint a, NPoint b, NPoint c) => (b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x);
    final signs = [for (var i = 0; i < 4; i++) cross(p[i], p[(i + 1) % 4], p[(i + 2) % 4])];
    final allPos = signs.every((s) => s > 1e-4), allNeg = signs.every((s) => s < -1e-4);
    return (allPos || allNeg) && _area() > 0.01;
  }

  double _area() {
    final p = points;
    var a = 0.0;
    for (var i = 0; i < 4; i++) {
      a += p[i].x * p[(i + 1) % 4].y - p[(i + 1) % 4].x * p[i].y;
    }
    return a.abs() / 2;
  }

  /// Moves corner [i]; bent edges keep their bend relative to the corners.
  CropQuad withPoint(int i, NPoint v) {
    final oldStraight = straightMids;
    final p = [...points]..[i] = v.clamp();
    final moved = CropQuad(p[0], p[1], p[2], p[3]);
    final m = mids;
    if (m == null) return moved;
    final ns = moved.straightMids;
    return moved.withMids([
      for (var k = 0; k < 4; k++)
        NPoint(ns[k].x + m[k].x - oldStraight[k].x, ns[k].y + m[k].y - oldStraight[k].y).clamp(),
    ]);
  }

  CropQuad withMid(int i, NPoint v) {
    final m = [...edgeMids]..[i] = v.clamp();
    return withMids(m);
  }

  CropQuad withMids(List<NPoint>? m) {
    final q = CropQuad(tl, tr, br, bl, m == null ? null : List.unmodifiable(m));
    return q.isCurved ? q : CropQuad(tl, tr, br, bl);
  }

  CropQuad get straightened => CropQuad(tl, tr, br, bl);

  Object toJson() => mids == null
      ? points.map((p) => p.toJson()).toList()
      : {'c': points.map((p) => p.toJson()).toList(), 'm': mids!.map((p) => p.toJson()).toList()};

  static CropQuad? fromJson(Object? j) {
    if (j == null) return null;
    Object? corners = j;
    Object? mids;
    if (j is Map) {
      corners = j['c'];
      mids = j['m'];
    }
    if (corners is! List || corners.length != 4) throw const FormatException('bad crop');
    final p = corners.map(NPoint.fromJson).toList();
    var q = CropQuad(p[0], p[1], p[2], p[3]);
    if (!q.isValid) return null;
    if (mids is List && mids.length == 4) q = q.withMids(mids.map(NPoint.fromJson).toList());
    return q;
  }

  @override
  bool operator ==(Object other) =>
      other is CropQuad && listEquals(other.points, points) && listEquals(other.mids, mids);
  @override
  int get hashCode => Object.hash(Object.hashAll(points), mids == null ? 0 : Object.hashAll(mids!));
}

/// A painted eraser stroke in normalised coordinates of the cropped page.
@immutable
class EraseStroke {
  const EraseStroke(this.points, this.radius);
  final List<NPoint> points;

  /// Brush radius relative to the page's longest edge.
  final double radius;

  Map<String, Object?> toJson() => {'r': double.parse(radius.toStringAsFixed(5)), 'p': points.map((p) => p.toJson()).toList()};
  static EraseStroke fromJson(Object? j) {
    if (j is! Map || j['p'] is! List || j['r'] is! num) throw const FormatException('bad stroke');
    final pts = (j['p'] as List).map(NPoint.fromJson).toList();
    return EraseStroke(List.unmodifiable(pts), (j['r'] as num).toDouble().clamp(0.002, 0.2));
  }
}

/// Manual colour & light adjustments. All values -100..100 (sharpness 0..100).
@immutable
class Adjustments {
  const Adjustments({
    this.brightness = 0,
    this.contrast = 0,
    this.saturation = 0,
    this.warmth = 0,
    this.shadows = 0,
    this.sharpness = 0,
  });

  final int brightness, contrast, saturation, warmth, shadows, sharpness;

  static const none = Adjustments();
  bool get isNone => this == none;

  static int _c(Object? v, int lo, int hi) => v is num ? v.round().clamp(lo, hi) : 0;

  Adjustments copyWith({int? brightness, int? contrast, int? saturation, int? warmth, int? shadows, int? sharpness}) =>
      Adjustments(
        brightness: (brightness ?? this.brightness).clamp(-100, 100),
        contrast: (contrast ?? this.contrast).clamp(-100, 100),
        saturation: (saturation ?? this.saturation).clamp(-100, 100),
        warmth: (warmth ?? this.warmth).clamp(-100, 100),
        shadows: (shadows ?? this.shadows).clamp(-100, 100),
        sharpness: (sharpness ?? this.sharpness).clamp(0, 100),
      );

  Map<String, int> toJson() => {
        'b': brightness,
        'c': contrast,
        's': saturation,
        'w': warmth,
        'sh': shadows,
        'sp': sharpness,
      };

  static Adjustments fromJson(Object? j) {
    if (j is! Map) return none;
    return Adjustments(
      brightness: _c(j['b'], -100, 100),
      contrast: _c(j['c'], -100, 100),
      saturation: _c(j['s'], -100, 100),
      warmth: _c(j['w'], -100, 100),
      shadows: _c(j['sh'], -100, 100),
      sharpness: _c(j['sp'], 0, 100),
    );
  }

  @override
  bool operator ==(Object other) => other is Adjustments && mapEquals(other.toJson(), toJson());
  @override
  int get hashCode => Object.hashAll(toJson().values);
}

/// Everything the renderer needs besides the original pixels.
@immutable
class PageEdits {
  const PageEdits({
    this.crop,
    this.strokes = const [],
    this.autoRemoveFingers = false,
    this.adjust = Adjustments.none,
    this.angle = 0,
  });

  /// Fine rotation (deskew) in degrees, -20..20, applied after cropping.
  final double angle;

  final CropQuad? crop;
  final List<EraseStroke> strokes;
  final bool autoRemoveFingers;
  final Adjustments adjust;

  static const none = PageEdits();

  PageEdits copyWith({
    CropQuad? crop,
    bool clearCrop = false,
    List<EraseStroke>? strokes,
    bool? autoRemoveFingers,
    Adjustments? adjust,
    double? angle,
  }) =>
      PageEdits(
        angle: (angle ?? this.angle).clamp(-20.0, 20.0),
        crop: clearCrop ? null : (crop ?? this.crop),
        strokes: List.unmodifiable(strokes ?? this.strokes),
        autoRemoveFingers: autoRemoveFingers ?? this.autoRemoveFingers,
        adjust: adjust ?? this.adjust,
      );

  Map<String, Object?> toJson() => {
        if (crop != null && !crop!.isFull) 'crop': crop!.toJson(),
        if (strokes.isNotEmpty) 'strokes': strokes.map((s) => s.toJson()).toList(),
        if (autoRemoveFingers) 'fingers': true,
        if (!adjust.isNone) 'adjust': adjust.toJson(),
        if (angle != 0) 'angle': double.parse(angle.toStringAsFixed(2)),
      };

  static PageEdits fromJson(Object? j) {
    if (j is! Map) return none;
    final strokes = j['strokes'];
    return PageEdits(
      crop: CropQuad.fromJson(j['crop']),
      strokes: strokes is List ? List.unmodifiable(strokes.map(EraseStroke.fromJson)) : const [],
      autoRemoveFingers: j['fingers'] == true,
      adjust: Adjustments.fromJson(j['adjust']),
      angle: j['angle'] is num && (j['angle'] as num).isFinite ? (j['angle'] as num).toDouble().clamp(-20.0, 20.0) : 0,
    );
  }

  /// Short stable fingerprint used in render keys.
  String get fingerprint {
    final s = jsonEncode(toJson());
    if (s == '{}') return '0';
    var h = 0xcbf29ce484222325;
    for (final c in utf8.encode(s)) {
      h ^= c;
      h = (h * 0x100000001b3) & 0x7fffffffffffffff;
    }
    return h.toRadixString(36);
  }
}

double distance(NPoint a, NPoint b) => math.sqrt(math.pow(a.x - b.x, 2) + math.pow(a.y - b.y, 2));
