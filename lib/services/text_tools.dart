/// Pure text utilities for search and the document assistant
/// (Arabic / English / German aware). No I/O, fully unit-testable.
library;

import 'dart:math' as math;

final _arabicDiacritics = RegExp('[\u064B-\u065F\u0670\u0640]'); // harakat, superscript alef, tatweel

/// Normalises text for matching: lower-case, Arabic letter variants unified,
/// diacritics removed, German umlauts/ß folded, punctuation to spaces.
String normalizeText(String s) {
  var t = s.toLowerCase().replaceAll(_arabicDiacritics, '');
  t = t
      .replaceAll(RegExp('[أإآٱ]'), 'ا')
      .replaceAll('ى', 'ي')
      .replaceAll('ة', 'ه')
      .replaceAll('ؤ', 'و')
      .replaceAll('ئ', 'ي')
      .replaceAll('ä', 'ae')
      .replaceAll('ö', 'oe')
      .replaceAll('ü', 'ue')
      .replaceAll('ß', 'ss');
  // Arabic-Indic digits → ASCII.
  const ar = '٠١٢٣٤٥٦٧٨٩', fa = '۰۱۲۳۴۵۶۷۸۹';
  final b = StringBuffer();
  for (final r in t.runes) {
    final c = String.fromCharCode(r);
    final i = ar.indexOf(c), j = fa.indexOf(c);
    b.write(i >= 0 ? '$i' : (j >= 0 ? '$j' : c));
  }
  return b.toString().replaceAll(RegExp(r'[^\p{L}\p{N}@.\-]+', unicode: true), ' ').trim();
}

const _stop = {
  // ar
  'في', 'من', 'الى', 'علي', 'عن', 'هل', 'ما', 'ماذا', 'اين', 'متي', 'كم', 'هو', 'هي', 'ان', 'او', 'و', 'لي',
  'التي', 'الذي', 'هذا', 'هذه', 'ذلك', 'مع', 'كل', 'اريد', 'ابحث', 'جد', 'اعطني', 'عندي', 'لدي', 'مستند', 'ورقه',
  // en
  'the', 'a', 'an', 'of', 'in', 'on', 'for', 'to', 'is', 'are', 'was', 'where', 'what', 'when', 'how', 'my', 'me',
  'find', 'show', 'do', 'i', 'have', 'and', 'or', 'with', 'which', 'document', 'paper', 'much', 'many',
  // de
  'der', 'die', 'das', 'ein', 'eine', 'und', 'oder', 'ist', 'wo', 'wann', 'wie', 'mein', 'meine', 'mit',
  'von', 'im', 'zu', 'fuer', 'den', 'dem', 'des', 'ich', 'habe', 'suche', 'zeig', 'dokument', 'viel',
};

/// Cross-language synonym groups for common document types.
const _groups = [
  ['فاتوره', 'invoice', 'bill', 'rechnung'],
  ['ايصال', 'receipt', 'quittung', 'beleg', 'kassenbon'],
  ['عقد', 'contract', 'vertrag'],
  ['شهاده', 'certificate', 'zeugnis', 'bescheinigung', 'urkunde'],
  ['تامين', 'insurance', 'versicherung'],
  ['ضريبه', 'tax', 'steuer', 'finanzamt'],
  ['راتب', 'salary', 'payslip', 'gehalt', 'lohn', 'gehaltsabrechnung'],
  ['بنك', 'bank', 'konto', 'kontoauszug', 'statement'],
  ['طبي', 'medical', 'doctor', 'arzt', 'aerztlich', 'befund', 'طبيب'],
  ['وصفه', 'prescription', 'rezept'],
  ['موعد', 'appointment', 'termin'],
  ['مبلغ', 'amount', 'total', 'sum', 'betrag', 'summe', 'gesamt', 'المجموع', 'الاجمالي'],
  ['تاريخ', 'date', 'datum'],
  ['كهرباء', 'electricity', 'strom'],
  ['ايجار', 'rent', 'miete'],
  ['جواز', 'passport', 'reisepass', 'pass'],
  ['هويه', 'id', 'ausweis', 'personalausweis'],
  ['اقامه', 'residence', 'aufenthaltstitel', 'aufenthalt'],
  ['رساله', 'letter', 'brief', 'schreiben'],
];

const _months = {
  1: ['يناير', 'كانون الثاني', 'january', 'jan', 'januar'],
  2: ['فبراير', 'شباط', 'february', 'feb', 'februar'],
  3: ['مارس', 'اذار', 'march', 'mar', 'maerz'],
  4: ['ابريل', 'نيسان', 'april', 'apr'],
  5: ['مايو', 'ايار', 'may', 'mai'],
  6: ['يونيو', 'حزيران', 'june', 'jun', 'juni'],
  7: ['يوليو', 'تموز', 'july', 'jul', 'juli'],
  8: ['اغسطس', 'اب', 'august', 'aug'],
  9: ['سبتمبر', 'ايلول', 'september', 'sep', 'sept'],
  10: ['اكتوبر', 'تشرين الاول', 'october', 'oct', 'oktober', 'okt'],
  11: ['نوفمبر', 'تشرين الثاني', 'november', 'nov'],
  12: ['ديسمبر', 'كانون الاول', 'december', 'dec', 'dezember', 'dez'],
};

