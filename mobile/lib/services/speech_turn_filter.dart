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
    clean = clean.replaceAllMapped(_annotation, (match) {
      final label = _normalizeLabel(match.group(1) ?? '');
      return _soundLabels.contains(label) ? ' ' : match.group(0)!;
    });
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
    return usefulCharacters >= 2 ? clean : null;
  }
}
