class SpeechTurnFilter {
  static final RegExp _annotation = RegExp(
    r'[\[\(\{<]([^\]\)\}>]{1,48})[\]\)\}>]',
    caseSensitive: false,
  );
  static final RegExp _usableCharacter = RegExp(r'[A-Za-z0-9\u0600-\u06ff]');
  static final RegExp _punctuationOnly = RegExp(r'^[\s.,!?؟،;:…\-_]+$');

  static const Set<String> _soundLabels = {
    'applause',
    'background noise',
    'blank audio',
    'breathing',
    'coughing',
    'footsteps',
    'laughter',
    'music',
    'noise',
    'silence',
    'sound',
    'static',
    'ضجيج',
    'ضوضاء',
    'صمت',
    'موسيقى',
  };

  static String _normalizeLabel(String value) => value
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'[._-]+'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ');

  /// Removes Whisper-style non-speech annotations and rejects turns that do
  /// not contain a meaningful spoken token. It intentionally does not remove
  /// quoted OCR content or translate the remaining transcript.
  static String? sanitize(String value) {
    var clean = value.trim().replaceAll(RegExp(r'\s+'), ' ');
    // Whisper puts every non-speech sound in brackets ("(knocking)",
    // "[typing]", "(speaking in foreign language)"); on the TECNO these were
    // answered as questions. Spoken words never come bracketed.
    clean = clean.replaceAll(_annotation, ' ');
    clean = clean.trim().replaceAll(RegExp(r'\s+'), ' ');
    final bare = _normalizeLabel(
      clean.replaceAll(RegExp(r'^[\s.,!?؟،;:…]+|[\s.,!?؟،;:…]+$'), ''),
    );
    if (clean.isEmpty ||
        _soundLabels.contains(bare) ||
        _punctuationOnly.hasMatch(clean) ||
        !_usableCharacter.hasMatch(clean)) {
      return null;
    }
    final usefulCharacters = _usableCharacter.allMatches(clean).length;
    if (usefulCharacters < 2 || isRepetitionLoop(clean)) return null;
    return clean;
  }

  /// Whisper stuck in a loop on noise ("عشرة عشرة عشرة ..." 70 times on the
  /// TECNO): one word or short phrase repeated over and over is not a
  /// question. A word said twice or three times ("stop stop") is kept.
  static bool isRepetitionLoop(String text) {
    final words = text
        .toLowerCase()
        .replaceAll(RegExp(r'[.,!?؟،;:…]'), ' ')
        .split(RegExp(r'\s+'))
        .where((word) => word.isNotEmpty)
        .toList();
    if (words.length < 6) return false;
    for (var period = 1; period <= 3; period++) {
      var repeats = 0;
      for (var index = period; index < words.length; index++) {
        if (words[index] == words[index - period]) repeats++;
      }
      if (repeats >= (words.length - period) * 0.8) return true;
    }
    return false;
  }
}
