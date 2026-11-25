/// Bounds automatic hands-free re-arming after consecutive transient voice
/// input failures.
///
/// Transient failures (no speech, recognizer busy, Android `error_client`,
/// network hiccups) normally re-arm listening. A recognizer that keeps
/// failing must not re-arm forever, because each active-session failure can
/// also speak guidance. Any recognized speech or explicit user action resets
/// the budget.
class VoiceRetryBudget {
  VoiceRetryBudget({this.maximumConsecutiveFailures = 6})
    : assert(maximumConsecutiveFailures > 0);

  final int maximumConsecutiveFailures;
  int _consecutiveFailures = 0;

  int get consecutiveFailures => _consecutiveFailures;

  /// Records one failure and returns whether listening may re-arm.
  /// Non-retryable failures never re-arm and leave the count unchanged.
  bool allowRetry({required bool retryable}) {
    if (!retryable) return false;
    _consecutiveFailures++;
    return _consecutiveFailures <= maximumConsecutiveFailures;
  }

  void reset() => _consecutiveFailures = 0;
}
