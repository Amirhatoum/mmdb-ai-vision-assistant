import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/services/voice_retry_budget.dart';

void main() {
  test('allows a bounded run of consecutive transient failures', () {
    final budget = VoiceRetryBudget(maximumConsecutiveFailures: 3);
    expect(budget.allowRetry(retryable: true), isTrue);
    expect(budget.allowRetry(retryable: true), isTrue);
    expect(budget.allowRetry(retryable: true), isTrue);
    expect(budget.allowRetry(retryable: true), isFalse);
    expect(budget.allowRetry(retryable: true), isFalse);
  });

  test('recognized speech or user action restores the budget', () {
    final budget = VoiceRetryBudget(maximumConsecutiveFailures: 2);
    budget.allowRetry(retryable: true);
    budget.allowRetry(retryable: true);
    expect(budget.allowRetry(retryable: true), isFalse);
    budget.reset();
    expect(budget.consecutiveFailures, 0);
    expect(budget.allowRetry(retryable: true), isTrue);
  });

  test('terminal failures never re-arm and do not consume the budget', () {
    final budget = VoiceRetryBudget(maximumConsecutiveFailures: 1);
    expect(budget.allowRetry(retryable: false), isFalse);
    expect(budget.consecutiveFailures, 0);
    expect(budget.allowRetry(retryable: true), isTrue);
  });
}
