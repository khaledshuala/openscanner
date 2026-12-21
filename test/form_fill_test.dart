import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:openscanner/core/result.dart';
import 'package:openscanner/models/scan_document.dart';
import 'package:openscanner/services/autofill.dart';
import 'package:openscanner/services/profile.dart';
import 'package:openscanner/services/signature_store.dart';
import 'package:openscanner/services/text_tools.dart';

OcrWord w(String t, double l, double top, double r, [double h = 0.012]) => OcrWord(t, l, top, r, top + h);

const profile = Profile({
  ProfileField.firstName: 'Khaled',
  ProfileField.lastName: 'Ahmed',
  ProfileField.street: 'Musterstraße',
  ProfileField.houseNumber: '5',
  ProfileField.postalCode: '42103',
  ProfileField.city: 'Wuppertal',
  ProfileField.iban: 'DE89 3704 0044 0532 0130 00',
});

AutoFillResult fill(List<OcrWord> words, {String? sig}) {
  var n = 0;
  return autoFill(
      words: words, aspect: 1.414, profile: profile, now: DateTime(2026, 12, 21), signatureId: sig, newId: () => 'a${n++}');
}

void main() {
  group('auto fill', () {
    test('fills composite German labels next to the label', () {
      final r = fill([
        w('Name/Vorname:', 0.05, 0.50, 0.20),
        w('Straße/Hausnr.:', 0.05, 0.53, 0.21),
        w('PLZ/Wohnort:', 0.05, 0.56, 0.19),
        w('Ort/Datum:', 0.52, 0.56, 0.62),
        w('IBAN', 0.05, 0.60, 0.10),
      ]);
      final byLabel = {for (final p in r.proposals) p.labelText: p.annotation as TextAnnotation};
      expect(byLabel['Name/Vorname:']!.text, 'Ahmed, Khaled');
      expect(byLabel['Straße/Hausnr.:']!.text, 'Musterstraße 5');
      expect(byLabel['PLZ/Wohnort:']!.text, '42103 Wuppertal');
      expect(byLabel['Ort/Datum:']!.text, 'Wuppertal, 21.12.2026');
      expect(byLabel['IBAN']!.text, 'DE89 3704 0044 0532 0130 00');
      // Placed right of the label, on the same line, and before the next label.
      final plz = byLabel['PLZ/Wohnort:']!;
      expect(plz.cx, greaterThan(0.19));
      expect(plz.cy, closeTo(0.566, 0.001));
      expect(plz.cx + plz.text.length * plz.size * 0.55, lessThanOrEqualTo(0.52 + 1e-9));
    });

    test('leaves already-filled fields and sentence words alone', () {
      final r = fill([
        w('Ort/Datum:', 0.05, 0.40, 0.15),
        w('Wuppertal,', 0.17, 0.40, 0.30),
        w('03.10.2026', 0.31, 0.40, 0.42),
        // A paragraph line mentioning "Ort" mid-sentence.
        for (final (i, t) in ['Der', 'Ort', 'der', 'Geburt', 'ist', 'anzugeben'].indexed) w(t, 0.05 + i * 0.07, 0.45, 0.11 + i * 0.07),
      ]);
      expect(r.proposals, isEmpty);
    });

    test('signature goes next to Unterschrift only when one is saved', () {
      final words = [w('Unterschrift:', 0.05, 0.70, 0.18)];
      expect(fill(words).proposals, isEmpty);
      expect(fill(words).missing, contains('التوقيع'));
      final p = fill(words, sig: 'sig1').proposals.single.annotation as SignatureAnnotation;
      expect(p.signatureId, 'sig1');
      expect(p.cx, greaterThan(0.18));
    });

    test('Arabic labels put the value on their left (RTL)', () {
      final r = fill([w('الاسم:', 0.80, 0.30, 0.90)]);
      final a = r.proposals.single.annotation as TextAnnotation;
      expect(a.text, 'Khaled Ahmed');
      expect(a.align, TextAlignKind.end);
      expect(a.cx, lessThan(0.80));
    });

    test('unknown profile values are reported, not invented', () {
      final r = fill([w('Geburtsdatum:', 0.05, 0.30, 0.20)]);
      expect(r.proposals, isEmpty);
      expect(r.missing, ['تاريخ الميلاد']);
    });
  });

  group('form layer', () {
    test('round-trips and drops broken items', () {
      const layer = FormLayer([
        TextAnnotation(id: 't', cx: 0.2, cy: 0.3, text: 'Hallo', font: FormFont.hand, bold: true),
        MarkAnnotation(id: 'm', cx: 0.5, cy: 0.5, kind: MarkKind.cross),
        SignatureAnnotation(id: 's', cx: 0.7, cy: 0.8, signatureId: 'abc', width: 0.3, angle: 5),
      ]);
      final back = FormLayer.fromJson([...layer.toJson(), {'t': 'bogus'}, 42, {'t': 'sign', 'id': 'x', 'sig': '../etc'}]);
      expect(back, layer);
      expect(back.signatureIds, {'abc'});
    });

    test('quarter turn moves anchors with the page', () {
      const a = MarkAnnotation(id: 'm', cx: 0.1, cy: 0.2);
      final r = a.rotated(1);
      expect(r.cx, closeTo(0.8, 1e-9));
      expect(r.cy, closeTo(0.1, 1e-9));
      expect(a.rotated(4).cx, 0.1);
    });

    test('page JSON keeps the form and old pages load without one', () {
      const page = ScanPage(id: 'p1', form: FormLayer([MarkAnnotation(id: 'm', cx: 0.5, cy: 0.5)]));
      expect(ScanPage.fromJson(page.toJson()).form.items.length, 1);
      expect(ScanPage.fromJson({'id': 'p2'}).form.isEmpty, isTrue);
    });
  });

  group('profile', () {
    test('IBAN checksum', () {
      expect(isValidIban('DE89370400440532013000'), isTrue);
      expect(isValidIban('DE89370400440532013001'), isFalse);
      expect(formatIban('de89370400440532013000'), 'DE89 3704 0044 0532 0130 00');
    });

    test('suggests values seen in documents, most frequent first', () {
      final docs = [
        const SearchDoc(docId: 'a', pageIndex: 0, title: 'Kontoauszug', text: 'IBAN: DE89 3704 0044 0532 0130 00\nVorname: Khaled'),
        const SearchDoc(docId: 'b', pageIndex: 0, title: 'Mietvertrag', text: 'Musterstraße 5\n42103 Wuppertal\nkhaled@example.com'),
        const SearchDoc(docId: 'c', pageIndex: 0, title: 'Brief', text: '42103 Wuppertal\nIBAN DE00 1234 5678 9012 3456 78'),
      ];
      final s = suggestProfile(docs);
      String? first(ProfileField f) => s.where((x) => x.field == f).firstOrNull?.value;
      expect(first(ProfileField.iban), 'DE89 3704 0044 0532 0130 00'); // invalid IBAN skipped
      expect(s.where((x) => x.field == ProfileField.iban).length, 1);
      expect(first(ProfileField.firstName), 'Khaled');
      expect(first(ProfileField.postalCode), '42103');
      expect(first(ProfileField.city), 'Wuppertal');
      expect(first(ProfileField.street), 'Musterstraße');
      expect(first(ProfileField.houseNumber), '5');
      expect(first(ProfileField.email), 'khaled@example.com');
      expect(s.firstWhere((x) => x.field == ProfileField.city).sources.length, 2);
    });

    test('profile JSON ignores junk', () {
      final p = Profile.fromJson({'firstName': ' Khaled ', 'iban': 5, 'nope': 'x'});
      expect(p[ProfileField.firstName], 'Khaled');
      expect(p[ProfileField.iban], isNull);
    });
  });

  group('signature from photo', () {
    test('paper becomes transparent and the result is trimmed to the ink', () {
      final photo = img.Image(width: 400, height: 300)..clear(img.ColorRgb8(225, 222, 215));
      img.drawLine(photo, x1: 100, y1: 150, x2: 300, y2: 170, color: img.ColorRgb8(20, 30, 120), thickness: 4);
      final png = signatureFromPhoto(img.encodeJpg(photo, quality: 95));
      final out = img.decodePng(png)!;
      expect(out.width, lessThan(260));
      expect(out.height, lessThan(80));
      expect(out.getPixel(0, 0).a, 0);
      expect(pngSize(png), (out.width, out.height));
    });

    test('blank paper is rejected', () {
      final photo = img.Image(width: 200, height: 200)..clear(img.ColorRgb8(230, 230, 230));
      expect(() => signatureFromPhoto(img.encodeJpg(photo)),
          throwsA(isA<AppErrorException>().having((e) => e.error.errorCode, 'code', ErrorCode.signatureInvalid)));
    });
  });
}
