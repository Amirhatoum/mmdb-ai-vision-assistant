import 'speech_turn_filter.dart';
import 'voice_command_processor.dart';

class VoiceBargeInPolicy {
  static String _normalize(String value) => value
      .toLowerCase()
      .replaceAll(RegExp(r'[\u0640\u064b-\u065f\u0670]'), '')
      // Arabic punctuation is inside the Arabic block; strip it so an echoed
      // answer ending in "،" or "؟" is still recognised as the assistant's.
      .replaceAll(RegExp(r'[\u060c\u061b\u061f\u066a-\u066d\u06d4]'), ' ')
      .replaceAll(RegExp(r'[^a-z0-9\u0600-\u06ff]+'), ' ')
      .trim()
      .replaceAll(RegExp(r'\s+'), ' ');

  static Set<String> _tokens(String value) =>
      _normalize(value).split(' ').where((item) => item.isNotEmpty).toSet();

  static bool _looksLikeEcho(String transcript, String spokenAnswer) {
    final heard = _normalize(transcript);
    final spoken = _normalize(spokenAnswer);
    if (heard.isEmpty || spoken.isEmpty) return false;
    if (spoken.contains(heard) || heard.contains(spoken)) return true;

    final heardTokens = _tokens(heard);
    final spokenTokens = _tokens(spoken);
    if (heardTokens.isEmpty || spokenTokens.isEmpty) return false;
    final overlap = heardTokens.intersection(spokenTokens).length;
    return overlap / heardTokens.length >= 0.7;
  }

  static bool _looksLikeReplacementQuestion(String transcript) {
    final normalized = _normalize(transcript);
    final words = normalized.split(' ').where((word) => word.isNotEmpty);
    if (words.length >= 3) return true;
    return RegExp(
      r'^(what|where|who|is|are|can|read|describe|find|show|شو|شوفي|ما|ماذا|وين|اين|أين|في|هل|اقرا|اقرأ|وصف|احكي)',
    ).hasMatch(normalized);
  }

  /// Only explicit stop commands or a sufficiently question-like, non-echo
  /// utterance may interrupt an answer. Critical proactive hazard speech does
  /// not use this policy and remains non-interruptible.
  static String? acceptedTranscript({
    required String transcript,
    required String spokenAnswer,
    required String language,
  }) {
    final clean = SpeechTurnFilter.sanitize(transcript);
    if (clean == null) return null;
    // The microphone usually hears the answer too. Look for a stop command in
    // the words that are not part of the answer before rejecting the window
    // as echo; otherwise "I can see a chair ... stop" never interrupted.
    final echo = _looksLikeEcho(clean, spokenAnswer);
    final fullAction = VoiceCommandProcessor.process(
      question: clean,
      language: language,
    ).action;
    if (!echo &&
        (fullAction == VoiceCommandAction.stopSpeaking ||
            fullAction == VoiceCommandAction.stopAssistant)) {
      return clean;
    }
    final spokenTokens = _tokens(spokenAnswer);
    final residual = _normalize(clean)
        .split(' ')
        .where((word) => word.isNotEmpty && !spokenTokens.contains(word))
        .join(' ');
    if (residual.isNotEmpty) {
      final residualAction = VoiceCommandProcessor.process(
        question: residual,
        language: language,
      ).action;
      if (residualAction == VoiceCommandAction.stopSpeaking ||
          residualAction == VoiceCommandAction.stopAssistant) {
        return residual;
      }
    }
    if (echo) return null;
    return _looksLikeReplacementQuestion(clean) ? clean : null;
  }

  /// Used after the microphone detected the user's voice over playback and
  /// playback was already stopped. The captured audio starts slightly before
  /// the trigger, so leading words that belong to the answer are removed;
  /// the remainder is the user's command or new question.
  static String? acceptedAfterSpeech({
    required String transcript,
    required String spokenAnswer,
    required String language,
  }) {
    final clean = SpeechTurnFilter.sanitize(transcript);
    if (clean == null) return null;
    final spokenTokens = _tokens(spokenAnswer);
    final words = clean.split(RegExp(r'\s+'));
    var start = 0;
    while (start < words.length) {
      final normalized = _normalize(words[start]);
      if (normalized.isNotEmpty && !spokenTokens.contains(normalized)) break;
      start++;
    }
    final remainder = SpeechTurnFilter.sanitize(words.sublist(start).join(' '));
    if (remainder == null) {
      // Everything heard was the answer itself: the trigger was echo.
      return null;
    }
    final action = VoiceCommandProcessor.process(
      question: remainder,
      language: language,
    ).action;
    if (action == VoiceCommandAction.stopSpeaking ||
        action == VoiceCommandAction.stopAssistant) {
      return remainder;
    }
    // A stop word said over the end of a sentence still stops.
    final stop = acceptedTranscript(
      transcript: clean,
      spokenAnswer: spokenAnswer,
      language: language,
    );
    if (stop != null) {
      final stopAction = VoiceCommandProcessor.process(
        question: stop,
        language: language,
      ).action;
      if (stopAction == VoiceCommandAction.stopSpeaking ||
          stopAction == VoiceCommandAction.stopAssistant) {
        return stop;
      }
    }
    if (_looksLikeEcho(remainder, spokenAnswer)) return null;
    final wordCount = _normalize(remainder).split(' ').length;
    return wordCount >= 2 || _looksLikeReplacementQuestion(remainder)
        ? remainder
        : null;
  }
}
