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
    final normalized = question.trim().toLowerCase();

    if (_containsAny(normalized, const [
      'start assistant',
      'start the assistant',
      'activate assistant',
      'ابدأ المساعد',
      'شغل المساعد',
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
      'آخر مرة',
      'في السابق',
    ])) {
      return const VoiceCommandResult(VoiceCommandAction.searchMemory);
    }

    if (_containsAny(normalized, const [
      'stop speaking',
      'be quiet',
      'silence',
      'توقف عن الكلام',
      'أوقف الصوت',
      'اصمت',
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
      'النص',
      'اللافتة',
    ])) {
      return const VoiceCommandResult(VoiceCommandAction.readText);
    }

    if (_containsAny(normalized, const [
      'where am i',
      'my location',
      'location',
      'أين أنا',
      'موقعي',
    ])) {
      return const VoiceCommandResult(VoiceCommandAction.getLocation);
    }

    if (_containsAny(normalized, const [
      'stop assistant',
      'stop camera',
      'أوقف المساعد',
      'أوقف الكاميرا',
    ])) {
      return const VoiceCommandResult(VoiceCommandAction.stopAssistant);
    }

    return const VoiceCommandResult(VoiceCommandAction.askVision);
  }

  static bool _containsAny(String value, List<String> candidates) {
    return candidates.any(value.contains);
  }
}
