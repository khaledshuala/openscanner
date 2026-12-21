import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../core/lock.dart';
import 'text_tools.dart';

/// Personal details used to fill forms. Kept only on the phone.
enum ProfileField {
  firstName('الاسم الأول', ['vorname', 'rufname', 'first name', 'given name', 'given names', 'الاسم الاول', 'الاسم الشخصي']),
  lastName('اسم العائلة', ['nachname', 'familienname', 'last name', 'surname', 'family name', 'اسم العائله', 'اللقب', 'الكنيه']),
  birthDate('تاريخ الميلاد', ['geburtsdatum', 'geboren am', 'date of birth', 'birth date', 'birthdate', 'تاريخ الميلاد', 'تاريخ الولاده']),
  birthPlace('مكان الميلاد', ['geburtsort', 'place of birth', 'birthplace', 'مكان الميلاد', 'محل الميلاد']),
  nationality('الجنسية', ['staatsangehoerigkeit', 'nationalitaet', 'nationality', 'citizenship', 'الجنسيه']),
  street('الشارع', ['strasse', 'str', 'street', 'address line', 'الشارع']),
  houseNumber('رقم المنزل', ['hausnummer', 'hausnr', 'nr', 'house number', 'رقم المنزل', 'رقم البيت']),
  postalCode('الرمز البريدي', ['plz', 'postleitzahl', 'postal code', 'postcode', 'zip', 'zip code', 'الرمز البريدي']),
  city('المدينة', ['wohnort', 'ort', 'stadt', 'city', 'town', 'المدينه', 'مكان الاقامه']),
  phone('الهاتف', ['telefon', 'telefonnummer', 'tel', 'handy', 'mobil', 'phone', 'mobile', 'telephone', 'الهاتف', 'رقم الهاتف', 'الجوال']),
  email('البريد الإلكتروني', ['e mail', 'email', 'e mail adresse', 'mail', 'البريد الالكتروني', 'الايميل']),
  iban('IBAN', ['iban']),
  bic('BIC', ['bic', 'swift', 'bic swift']),
  bank('البنك', ['kreditinstitut', 'bank', 'name der bank', 'geldinstitut', 'البنك', 'المصرف']),
  taxId('الرقم الضريبي', ['steuer id', 'steuerliche identifikationsnummer', 'steuer identifikationsnummer', 'identifikationsnummer', 'tax id', 'الرقم الضريبي']),
  socialInsurance('رقم التأمين الاجتماعي', ['rentenversicherungsnummer', 'sozialversicherungsnummer', 'versicherungsnummer', 'social security number', 'رقم التامين']),
  healthInsurer('شركة التأمين الصحي', ['krankenkasse', 'krankenversicherung', 'health insurance', 'التامين الصحي']);

  const ProfileField(this.arLabel, this.labels);
  final String arLabel;

  /// Normalised label phrases (see [normalizeText]) that ask for this field.
  final List<String> labels;
}

@immutable
class Profile {
  const Profile([this.values = const {}]);
  final Map<ProfileField, String> values;

  String? operator [](ProfileField f) {
    final v = values[f]?.trim();
    return v == null || v.isEmpty ? null : v;
  }

  bool get isEmpty => values.values.every((v) => v.trim().isEmpty);

  Profile withValue(ProfileField f, String v) => Profile({...values, f: v.trim()});

  String? get fullName {
    final parts = [this[ProfileField.firstName], this[ProfileField.lastName]].whereType<String>();
    return parts.isEmpty ? null : parts.join(' ');
  }

  String? get streetLine {
    final parts = [this[ProfileField.street], this[ProfileField.houseNumber]].whereType<String>();
    return parts.isEmpty ? null : parts.join(' ');
  }

  String? get cityLine {
    final parts = [this[ProfileField.postalCode], this[ProfileField.city]].whereType<String>();
    return parts.isEmpty ? null : parts.join(' ');
  }

  Map<String, String> toJson() => {for (final e in values.entries) if (e.value.trim().isNotEmpty) e.key.name: e.value.trim()};

  static Profile fromJson(Object? j) {
    if (j is! Map) return const Profile();
    final out = <ProfileField, String>{};
    for (final f in ProfileField.values) {
      final v = j[f.name];
      if (v is String && v.trim().isNotEmpty && v.length < 300) out[f] = v.trim();
    }
    return Profile(out);
  }
}

/// Stores the profile as JSON in the app's private support folder.
class ProfileStore extends ChangeNotifier {
  ProfileStore(Directory root) : _file = File('${root.path}/profile.json');
  final File _file;
  final _lock = AsyncLock();
  Profile _cached = const Profile();
  Profile get current => _cached;

  Future<Profile> load() async {
    try {
      if (await _file.exists()) _cached = Profile.fromJson(jsonDecode(await _file.readAsString()));
    } catch (_) {
      _cached = const Profile();
    }
    return _cached;
  }

  Future<void> save(Profile p) => _lock.run(() async {
        await _file.parent.create(recursive: true);
        final tmp = File('${_file.path}.tmp');
        await tmp.writeAsString(jsonEncode(p.toJson()), flush: true);
        await tmp.rename(_file.path);
        _cached = p;
        notifyListeners();
      });
}

/// A value found in the user's documents, waiting for confirmation.
@immutable
class ProfileSuggestion {
  const ProfileSuggestion(this.field, this.value, this.sources);
  final ProfileField field;
  final String value;

