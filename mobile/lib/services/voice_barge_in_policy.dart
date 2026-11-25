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
    if (clean == null || _looksLikeEcho(clean, spokenAnswer)) return null;
    final action = VoiceCommandProcessor.process(
      question: clean,
      language: language,
    ).action;
    if (action == VoiceCommandAction.stopSpeaking ||
        action == VoiceCommandAction.stopAssistant) {
      return clean;
    }
    return _looksLikeReplacementQuestion(clean) ? clean : null;
  }
}
