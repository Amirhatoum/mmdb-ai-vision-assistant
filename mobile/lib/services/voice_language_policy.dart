class VoiceLanguagePolicy {
  static const supportedPreferences = {'auto', 'ar', 'en'};

  static String normalizePreference(String value) {
    final normalized = value.trim().toLowerCase();
    if (normalized == 'auto') return 'auto';
    return normalized.startsWith('ar') ? 'ar' : 'en';
  }

  static bool containsArabic(String value) =>
      RegExp(r'[\u0600-\u06ff]').hasMatch(value);

  static bool containsLatin(String value) =>
      RegExp(r'[A-Za-z]').hasMatch(value);

  /// Chooses the language for the current answer. A forced preference remains
  /// authoritative. Automatic mode follows the latest user utterance, and an
  /// Arabic sentence containing an English product/object name stays Arabic.
  static String responseLanguage({
    required String preference,
    required String utterance,
    String fallback = 'en',
  }) {
    final normalized = normalizePreference(preference);
    if (normalized != 'auto') return normalized;
    if (containsArabic(utterance)) return 'ar';
    if (containsLatin(utterance)) return 'en';
    return fallback.startsWith('ar') ? 'ar' : 'en';
  }
}
