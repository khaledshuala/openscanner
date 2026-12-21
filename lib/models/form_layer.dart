import 'dart:convert';

import 'package:flutter/foundation.dart';

/// Text styles offered for filling forms. System fonts keep the APK small;
/// the handwriting style bundles Caveat (Latin) + Aref Ruqaa (Arabic).
enum FormFont {
  sans('عادي'),
  serif('رسمي'),
  mono('آلة كاتبة'),
  hand('خط اليد');

  const FormFont(this.arLabel);
  final String arLabel;

  static FormFont parse(Object? v) => FormFont.values.firstWhere((f) => f.name == v, orElse: () => FormFont.sans);
}

enum MarkKind {
  check,
  cross,
  dot;

  static MarkKind parse(Object? v) => MarkKind.values.firstWhere((k) => k.name == v, orElse: () => MarkKind.check);
}

enum TextAlignKind {
  start,
  center,
  end;

  static TextAlignKind parse(Object? v) =>
      TextAlignKind.values.firstWhere((k) => k.name == v, orElse: () => TextAlignKind.start);
}

double _unit(Object? v, double fallback, {double min = 0, double max = 1}) =>
    v is num && v.isFinite ? v.toDouble().clamp(min, max) : fallback;
double _r(double v) => double.parse(v.toStringAsFixed(5));

/// Ink colours that look right on paper. Stored as ARGB.
const formColors = <int>[0xFF111111, 0xFF0B2A8C, 0xFF1565C0, 0xFFC62828, 0xFF2E7D32];

/// One item placed on a page. Position is the item's centre, normalised to
/// the rendered page (0..1), so it survives re-rendering and quarter turns.
@immutable
sealed class Annotation {
  const Annotation({required this.id, required this.cx, required this.cy});
  final String id;
  final double cx, cy;

  Annotation moved(double cx, double cy);
  Map<String, Object?> toJson();

  /// Rotates the anchor with the page (clockwise quarter turns).
  Annotation rotated(int quarterTurns) {
    var x = cx, y = cy;
    for (var i = 0; i < ((quarterTurns % 4) + 4) % 4; i++) {
      final nx = 1 - y, ny = x;
      x = nx;
      y = ny;
    }
    return moved(x, y);
  }

  static Annotation fromJson(Object? j) {
    if (j is! Map) throw const FormatException('annotation is not an object');
    final id = j['id'];
    if (id is! String || id.isEmpty) throw const FormatException('annotation id');
    final cx = _unit(j['x'], 0.5), cy = _unit(j['y'], 0.5);
    switch (j['t']) {
      case 'text':
        final text = j['text'];
        if (text is! String) throw const FormatException('text');
        return TextAnnotation(
          id: id,
          cx: cx,
          cy: cy,
          text: text,
          font: FormFont.parse(j['font']),
          size: _unit(j['size'], 0.022, min: 0.006, max: 0.2),
          color: j['color'] is int ? j['color'] as int : formColors.first,
          bold: j['bold'] == true,
          align: TextAlignKind.parse(j['align']),
        );
      case 'mark':
        return MarkAnnotation(
          id: id,
          cx: cx,
          cy: cy,
          kind: MarkKind.parse(j['kind']),
          size: _unit(j['size'], 0.025, min: 0.006, max: 0.2),
          color: j['color'] is int ? j['color'] as int : formColors.first,
        );
      case 'sign':
        final sid = j['sig'];
        if (sid is! String || sid.isEmpty || sid.contains('/') || sid.contains('..')) {
          throw const FormatException('signature id');
        }
        return SignatureAnnotation(
          id: id,
          cx: cx,
          cy: cy,
          signatureId: sid,
          width: _unit(j['w'], 0.25, min: 0.03, max: 1),
          angle: _unit(j['a'], 0, min: -45, max: 45),
        );
      default:
        throw FormatException('unknown annotation type ${j['t']}');
    }
  }
}

class TextAnnotation extends Annotation {
  const TextAnnotation({
    required super.id,
    required super.cx,
    required super.cy,
    required this.text,
    this.font = FormFont.sans,
    this.size = 0.022,
    this.color = 0xFF111111,
    this.bold = false,
    this.align = TextAlignKind.start,
  });

  final String text;
  final FormFont font;

  /// Font size as a fraction of the page width.
  final double size;
  final int color;
  final bool bold;
  final TextAlignKind align;

