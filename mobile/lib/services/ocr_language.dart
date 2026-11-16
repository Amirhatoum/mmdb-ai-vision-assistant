String selectOCRSpeechLanguage(String text, {required String fallback}) {
  var arabicLetters = 0;
  var latinLetters = 0;

  for (final rune in text.runes) {
    if ((rune >= 0x0600 && rune <= 0x06ff) ||
        (rune >= 0x0750 && rune <= 0x077f) ||
        (rune >= 0x08a0 && rune <= 0x08ff) ||
        (rune >= 0xfb50 && rune <= 0xfdff) ||
        (rune >= 0xfe70 && rune <= 0xfeff)) {
      arabicLetters++;
    } else if ((rune >= 0x0041 && rune <= 0x005a) ||
        (rune >= 0x0061 && rune <= 0x007a)) {
      latinLetters++;
    }
  }

  if (arabicLetters > latinLetters) return 'ar';
  if (latinLetters > 0) return 'en';
  return fallback.startsWith('ar') ? 'ar' : 'en';
}
