import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/screens/camera_screen.dart';

String label({
  bool assistantActive = false,
  bool voiceListening = false,
  bool wakeArmed = false,
  bool handsFreeEnabled = true,
  bool appInForeground = true,
  bool speechMuted = false,
}) => microphoneStatusLabel(
  assistantActive: assistantActive,
  voiceListening: voiceListening,
  wakeArmed: wakeArmed,
  handsFreeEnabled: handsFreeEnabled,
  appInForeground: appInForeground,
  speechMuted: speechMuted,
);

void main() {
  test('idle wake listening is never announced as an idle microphone', () {
    expect(label(wakeArmed: true), 'Microphone listening for Start Assistant');
  });

  test('wake label clears when hands-free cannot be recording', () {
    expect(label(wakeArmed: false), 'Microphone idle');
    expect(label(wakeArmed: true, handsFreeEnabled: false), 'Microphone idle');
    expect(label(wakeArmed: true, appInForeground: false), 'Microphone idle');
    expect(label(wakeArmed: true, speechMuted: true), 'Microphone idle');
  });

  test('active sessions keep the existing question-listening states', () {
    expect(
      label(assistantActive: true, voiceListening: true, wakeArmed: true),
      'Microphone listening',
    );
    expect(
      label(assistantActive: true, voiceListening: false, wakeArmed: true),
      'Microphone idle',
    );
  });
}
