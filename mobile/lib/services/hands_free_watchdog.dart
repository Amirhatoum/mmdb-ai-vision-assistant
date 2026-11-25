import 'package:flutter/foundation.dart';

import 'development_config_service.dart';

/// Development-only trace of hands-free voice transitions (logcat tag
/// `MMDB_VOICE`). Contains states only, never transcripts or audio.
void voiceTrace(String event) {
  if (localDevelopmentBuild) debugPrint('MMDB_VOICE $event');
}

enum HandsFreeRepair { none, restartQuestionListening, restartWakeListening }

/// What the camera screen believes and what the microphone owners report.
@immutable
class HandsFreeSnapshot {
  const HandsFreeSnapshot({
    required this.handsFreeEnabled,
    required this.foreground,
    required this.muted,
    required this.cleanupFailed,
    required this.starting,
    required this.stopping,
    required this.assistantActive,
    required this.connectionReady,
    required this.waitingForAnswer,
    required this.speaking,
    required this.rearmPending,
    required this.arming,
    required this.microphoneBusy,
  });

  final bool handsFreeEnabled;
  final bool foreground;
  final bool muted;
  final bool cleanupFailed;
  final bool starting;
  final bool stopping;
  final bool assistantActive;
  final bool connectionReady;

  /// A recognised question is being answered (bounded by request timeouts).
  final bool waitingForAnswer;
  final bool speaking;

  /// A hands-free re-arm timer is already scheduled.
  final bool rearmPending;

  /// A wake or question recogniser is being started.
  final bool arming;

  /// A recorder is capturing or a captured utterance is being transcribed.
  final bool microphoneBusy;
}

/// Detects hands-free listening that silently stopped.
///
/// On the TECNO KF8 an obstacle alert spoken during a question turn stopped
/// the recorder without a callback, leaving the screen in "listening" with no
/// microphone owner; every later re-arm was skipped because the state still
/// said listening, so activation only returned after an unrelated reset
/// (for example changing a setting). The watchdog repairs any such state
/// after it has persisted for [staleTicks] consecutive checks.
class HandsFreeWatchdog {
  HandsFreeWatchdog({this.staleTicks = 3});

  final int staleTicks;
  int _stale = 0;

  int get consecutiveStaleChecks => _stale;

  HandsFreeRepair evaluate(HandsFreeSnapshot s) {
    final expectsMicrophone =
        s.handsFreeEnabled &&
        s.foreground &&
        !s.muted &&
        !s.cleanupFailed &&
        !s.starting &&
        !s.stopping &&
        !s.rearmPending &&
        !s.arming &&
        !s.microphoneBusy &&
        !s.speaking &&
        !s.waitingForAnswer &&
        (!s.assistantActive || s.connectionReady);
    if (!expectsMicrophone) {
      _stale = 0;
      return HandsFreeRepair.none;
    }
    _stale++;
    if (_stale < staleTicks) return HandsFreeRepair.none;
    _stale = 0;
    return s.assistantActive
        ? HandsFreeRepair.restartQuestionListening
        : HandsFreeRepair.restartWakeListening;
  }

  void reset() => _stale = 0;
}
