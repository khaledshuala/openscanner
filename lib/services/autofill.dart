import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../models/form_layer.dart';
import 'profile.dart';
import 'text_tools.dart';

/// One word found by OCR, box normalised to the page (0..1).
@immutable
class OcrWord {
  const OcrWord(this.text, this.left, this.top, this.right, this.bottom);
  final String text;
  final double left, top, right, bottom;
  double get cy => (top + bottom) / 2;
  double get height => bottom - top;

  static OcrWord? tryParse(Object? j, double w, double h) {
    if (j is! List || j.length < 5 || j[0] is! String) return null;
    final n = [for (var i = 1; i < 5; i++) j[i] is num ? (j[i] as num).toDouble() : double.nan];
    if (n.any((v) => !v.isFinite) || w <= 0 || h <= 0) return null;
    return OcrWord(j[0] as String, n[0] / w, n[1] / h, n[2] / w, n[3] / h);
  }
}

enum FillKind { text, signature }

/// What a label asks for and how to build the answer.
class FillRule {
  const FillRule(this.label, this.patterns, this.value, {this.kind = FillKind.text});

  /// Arabic display name (translated in the UI).
  final String label;
  final List<List<String>> patterns;
  final String? Function(Profile p, DateTime now) value;
  final FillKind kind;
}

String _date(DateTime d) =>
    '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}.${d.year}';

List<List<String>> _split(List<String> phrases) => [for (final p in phrases) p.split(' ')];

/// Rules, most specific first (composite labels beat single words).
final List<FillRule> fillRules = () {
  final rules = <FillRule>[
    FillRule('الاسم الكامل (العائلة، الأول)', _split(['name vorname', 'nachname vorname', 'familienname vorname', 'surname first name', 'last name first name']),
        (p, _) {
      final l = p[ProfileField.lastName], f = p[ProfileField.firstName];
      return l == null && f == null ? null : [l, f].whereType<String>().join(', ');
    }),
    FillRule('الاسم الكامل', _split(['vorname name', 'vorname nachname', 'vorname und name', 'vor und nachname', 'vor und zuname', 'first name last name', 'full name', 'الاسم الكامل', 'الاسم الثلاثي', 'الاسم', 'name']),
        (p, _) => p.fullName),
    FillRule('العنوان', _split(['strasse hausnr', 'strasse hausnummer', 'strasse nr', 'strasse und hausnummer', 'street and number']),
        (p, _) => p.streetLine),
    FillRule('الرمز البريدي والمدينة', _split(['plz wohnort', 'plz ort', 'postleitzahl ort', 'postleitzahl wohnort', 'plz stadt', 'postal code city', 'zip code city', 'zip city']),
        (p, _) => p.cityLine),
    FillRule('المكان والتاريخ', _split(['ort datum', 'ort und datum', 'place date', 'place and date', 'المكان والتاريخ']),
        (p, now) => [p[ProfileField.city], _date(now)].whereType<String>().join(', ')),
    FillRule('العنوان الكامل', _split(['anschrift', 'adresse', 'wohnanschrift', 'address', 'العنوان']), (p, _) {
      final parts = [p.streetLine, p.cityLine].whereType<String>();
      return parts.isEmpty ? null : parts.join(', ');
    }),
    FillRule('التوقيع', _split(['unterschrift', 'signature', 'sign here', 'التوقيع', 'الامضاء']), (_, _) => '',
        kind: FillKind.signature),
    FillRule('التاريخ', _split(['datum', 'date', 'التاريخ']), (_, now) => _date(now)),
  ];
  for (final f in ProfileField.values) {
    rules.add(FillRule(f.arLabel, _split(f.labels), (p, _) => p[f]));
  }
  // Longest pattern first inside the whole list keeps "plz wohnort" ahead of "plz".
  final flat = <(FillRule, List<String>, int)>[];
  for (final r in rules) {
    for (final pat in r.patterns) {
      flat.add((r, pat, flat.length));
    }
  }
  // Stable: equal lengths keep their order (List.sort is not stable).
  flat.sort((a, b) {
    final c = b.$2.length.compareTo(a.$2.length);
    return c != 0 ? c : a.$3.compareTo(b.$3);
  });
  return [for (final e in flat) FillRule(e.$1.label, [e.$2], e.$1.value, kind: e.$1.kind)];
}();

/// A proposed entry, shown for review before it is kept.
@immutable
class FillProposal {
  const FillProposal({required this.label, required this.annotation, required this.labelText});
  final String label;

  /// The words on the form that asked for it (e.g. "PLZ/Wohnort:").
  final String labelText;
  final Annotation annotation;
}

@immutable
class AutoFillResult {
  const AutoFillResult(this.proposals, this.missing);
  final List<FillProposal> proposals;

  /// Labels found on the form whose value is not in the profile.
  final List<String> missing;
}

/// Words of a label: normalised, punctuation (also . - @) removed.
List<String> labelTokens(String s) =>
    normalizeText(s).replaceAll(RegExp(r'[.\-@]'), ' ').split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();

bool _isArabic(String s) => RegExp('[\u0600-\u06FF]').hasMatch(s);

