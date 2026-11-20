import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/services/best_effort_cleanup.dart';

void main() {
  test('attempts every cleanup action after a failure', () async {
    final completed = <String>[];

    await expectLater(
      runBestEffortCleanup([
        () {
          completed.add('channel');
          throw StateError('channel close failed');
        },
        () async {
          completed.add('track');
        },
        () {
          completed.add('stream');
        },
      ]),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          'channel close failed',
        ),
      ),
    );

    expect(completed, ['channel', 'track', 'stream']);
  });

  test('rethrows the first error after later failures', () async {
    await expectLater(
      runBestEffortCleanup([
        () => throw ArgumentError('first'),
        () => throw StateError('second'),
      ]),
      throwsA(isA<ArgumentError>()),
    );
  });

  test('completes normally when every cleanup succeeds', () async {
    var count = 0;

    await runBestEffortCleanup([() => count++, () async => count++]);

    expect(count, 2);
  });
}
