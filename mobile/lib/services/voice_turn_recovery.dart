import 'speech_service.dart';

enum VoiceTurnOutcome {
  completed,
  retryableFailure,
  terminalInputFailure,
  canceled,
  interrupted,
  appBackgrounded,
  speechStopped,
  handsFreeDisabled,
}

class VoiceTurnRecoveryDirective {
  final VoiceInteractionState state;
  final String status;
  final bool rearmHandsFree;

  const VoiceTurnRecoveryDirective({
    required this.state,
    required this.status,
    required this.rearmHandsFree,
  });
}

class VoiceTurnRecoveryPolicy {
  const VoiceTurnRecoveryPolicy._();

  static VoiceTurnRecoveryDirective forOutcome(VoiceTurnOutcome outcome) {
    return switch (outcome) {
      VoiceTurnOutcome.completed => const VoiceTurnRecoveryDirective(
        state: VoiceInteractionState.idle,
        status: 'Ready for a spoken or typed question',
        rearmHandsFree: true,
      ),
      VoiceTurnOutcome.retryableFailure => const VoiceTurnRecoveryDirective(
        state: VoiceInteractionState.idle,
        status: 'Ready for a spoken or typed question',
        rearmHandsFree: true,
      ),
      VoiceTurnOutcome.terminalInputFailure => const VoiceTurnRecoveryDirective(
        state: VoiceInteractionState.idle,
        status: 'Voice input unavailable — use the typed question',
        rearmHandsFree: false,
      ),
      VoiceTurnOutcome.canceled => const VoiceTurnRecoveryDirective(
        state: VoiceInteractionState.idle,
        status: 'Listening canceled',
        rearmHandsFree: true,
      ),
      VoiceTurnOutcome.interrupted => const VoiceTurnRecoveryDirective(
        state: VoiceInteractionState.idle,
        status: 'Question interrupted — ready to try again',
        rearmHandsFree: true,
      ),
      VoiceTurnOutcome.appBackgrounded => const VoiceTurnRecoveryDirective(
        state: VoiceInteractionState.idle,
        status: 'Paused — return to the app to continue',
        rearmHandsFree: false,
      ),
      VoiceTurnOutcome.speechStopped => const VoiceTurnRecoveryDirective(
        state: VoiceInteractionState.idle,
        status: 'Speech stopped',
        rearmHandsFree: true,
      ),
      VoiceTurnOutcome.handsFreeDisabled => const VoiceTurnRecoveryDirective(
        state: VoiceInteractionState.idle,
        status: 'Hands-free foreground listening is off',
        rearmHandsFree: false,
      ),
    };
  }
}