List<String> tokenize(String s) => normalizeText(s)
    .split(RegExp(r'\s+'))
    .where((w) => w.length > 1 || RegExp(r'\d').hasMatch(w))
    .toList();

/// Strips the Arabic definite article and common prefixes for matching.
String stem(String w) {
  var t = w;
  for (final p in ['وال', 'بال', 'كال', 'فال', 'لل', 'ال']) {
    if (t.startsWith(p) && t.length - p.length >= 2) {
      t = t.substring(p.length);
      break;
    }
  }
  return t;
}

enum QueryIntent { find, amount, date, contact }

class ParsedQuery {
  ParsedQuery(this.terms, this.intent, this.month);

  /// Each entry: alternatives that all count as the same concept.
  final List<Set<String>> terms;
  final QueryIntent intent;
  final int? month;
}

ParsedQuery parseQuery(String q) {
  final n = ' ${normalizeText(q)} ';
  var intent = QueryIntent.find;
  if (RegExp(r' (كم|المبلغ|مبلغ|total|amount|betrag|summe|wieviel|how much|cost|kostet|سعر|price|preis) ').hasMatch(n)) {
    intent = QueryIntent.amount;
  } else if (RegExp(r' (متي|تاريخ|when|date|wann|datum|deadline|frist) ').hasMatch(n)) {
    intent = QueryIntent.date;
  } else if (RegExp(r' (رقم|هاتف|ايميل|بريد|phone|email|telefon|iban|kontakt|contact) ').hasMatch(n)) {
    intent = QueryIntent.contact;
  }
  int? month;
  for (final e in _months.entries) {
    for (final m in e.value) {
      if (n.contains(' ${normalizeText(m)} ')) month = e.key;
    }
  }
  final terms = <Set<String>>[];
  for (final w in tokenize(q)) {
    final s = stem(w);
    if (_stop.contains(w) || _stop.contains(s)) continue;
    if (RegExp(r'^(كم|المبلغ|متي|تاريخ|when|date|wann|datum|amount|total|betrag)$').hasMatch(s)) continue;
    final alts = <String>{s};
    for (final g in _groups) {
      if (g.any((x) => stem(normalizeText(x)) == s)) alts.addAll(g.map((x) => stem(normalizeText(x))));
    }
    if (month != null && _months[month]!.any((m) => normalizeText(m) == w)) continue;
    terms.add(alts);
  }
  return ParsedQuery(terms, intent, month);
}

/// A searchable unit: one page of one document.
class SearchDoc {
  const SearchDoc({required this.docId, required this.pageIndex, required this.title, required this.text});
  final String docId;
  final int pageIndex;
  final String title;
  final String text;
}

class SearchHit {
  SearchHit(this.doc, this.score, this.snippet);
  final SearchDoc doc;
  final double score;
  final String snippet;
}

/// Ranks pages for [query]. Title matches weigh more; all concepts matched
/// beats partial matches; prefix matching tolerates Arabic suffixes.
List<SearchHit> search(String query, List<SearchDoc> docs, {int limit = 20}) {
  final pq = parseQuery(query);
  if (pq.terms.isEmpty && pq.month == null) return [];
  final hits = <SearchHit>[];
  final n = math.max(1, docs.length);
  final tokenCache = <SearchDoc, (List<String>, List<String>)>{};
  (List<String>, List<String>) toks(SearchDoc d) =>
      tokenCache[d] ??= (tokenize(d.title).map(stem).toList(), tokenize(d.text).map(stem).toList());
  bool matches(String tok, Set<String> alts) =>
      alts.any((a) => tok == a || (a.length >= 3 && tok.startsWith(a)) || (tok.length >= 4 && a.startsWith(tok)));

  // document frequency per concept
  final df = <int, int>{};
  for (var i = 0; i < pq.terms.length; i++) {
    df[i] = docs.where((d) {
      final (t, b) = toks(d);
      return t.any((x) => matches(x, pq.terms[i])) || b.any((x) => matches(x, pq.terms[i]));
    }).length;
  }
  for (final d in docs) {
    final (titleT, bodyT) = toks(d);
    var score = 0.0;
    var matched = 0;
    for (var i = 0; i < pq.terms.length; i++) {
      final tf = bodyT.where((x) => matches(x, pq.terms[i])).length;
      final inTitle = titleT.any((x) => matches(x, pq.terms[i]));
      if (tf == 0 && !inTitle) continue;
      matched++;
      final idf = math.log(1 + n / (1 + df[i]!));
      score += idf * ((tf * 2.2) / (tf + 1.2) + (inTitle ? 2.5 : 0));
    }
    if (pq.month != null && extractDates(d.text).any((x) => x.month == pq.month)) {
      score += 1.5;
      matched++;
    }
    final concepts = pq.terms.length + (pq.month != null ? 1 : 0);
    if (matched == 0) continue;
    score *= matched / concepts; // reward covering every concept
    hits.add(SearchHit(d, score, snippetFor(d.text, pq.terms.expand((e) => e).toSet())));
  }
  hits.sort((a, b) => b.score.compareTo(a.score));
  return hits.take(limit).toList();
}

