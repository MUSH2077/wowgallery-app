import 'dart:async';

typedef SourceCloseFailure = ({Object error, StackTrace stack});

class SourceCloseFailures implements Exception {
  SourceCloseFailures(Map<String, SourceCloseFailure> failures)
    : failures = Map.unmodifiable(failures);
  final Map<String, SourceCloseFailure> failures;
  @override
  String toString() =>
      'Source owners failed to close: ${(failures.keys.toList()..sort()).join(', ')}';
}

/// Starts every admission/cancellation callback synchronously, including when
/// another owner throws. Waits for all returned work and preserves every error.
Future<void> settleSourceClosures(
  Map<String, FutureOr<void> Function()> owners,
) async {
  final failures = <String, SourceCloseFailure>{};
  final pending = <Future<void>>[];
  for (final entry in owners.entries) {
    pending.add(
      Future<void>.sync(entry.value).then<void>(
        (_) {},
        onError: (Object error, StackTrace stack) {
          failures[entry.key] = (error: error, stack: stack);
        },
      ),
    );
  }
  await Future.wait(pending);
  if (failures.isEmpty) return;
  if (failures.length == 1) {
    final failure = failures.values.single;
    Error.throwWithStackTrace(failure.error, failure.stack);
  }
  throw SourceCloseFailures(failures);
}