  /// Document titles where the value was seen (most frequent first).
  final List<String> sources;
}

final _ibanRe = RegExp(r'\b[A-Z]{2}\d{2}(?:\s?[A-Z0-9]{4}){3,7}(?:\s?[A-Z0-9]{1,3})?\b');
final _emailRe = RegExp(r'[\w.+-]+@[\w-]+\.[\w.]+');
final _phoneRe = RegExp(r'(?:\+|00)\d[\d\s/-]{7,16}\d|\b0\d{2,5}[\s/-]?\d{3,9}\b');
final _plzCityRe = RegExp(r'\b(\d{5})\s+([A-ZÄÖÜ][a-zäöüß]+(?:[\s-][A-ZÄÖÜ][a-zäöüß]+)?)\b');
final _streetRe = RegExp(
    r'\b([A-ZÄÖÜ][a-zäöüß]+(?:[\s-][A-ZÄÖÜ]?[a-zäöüß]+)*(?:straße|strasse|str\.|weg|allee|platz|ring|gasse|damm|ufer))\s+(\d{1,4}\s?[a-zA-Z]?)\b');
final _dateRe = RegExp(r'\b(\d{1,2})[./-](\d{1,2})[./-](\d{4})\b');
final _taxIdRe = RegExp(r'\b\d{2}\s?\d{3}\s?\d{3}\s?\d{3}\b');

/// Finds likely profile values in OCR text of the user's documents.
/// Only suggestions: the user confirms each one.
List<ProfileSuggestion> suggestProfile(List<SearchDoc> docs) {
  final found = <ProfileField, Map<String, List<String>>>{};
  void add(ProfileField f, String v, String title) {
    v = v.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (v.isEmpty || v.length > 80) return;
    (found.putIfAbsent(f, () => {})[v] ??= []).add(title);
  }

  for (final d in docs) {
    final text = normalizeDigits(d.text);
    for (final m in _ibanRe.allMatches(text)) {
      final iban = m[0]!.replaceAll(' ', '');
      if (isValidIban(iban)) add(ProfileField.iban, formatIban(iban), d.title);
    }
    for (final m in _emailRe.allMatches(text)) {
      add(ProfileField.email, m[0]!.toLowerCase(), d.title);
    }
    for (final m in _plzCityRe.allMatches(text)) {
      add(ProfileField.postalCode, m[1]!, d.title);
      add(ProfileField.city, m[2]!, d.title);
    }
    for (final m in _streetRe.allMatches(text)) {
      add(ProfileField.street, m[1]!, d.title);
      add(ProfileField.houseNumber, m[2]!.replaceAll(' ', ''), d.title);
    }
    // "Label: value" lines.
    for (final line in text.split('\n')) {
      final idx = line.indexOf(':');
      if (idx <= 0 || idx > 40) continue;
      final label = normalizeText(line.substring(0, idx)).replaceAll(RegExp(r'[.\-@]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
      final value = line.substring(idx + 1).trim();
      if (value.isEmpty) continue;
      for (final f in const [
        ProfileField.firstName,
        ProfileField.lastName,
        ProfileField.birthDate,
        ProfileField.birthPlace,
        ProfileField.nationality,
        ProfileField.phone,
        ProfileField.taxId,
        ProfileField.socialInsurance,
        ProfileField.healthInsurer,
        ProfileField.bic,
        ProfileField.bank,
      ]) {
        if (!f.labels.contains(label)) continue;
        final String? v = switch (f) {
          ProfileField.birthDate => _dateRe.firstMatch(value)?[0],
          ProfileField.phone => _phoneRe.firstMatch(value)?[0],
          ProfileField.taxId => _taxIdRe.firstMatch(value)?[0],
          ProfileField.firstName || ProfileField.lastName || ProfileField.birthPlace || ProfileField.nationality =>
            RegExp(r'^[\p{L}][\p{L}\s.\-]{1,40}$', unicode: true).hasMatch(value) ? value : null,
          _ => value.length <= 60 ? value : null,
        };
        if (v != null) add(f, v, d.title);
      }
    }
  }
  final out = <ProfileSuggestion>[];
  for (final f in ProfileField.values) {
    final m = found[f];
    if (m == null) continue;
    final ranked = m.entries.toList()..sort((a, b) => b.value.length.compareTo(a.value.length));
    for (final e in ranked.take(3)) {
      final titles = <String, int>{};
      for (final t in e.value) {
        titles[t] = (titles[t] ?? 0) + 1;
      }
      out.add(ProfileSuggestion(f, e.key, (titles.keys.toList()..sort((a, b) => titles[b]!.compareTo(titles[a]!)))));
    }
  }
  return out;
}

/// ISO 13616 checksum (mod 97).
bool isValidIban(String raw) {
  final s = raw.replaceAll(' ', '').toUpperCase();
  if (!RegExp(r'^[A-Z]{2}\d{2}[A-Z0-9]{10,30}$').hasMatch(s)) return false;
  final r = s.substring(4) + s.substring(0, 4);
  var mod = 0;
  for (final c in r.codeUnits) {
    final v = c >= 65 ? c - 55 : c - 48;
    for (final d in '$v'.codeUnits) {
      mod = (mod * 10 + (d - 48)) % 97;
    }
  }
  return mod == 1;
}

String formatIban(String raw) {
  final s = raw.replaceAll(' ', '').toUpperCase();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && i % 4 == 0) b.write(' ');
    b.write(s[i]);
  }
  return b.toString();
}