/// The line that best matches [terms] (or the first non-empty line).
String snippetFor(String text, Set<String> terms, {int max = 160}) {
  final lines = text.split(RegExp(r'[\n\r]+')).map((l) => l.trim()).where((l) => l.isNotEmpty).toList();
  if (lines.isEmpty) return '';
  var best = lines.first;
  var bestScore = 0;
  for (final l in lines) {
    final toks = tokenize(l).map(stem);
    final sc = toks.where((t) => terms.any((a) => t == a || (a.length >= 3 && t.startsWith(a)))).length;
    if (sc > bestScore) {
      bestScore = sc;
      best = l;
    }
  }
  return best.length > max ? '${best.substring(0, max)}…' : best;
}

// ------------------------------------------------------------ fact extraction

class FoundDate {
  FoundDate(this.raw, this.year, this.month, this.day);
  final String raw;
  final int year, month, day;
}

List<FoundDate> extractDates(String text) {
  final t = normalizeDigits(text);
  final out = <FoundDate>[];
  bool ok(int y, int m, int d) => y >= 1900 && y <= 2100 && m >= 1 && m <= 12 && d >= 1 && d <= 31;
  for (final m in RegExp(r'\b(\d{1,2})[./-](\d{1,2})[./-](\d{4}|\d{2})\b').allMatches(t)) {
    var y = int.parse(m[3]!);
    if (y < 100) y += 2000;
    final d = int.parse(m[1]!), mo = int.parse(m[2]!);
    if (ok(y, mo, d)) out.add(FoundDate(m[0]!, y, mo, d));
  }
  for (final m in RegExp(r'\b(\d{4})-(\d{1,2})-(\d{1,2})\b').allMatches(t)) {
    final y = int.parse(m[1]!), mo = int.parse(m[2]!), d = int.parse(m[3]!);
    if (ok(y, mo, d)) out.add(FoundDate(m[0]!, y, mo, d));
  }
  // "12. März 2026", "12 March 2026", "12 مارس 2026"
  final lower = normalizeText(t);
  for (final e in _months.entries) {
    for (final name in e.value.where((x) => x.length > 3)) {
      final re = RegExp('\\b(\\d{1,2})\\.? ${RegExp.escape(normalizeText(name))} (\\d{4})\\b');
      for (final m in re.allMatches(lower)) {
        final d = int.parse(m[1]!), y = int.parse(m[2]!);
        if (ok(y, e.key, d)) out.add(FoundDate(m[0]!, y, e.key, d));
      }
    }
  }
  return out;
}

String normalizeDigits(String s) {
  const ar = '٠١٢٣٤٥٦٧٨٩';
  final b = StringBuffer();
  for (final r in s.runes) {
    final c = String.fromCharCode(r);
    final i = ar.indexOf(c);
    b.write(i >= 0 ? '$i' : c);
  }
  return b.toString().replaceAll('٫', ',').replaceAll('٬', '.');
}

/// Money amounts with a currency sign or word nearby.
List<String> extractAmounts(String text) {
  final t = normalizeDigits(text);
  const cur = r'(€|eur|euro|\$|usd|£|chf|د\.ل|دينار|lyd|ريال|درهم|جنيه)';
  final num = r'(\d{1,3}(?:[.,\s]\d{3})*(?:[.,]\d{1,2})?|\d+(?:[.,]\d{1,2})?)';
  final re = RegExp('($cur\\s?$num)|($num\\s?$cur)', caseSensitive: false);
  return re.allMatches(t).map((m) => m[0]!.trim()).toSet().toList();
}

List<String> extractContacts(String text) {
  final t = normalizeDigits(text);
  final out = <String>{};
  out.addAll(RegExp(r'[\w.+-]+@[\w-]+\.[\w.]+').allMatches(t).map((m) => m[0]!));
  out.addAll(RegExp(r'\b[A-Z]{2}\d{2}(?:\s?[A-Z0-9]{4}){3,7}(?:\s?[A-Z0-9]{1,3})?\b').allMatches(t).map((m) => m[0]!));
  out.addAll(RegExp(r'(?:\+|00)\d[\d\s/-]{7,16}\d').allMatches(t).map((m) => m[0]!.trim()));
  return out.toList();
}
