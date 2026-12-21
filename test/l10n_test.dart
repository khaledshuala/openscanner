import 'package:flutter_test/flutter_test.dart';
import 'package:openscanner/l10n/strings_de.dart';
import 'package:openscanner/l10n/strings_en.dart';
import 'package:openscanner/l10n/tr.dart';

List<String> _ph(String s) =>
    RegExp(r'\{\w+\}').allMatches(s).map((m) => m[0]!).toList()..sort();

void main() {
  test('en and de cover the same keys', () {
    expect(stringsEn.keys.toSet(), stringsDe.keys.toSet());
    expect(stringsEn.length, greaterThan(200));
  });

  test('placeholders survive translation', () {
    for (final k in stringsEn.keys) {
      expect(_ph(stringsEn[k]!), _ph(k), reason: k);
      expect(_ph(stringsDe[k]!), _ph(k), reason: k);
    }
  });

  test('tr switches language and fills placeholders', () {
    final old = Tr.lang;
    Tr.lang = 'en';
    expect(tr('صفحة {a} من {b}', {'a': 2, 'b': 5}), 'Page 2 of 5');
    Tr.lang = 'de';
    expect(tr('صفحة {a} من {b}', {'a': 2, 'b': 5}), 'Seite 2 von 5');
    Tr.lang = 'ar';
    expect(tr('صفحة {a} من {b}', {'a': 2, 'b': 5}), 'صفحة 2 من 5');
    Tr.lang = old;
  });
}
