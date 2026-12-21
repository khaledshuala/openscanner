import 'package:flutter/foundation.dart';

import 'page_edits.dart';

export 'page_edits.dart';

/// Image filters available for a page.
enum PageFilter {
  original('الأصلية'),
  auto('تحسين تلقائي'),
  magic('ألوان سحرية'),
  gray('رمادي'),
  bw('أبيض وأسود'),
  lighten('تفتيح');

  const PageFilter(this.label);
  final String label;

  static PageFilter parse(Object? raw) {
    for (final f in values) {
      if (f.name == raw) return f;
    }
    return PageFilter.original;
  }
}

@immutable
class ScanPage {
  const ScanPage({
    required this.id,
    this.filter = PageFilter.original,
    this.rotation = 0,
    this.renderKey,
    this.edits = PageEdits.none,
  });

  /// Crop, eraser strokes, auto finger removal, colour adjustments.
  final PageEdits edits;

  final String id;
  final PageFilter filter;

  /// Clockwise quarter turns, always 0..3.
  final int rotation;

  /// Key of the currently rendered output; null = needs render.
  final String? renderKey;

  String get wantedKey => '${filter.name}_${rotation}_${edits.fingerprint}';
  bool get isRenderFresh => renderKey == wantedKey;

  ScanPage copyWith({PageFilter? filter, int? rotation, PageEdits? edits, String? renderKey, bool clearRender = false}) =>
      ScanPage(
        id: id,
        edits: edits ?? this.edits,
        filter: filter ?? this.filter,
        rotation: ((rotation ?? this.rotation) % 4 + 4) % 4,
        renderKey: clearRender ? null : (renderKey ?? this.renderKey),
      );

  Map<String, Object?> toJson() => {
        'id': id,
        'filter': filter.name,
        'rotation': rotation,
        'renderKey': renderKey,
        'edits': edits.toJson(),
      };

  static ScanPage fromJson(Object? json) {
    if (json is! Map) throw const FormatException('page is not an object');
    final id = json['id'];
    if (id is! String || id.isEmpty || id.contains('/') || id.contains('..')) {
      throw FormatException('invalid page id: $id');
    }
    final rot = json['rotation'];
    final key = json['renderKey'];
    return ScanPage(
      id: id,
      filter: PageFilter.parse(json['filter']),
      rotation: rot is int ? ((rot % 4) + 4) % 4 : 0,
      renderKey: key is String ? key : null,
      edits: PageEdits.fromJson(json['edits']),
    );
  }
}

@immutable
class ScanDocument {
  const ScanDocument({
    required this.id,
    required this.title,
    required this.createdAt,
    required this.updatedAt,
    required this.pages,
  });

  /// v1 → v2: pages gained `edits` (read transparently, written as v2).
  static const schemaVersion = 2;
  static const maxTitleLength = 120;

  final String id;
  final String title;
  final DateTime createdAt;
  final DateTime updatedAt;
  final List<ScanPage> pages;

  static String normalizeTitle(String raw, {String fallback = 'مستند'}) {
    final t = raw.replaceAll(RegExp(r'[\r\n\t]'), ' ').trim();
    if (t.isEmpty) return fallback;
    return t.length > maxTitleLength ? t.substring(0, maxTitleLength) : t;
  }

  ScanDocument copyWith({String? title, List<ScanPage>? pages, DateTime? updatedAt}) => ScanDocument(
        id: id,
        title: title == null ? this.title : normalizeTitle(title, fallback: this.title),
        createdAt: createdAt,
        updatedAt: updatedAt ?? DateTime.now(),
        pages: List.unmodifiable(pages ?? this.pages),
      );

  Map<String, Object?> toJson() => {
        'schemaVersion': schemaVersion,
        'id': id,
        'title': title,
        'createdAt': createdAt.toUtc().toIso8601String(),
        'updatedAt': updatedAt.toUtc().toIso8601String(),
        'pages': pages.map((p) => p.toJson()).toList(),
      };

  static ScanDocument fromJson(Object? json) {
    if (json is! Map) throw const FormatException('document is not an object');
    final version = json['schemaVersion'];
    if (version is! int || version > schemaVersion) {
      throw FormatException('unsupported schemaVersion: $version');
    }
    final id = json['id'];
    if (id is! String || id.isEmpty || id.contains('/') || id.contains('..')) {
      throw FormatException('invalid document id: $id');
    }
    final pages = json['pages'];
    if (pages is! List) throw const FormatException('pages is not a list');
    DateTime parseDate(Object? v) =>
        (v is String ? DateTime.tryParse(v) : null)?.toLocal() ?? DateTime.now();
    return ScanDocument(
      id: id,
      title: normalizeTitle(json['title'] is String ? json['title'] as String : ''),
      createdAt: parseDate(json['createdAt']),
      updatedAt: parseDate(json['updatedAt']),
      pages: List.unmodifiable(pages.map(ScanPage.fromJson)),
    );
  }
}

/// Makes a string safe for use as a file name on any OS (keeps Arabic).
String safeFileName(String raw, {String fallback = 'document'}) {
  var s = raw.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), '_').trim();
  s = s.replaceAll(RegExp(r'\s+'), ' ').replaceAll(RegExp(r'^\.+'), '');
  if (s.isEmpty) s = fallback;
  return s.length > 80 ? s.substring(0, 80).trim() : s;
}
