import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/services/connection_recovery_policy.dart';

void main() {
  test('uses bounded exponential delays for active recovery attempts', () {
    const policy = ConnectionRecoveryPolicy();

    expect(policy.delayForAttempt(1), const Duration(seconds: 1));
    expect(policy.delayForAttempt(2), const Duration(seconds: 2));
    expect(policy.delayForAttempt(3), const Duration(seconds: 4));
    expect(policy.delayForAttempt(4), const Duration(seconds: 8));
    expect(policy.delayForAttempt(5), isNull);
  });

  test('caps delays without extending the attempt budget', () {
    const policy = ConnectionRecoveryPolicy(
      maximumAttempts: 5,
      initialDelay: Duration(seconds: 3),
      maximumDelay: Duration(seconds: 5),
    );

    expect(policy.delayForAttempt(1), const Duration(seconds: 3));
    expect(policy.delayForAttempt(2), const Duration(seconds: 5));
    expect(policy.delayForAttempt(5), const Duration(seconds: 5));
    expect(policy.delayForAttempt(6), isNull);
  });

  test('rejects invalid attempt numbers', () {
    const policy = ConnectionRecoveryPolicy();

    expect(() => policy.delayForAttempt(0), throwsArgumentError);
  });
}
