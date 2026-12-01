import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/services/voice_command_processor.dart';

/// Transcripts from the TECNO log of 2026-11-29 22:42-22:44.
void main() {
  VoiceCommandAction route(String text, [String language = 'en']) =>
      VoiceCommandProcessor.process(question: text, language: language).action;

  test('"where is my location" is the location, not a memory', () {
    expect(route('Where is my location?'), VoiceCommandAction.getLocation);
    expect(route('Where am I?'), VoiceCommandAction.getLocation);
    expect(route('وين أنا؟', 'ar'), VoiceCommandAction.getLocation);
    expect(route('وين صرت؟', 'ar'), VoiceCommandAction.getLocation);
    // Possessions still go to memory.
    expect(route('Where is my wallet?'), VoiceCommandAction.searchMemory);
    expect(route('Where are my keys?'), VoiceCommandAction.searchMemory);
  });

  test('"Off Assistant." stops', () {
    expect(route('Off Assistant.'), VoiceCommandAction.stopAssistant);
    expect(route('Turn off the assistant.'), VoiceCommandAction.stopAssistant);
  });
}
