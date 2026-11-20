class ConnectionRecoveryPolicy {
  final int maximumAttempts;
  final Duration initialDelay;
  final Duration maximumDelay;

  const ConnectionRecoveryPolicy({
    this.maximumAttempts = 4,
    this.initialDelay = const Duration(seconds: 1),
    this.maximumDelay = const Duration(seconds: 8),
  }) : assert(maximumAttempts > 0);

  Duration? delayForAttempt(int attempt) {
    if (attempt < 1) {
      throw ArgumentError.value(attempt, 'attempt', 'must be at least 1');
    }
    if (attempt > maximumAttempts) return null;

    var delayMilliseconds = initialDelay.inMilliseconds;
    for (var current = 1; current < attempt; current++) {
      delayMilliseconds *= 2;
      if (delayMilliseconds >= maximumDelay.inMilliseconds) {
        return maximumDelay;
      }
    }

    return Duration(
      milliseconds: delayMilliseconds.clamp(0, maximumDelay.inMilliseconds),
    );
  }
}
