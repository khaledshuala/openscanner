import 'package:flutter_tts/flutter_tts.dart';

import 'text_tools.dart';

/// Reads text aloud with the phone's own TTS engine (works offline when the
/// voice data is installed). Picks the language from the script of the text.
class Speech {
  final _tts = FlutterTts();
  bool speaking = false;

  static String guessLanguage(String text) {
    final arabic = RegExp('[\u0600-\u06FF]').allMatches(text).length;
    final latin = RegExp('[A-Za-z]').allMatches(text).length;
    if (arabic > latin) return 'ar';
    final n = ' ${normalizeText(text)} ';
    final de = RegExp(r' (der|die|das|und|nicht|ist|mit|fuer|ihre|sie|wir|bitte) ').allMatches(n).length;
    final en = RegExp(r' (the|and|is|with|for|your|you|we|please|of) ').allMatches(n).length;
    return de > en ? 'de-DE' : 'en-US';
  }

  Future<void> speak(String text, {void Function()? onDone}) async {
    await stop();
    final lang = guessLanguage(text);
    await _tts.setLanguage(lang == 'ar' ? 'ar' : lang);
    await _tts.setSpeechRate(0.45);
    _tts.setCompletionHandler(() {
      speaking = false;
      onDone?.call();
    });
    speaking = true;
    await _tts.speak(text.length > 3900 ? text.substring(0, 3900) : text);
  }

  Future<void> stop() async {
    speaking = false;
    await _tts.stop();
  }
}
