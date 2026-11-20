import 'dart:async';

Future<void> runBestEffortCleanup(
  Iterable<FutureOr<void> Function()> actions,
) async {
  Object? firstError;
  StackTrace? firstStackTrace;

  for (final action in actions) {
    try {
      await Future<void>.sync(action);
    } catch (error, stackTrace) {
      firstError ??= error;
      firstStackTrace ??= stackTrace;
    }
  }

  if (firstError != null) {
    Error.throwWithStackTrace(firstError, firstStackTrace!);
  }
}
