enum VoiceCommandAction {
  startAssistant,
  askVision,
  searchMemory,
  readText,
  getLocation,
  repeatLastAnswer,
  stopSpeaking,
  stopAssistant,
}

class VoiceCommandResult {
  final VoiceCommandAction action;

  const VoiceCommandResult(this.action);
}

class VoiceCommandProcessor {
  static VoiceCommandResult process({
    required String question,
    required String language,
  }) {
    final normalized = _normalize(question);

    if (_containsAny(normalized, const [
      'start assistant',
      'start the assistant',
      'activate assistant',
      'ابدأ المساعد',
      'شغل المساعد',
      'بلش المساعد',
      'افتح المساعد',
    ])) {
      return const VoiceCommandResult(VoiceCommandAction.startAssistant);
    }

    if (_containsAny(normalized, const [
      'what did i see',
      'what did we see',
      'where did i last see',
      'what was there earlier',
      'earlier observation',
      'ماذا رأيت',
      'أين رأيت',
      'وين شفت',
      'شو شفت',
      'آخر مرة',
      'مبارح',
      'في السابق',
    ])) {
      return const VoiceCommandResult(VoiceCommandAction.searchMemory);
    }

    if (_containsAny(normalized, const [
      'stop speaking',
      'quiet',
      'be quiet',
      'silence',
      'توقف عن الكلام',
      'وقف الحكي',
      'أوقف الصوت',
      'اصمت',
      'اسكت',
    ])) {
      return const VoiceCommandResult(VoiceCommandAction.stopSpeaking);
    }

    if (_containsAny(normalized, const [
      'repeat',
      'say that again',
      'explain that again',
      'what did you say',
      'أعد',
      'كرر',
      'قل ذلك مجدداً',
      'اشرح ذلك مرة أخرى',
    ])) {
      return const VoiceCommandResult(VoiceCommandAction.repeatLastAnswer);
    }

    if (_containsAny(normalized, const [
      'read',
      'text',
      'sign',
      'اقرأ',
      'اقرالي',
      'النص',
      'هالنص',
      'اللافتة',
    ])) {
      return const VoiceCommandResult(VoiceCommandAction.readText);
    }

    if (_containsAny(normalized, const [
      'where am i',
      'my location',
      'location',
      'أين أنا',
      'وين انا',
      'موقعي',
    ])) {
      return const VoiceCommandResult(VoiceCommandAction.getLocation);
    }

    if (_containsAny(normalized, const [
      'stop assistant',
      'stop camera',
      'أوقف المساعد',
      'وقف المساعد',
      'سكر المساعد',
      'طفي المساعد',
      'أوقف الكاميرا',
    ])) {
      return const VoiceCommandResult(VoiceCommandAction.stopAssistant);
    }

    return const VoiceCommandResult(VoiceCommandAction.askVision);
  }

  static bool _containsAny(String value, List<String> candidates) {
    final padded = ' $value ';
    return candidates.any(
      (candidate) => padded.contains(' ${_normalize(candidate)} '),
    );
  }

  static String _normalize(String value) => value
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'[\u0640\u064b-\u065f\u0670]'), '')
      .replaceAll(RegExp('[أإآٱ]'), 'ا')
      .replaceAll('ى', 'ي')
      .replaceAll('ؤ', 'و')
      .replaceAll('ئ', 'ي')
      .replaceAll(RegExp(r'[^a-z0-9\u0600-\u06ff]+'), ' ')
      .trim()
      .replaceAll(RegExp(r'\s+'), ' ');
}
