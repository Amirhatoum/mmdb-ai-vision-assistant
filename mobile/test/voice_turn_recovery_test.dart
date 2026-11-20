import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/services/speech_service.dart';
import 'package:mobile/services/voice_turn_recovery.dart';

void main() {
  test('completed questions return to idle listening readiness', () {
    final directive = VoiceTurnRecoveryPolicy.forOutcome(
      VoiceTurnOutcome.completed,
    );

    expect(directive.state, VoiceInteractionState.idle);
    expect(directive.status, contains('Ready'));
    expect(directive.rearmHandsFree, isTrue);
  });

  test('retryable failures rearm but terminal input failures do not', () {
    final retryable = VoiceTurnRecoveryPolicy.forOutcome(
      VoiceTurnOutcome.retryableFailure,
    );
    final terminal = VoiceTurnRecoveryPolicy.forOutcome(
      VoiceTurnOutcome.terminalInputFailure,
    );

    expect(retryable.state, VoiceInteractionState.idle);
    expect(retryable.rearmHandsFree, isTrue);
    expect(terminal.state, VoiceInteractionState.idle);
    expect(terminal.status, contains('typed question'));
    expect(terminal.rearmHandsFree, isFalse);
  });

  test('canceled and interrupted questions are never left busy', () {
    for (final outcome in <VoiceTurnOutcome>[
      VoiceTurnOutcome.canceled,
      VoiceTurnOutcome.interrupted,
    ]) {
      final directive = VoiceTurnRecoveryPolicy.forOutcome(outcome);

      expect(directive.state, VoiceInteractionState.idle);
      expect(directive.rearmHandsFree, isTrue);
    }
  });

  test('speech stop rearms while disabling hands-free does not', () {
    final stopped = VoiceTurnRecoveryPolicy.forOutcome(
      VoiceTurnOutcome.speechStopped,
    );
    final disabled = VoiceTurnRecoveryPolicy.forOutcome(
      VoiceTurnOutcome.handsFreeDisabled,
    );

    expect(stopped.status, 'Speech stopped');
    expect(stopped.rearmHandsFree, isTrue);
    expect(disabled.state, VoiceInteractionState.idle);
    expect(disabled.rearmHandsFree, isFalse);
  });

  test('background interruption stays idle until the app resumes', () {
    final directive = VoiceTurnRecoveryPolicy.forOutcome(
      VoiceTurnOutcome.appBackgrounded,
    );

    expect(directive.state, VoiceInteractionState.idle);
    expect(directive.status, contains('return to the app'));
    expect(directive.rearmHandsFree, isFalse);
  });
}