/// Finds form labels in [words] and proposes values from [profile].
/// [aspect] = page height / page width. Pure and deterministic for tests.
AutoFillResult autoFill({
  required List<OcrWord> words,
  required double aspect,
  required Profile profile,
  required DateTime now,
  String? signatureId,
  double signatureAspect = 0.4,
  required String Function() newId,
}) {
  // 1. Lines: words whose vertical centres are close.
  final sorted = [...words.where((w) => w.text.trim().isNotEmpty && w.height > 0)]..sort((a, b) => a.cy.compareTo(b.cy));
  final lines = <List<OcrWord>>[];
  for (final w in sorted) {
    List<OcrWord>? home;
    for (final l in lines.reversed.take(3)) {
      final ref = l.first;
      if ((w.cy - ref.cy).abs() < math.min(w.height, ref.height) * 0.6) {
        home = l;
        break;
      }
    }
    if (home == null) {
      lines.add([w]);
    } else {
      home.add(w);
    }
  }

  final proposals = <FillProposal>[];
  final missing = <String>[];
  for (final line in lines) {
    line.sort((a, b) => a.left.compareTo(b.left));
    // Sub-tokens keep the index of their word.
    final toks = <(String, int)>[];
    for (var i = 0; i < line.length; i++) {
      for (final t in labelTokens(line[i].text)) {
        if (t.isNotEmpty) toks.add((t, i));
      }
    }
    final usedWords = <int>{};
    final labels = <(FillRule, int, int)>[]; // rule, first word, last word
    var k = 0;
    while (k < toks.length) {
      var matched = false;
      for (final r in fillRules) {
        final pat = r.patterns.first;
        if (k + pat.length > toks.length) continue;
        var ok = true;
        for (var j = 0; j < pat.length; j++) {
          if (toks[k + j].$1 != pat[j]) {
            ok = false;
            break;
          }
        }
        if (!ok) continue;
        final first = toks[k].$2, last = toks[k + pat.length - 1].$2;
        // The label must cover whole words (no "name" inside "Firmenname").
        final startsWord = k == 0 || toks[k - 1].$2 != first;
        final endsWord = k + pat.length == toks.length || toks[k + pat.length].$2 != last;
        if (!startsWord || !endsWord || usedWords.contains(first)) continue;
        if (!_looksLikeLabel(line, last)) continue;
        labels.add((r, first, last));
        for (var i = first; i <= last; i++) {
          usedWords.add(i);
        }
        k += pat.length;
        matched = true;
        break;
      }
      if (!matched) k++;
    }

    for (var li = 0; li < labels.length; li++) {
      final (rule, first, last) = labels[li];
      final lw = line.sublist(first, last + 1);
      final left = lw.first.left, right = lw.last.right;
      final top = lw.map((w) => w.top).reduce(math.min), bottom = lw.map((w) => w.bottom).reduce(math.max);
      final rtl = _isArabic(lw.map((w) => w.text).join());
      // Free room up to the next label (or the page edge).
      final double limit;
      if (rtl) {
        limit = li > 0 ? line[labels[li - 1].$3].right : 0.02;
      } else {
        limit = li + 1 < labels.length ? line[labels[li + 1].$2].left : 0.98;
      }
      // Something already written after the label? Then leave it alone.
      final filled = line.asMap().entries.any((e) {
        if (usedWords.contains(e.key)) return false;
        final w = e.value;
        final inRoom = rtl ? (w.right <= left && w.left >= limit) : (w.left >= right && w.right <= limit);
        return inRoom && RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(w.text);
      });
      if (filled) continue;
      final labelText = lw.map((w) => w.text).join(' ');
      final gap = 0.012;
      final room = rtl ? (left - gap - limit) : (limit - right - gap);
      if (room < 0.04) continue;
      final cy = (top + bottom) / 2;

      if (rule.kind == FillKind.signature) {
        if (signatureId == null) {
          missing.add(rule.label);
          continue;
        }
        final width = math.min(0.28, room);
        final cx = rtl ? left - gap - width / 2 : right + gap + width / 2;
        // Lift it a little: signatures sit on the line, not centred on the label.
        final sigH = width * signatureAspect / aspect;
        proposals.add(FillProposal(
          label: rule.label,
          labelText: labelText,
          annotation: SignatureAnnotation(
              id: newId(), cx: cx, cy: (cy - sigH * 0.15).clamp(0.0, 1.0), signatureId: signatureId, width: width),
        ));
        continue;
      }
      final value = rule.value(profile, now);
      if (value == null || value.trim().isEmpty) {
        missing.add(rule.label);
        continue;
      }
      // Font size ≈ label height, expressed in page-width units.
      var size = ((bottom - top) * aspect * 1.05).clamp(0.012, 0.045);
      final est = value.length * size * 0.55;
      if (est > room) size = math.max(0.009, room / (value.length * 0.55));
      proposals.add(FillProposal(
        label: rule.label,
        labelText: labelText,
        annotation: TextAnnotation(
          id: newId(),
          cx: rtl ? left - gap : right + gap,
          cy: cy,
          text: value,
          size: size,
          color: formColors[1],
          align: rtl ? TextAlignKind.end : TextAlignKind.start,
        ),
      ));
    }
  }
  return AutoFillResult(proposals, missing);
}

/// A label ends with ":" or is followed by empty room (or nothing).
bool _looksLikeLabel(List<OcrWord> line, int last) {
  final w = line[last];
  if (w.text.trimRight().endsWith(':') || w.text.trimRight().endsWith('：')) return true;
  if (last + 1 >= line.length) return true;
  final next = line[last + 1];
  return next.left - w.right > math.max(0.035, w.height * 2.5);
}
