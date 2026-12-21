import 'package:flutter_test/flutter_test.dart';
import 'package:openscanner/services/text_tools.dart';

void main() {
  test('normalizeText unifies Arabic variants, digits and umlauts', () {
    expect(normalizeText('الفاتورةُ أحمد إلى ٢٠٢٦'), 'الفاتوره احمد الي 2026');
    expect(normalizeText('Größe Prüfung'), 'groesse pruefung');
  });

  final docs = [
    const SearchDoc(docId: 'a', pageIndex: 0, title: 'مستند 1', text: 'Stadtwerke\nStrom Rechnung März 2026\nGesamtbetrag 84,20 €\nDatum: 12.03.2026'),
    const SearchDoc(docId: 'b', pageIndex: 0, title: 'عقد الإيجار', text: 'Mietvertrag zwischen ... Miete 650 EUR monatlich'),
    const SearchDoc(docId: 'c', pageIndex: 0, title: 'Arztbrief', text: 'Befund: alles in Ordnung. Termin am 02.04.2026'),
    const SearchDoc(docId: 'd', pageIndex: 0, title: 'شهادة', text: 'شهادة تخرج من جامعة طرابلس بتاريخ 2019-07-01'),
  ];

  test('Arabic question finds a German invoice via synonyms', () {
    final hits = search('أين فاتورة الكهرباء؟', docs);
    expect(hits.first.doc.docId, 'a');
    expect(hits.first.snippet, contains('Rechnung'));
  });

  test('English and German queries work too', () {
    expect(search('rent contract', docs).first.doc.docId, 'b');
    expect(search('Termin beim Arzt', docs).first.doc.docId, 'c');
    expect(search('الشهادة', docs).first.doc.docId, 'd');
  });

  test('month in the question boosts documents with dates in that month', () {
    final hits = search('invoice march', docs);
    expect(hits.first.doc.docId, 'a');
  });

  test('query intent detection', () {
    expect(parseQuery('كم مبلغ الفاتورة').intent, QueryIntent.amount);
    expect(parseQuery('wann ist der Termin').intent, QueryIntent.date);
    expect(parseQuery('iban der bank').intent, QueryIntent.contact);
    expect(parseQuery('فاتورة').intent, QueryIntent.find);
  });

  test('fact extraction: dates, amounts, contacts', () {
    final d = extractDates('Datum: 12.03.2026, due 2026-04-01, ١٥/٠٥/٢٠٢٦, 3. März 2026');
    expect(d.map((x) => '${x.year}-${x.month}-${x.day}'),
        containsAll(['2026-3-12', '2026-4-1', '2026-5-15', '2026-3-3']));
    expect(extractAmounts('Gesamtbetrag 84,20 € und 1.250,00 EUR sowie 30 دينار'),
        containsAll(['84,20 €', '1.250,00 EUR', '30 دينار']));
    final c = extractContacts('Mail: info@stadtwerke.de IBAN DE89 3704 0044 0532 0130 00 Tel +49 421 123456');
    expect(c, contains('info@stadtwerke.de'));
    expect(c.any((x) => x.startsWith('DE89')), isTrue);
    expect(c.any((x) => x.startsWith('+49')), isTrue);
  });

  test('empty or stop-word-only query returns nothing', () {
    expect(search('', docs), isEmpty);
    expect(search('where is the', docs), isEmpty);
  });
}
