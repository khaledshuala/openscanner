import 'dart:ui' as ui;

import 'strings_de.dart';
import 'strings_en.dart';

/// Tiny runtime i18n: Arabic source strings are the keys; English and
/// German tables translate them. Missing entries fall back to Arabic.
class Tr {
  Tr._();
  static String lang = 'ar';

  static const supported = ['ar', 'en', 'de'];

  /// Resolves "system" against the phone language.
  static String resolve(String setting) {
    if (supported.contains(setting)) return setting;
    final sys = ui.PlatformDispatcher.instance.locale.languageCode;
    return supported.contains(sys) ? sys : 'ar';
  }

  static bool get isRtl => lang == 'ar';
}

/// Translates [ar] into the current UI language and fills `{name}` placeholders.
String tr(String ar, [Map<String, Object?> args = const {}]) {
  var s = switch (Tr.lang) {
    'en' => stringsEn[ar] ?? ar,
    'de' => stringsDe[ar] ?? ar,
    _ => ar,
  };
  args.forEach((k, v) => s = s.replaceAll('{$k}', '$v'));
  return s;
}