  TextAnnotation copyWith(
          {String? text, FormFont? font, double? size, int? color, bool? bold, TextAlignKind? align, double? cx, double? cy}) =>
      TextAnnotation(
        id: id,
        cx: cx ?? this.cx,
        cy: cy ?? this.cy,
        text: text ?? this.text,
        font: font ?? this.font,
        size: (size ?? this.size).clamp(0.006, 0.2),
        color: color ?? this.color,
        bold: bold ?? this.bold,
        align: align ?? this.align,
      );

  @override
  TextAnnotation moved(double cx, double cy) => copyWith(cx: cx.clamp(0.0, 1.0), cy: cy.clamp(0.0, 1.0));

  @override
  Map<String, Object?> toJson() => {
        't': 'text',
        'id': id,
        'x': _r(cx),
        'y': _r(cy),
        'text': text,
        'font': font.name,
        'size': _r(size),
        'color': color,
        if (bold) 'bold': true,
        if (align != TextAlignKind.start) 'align': align.name,
      };
}

class MarkAnnotation extends Annotation {
  const MarkAnnotation(
      {required super.id, required super.cx, required super.cy, this.kind = MarkKind.check, this.size = 0.025, this.color = 0xFF111111});
  final MarkKind kind;
  final double size;
  final int color;

  MarkAnnotation copyWith({MarkKind? kind, double? size, int? color, double? cx, double? cy}) => MarkAnnotation(
      id: id,
      cx: cx ?? this.cx,
      cy: cy ?? this.cy,
      kind: kind ?? this.kind,
      size: (size ?? this.size).clamp(0.006, 0.2),
      color: color ?? this.color);

  @override
  MarkAnnotation moved(double cx, double cy) => copyWith(cx: cx.clamp(0.0, 1.0), cy: cy.clamp(0.0, 1.0));

  @override
  Map<String, Object?> toJson() =>
      {'t': 'mark', 'id': id, 'x': _r(cx), 'y': _r(cy), 'kind': kind.name, 'size': _r(size), 'color': color};
}

class SignatureAnnotation extends Annotation {
  const SignatureAnnotation(
      {required super.id, required super.cx, required super.cy, required this.signatureId, this.width = 0.25, this.angle = 0});
  final String signatureId;

  /// Width as a fraction of the page width; height follows the image.
  final double width;

  /// Degrees, −45..45.
  final double angle;

  SignatureAnnotation copyWith({double? width, double? angle, double? cx, double? cy}) => SignatureAnnotation(
      id: id,
      cx: cx ?? this.cx,
      cy: cy ?? this.cy,
      signatureId: signatureId,
      width: (width ?? this.width).clamp(0.03, 1.0),
      angle: (angle ?? this.angle).clamp(-45.0, 45.0));

  @override
  SignatureAnnotation moved(double cx, double cy) => copyWith(cx: cx.clamp(0.0, 1.0), cy: cy.clamp(0.0, 1.0));

  @override
  Map<String, Object?> toJson() =>
      {'t': 'sign', 'id': id, 'x': _r(cx), 'y': _r(cy), 'sig': signatureId, 'w': _r(width), if (angle != 0) 'a': _r(angle)};
}

/// All annotations of a page. Unknown or broken entries are dropped on load
/// (one bad item must not make the whole document unreadable).
@immutable
class FormLayer {
  const FormLayer([this.items = const []]);
  final List<Annotation> items;

  static const empty = FormLayer();
  bool get isEmpty => items.isEmpty;

  List<Object?> toJson() => items.map((a) => a.toJson()).toList();

  static FormLayer fromJson(Object? j) {
    if (j is! List) return empty;
    final out = <Annotation>[];
    for (final e in j) {
      try {
        out.add(Annotation.fromJson(e));
      } on FormatException {
        // skip
      }
    }
    return FormLayer(List.unmodifiable(out));
  }

  FormLayer rotated(int quarterTurns) =>
      quarterTurns % 4 == 0 ? this : FormLayer(List.unmodifiable(items.map((a) => a.rotated(quarterTurns))));

  Set<String> get signatureIds => {for (final a in items) if (a is SignatureAnnotation) a.signatureId};

  /// Stable fingerprint for cache keys.
  String get fingerprint {
    var h = 0x811c9dc5;
    for (final c in jsonEncode(toJson()).codeUnits) {
      h = ((h ^ c) * 0x01000193) & 0xffffffff;
    }
    return h.toRadixString(16);
  }

  @override
  bool operator ==(Object other) => other is FormLayer && jsonEncode(other.toJson()) == jsonEncode(toJson());
  @override
  int get hashCode => jsonEncode(toJson()).hashCode;
}
