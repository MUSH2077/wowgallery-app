import 'dart:async';
import 'package:flutter_test/flutter_test.dart';

/// Run native SQL/IO in the real event loop, also in headless widget tests.
void testWidgetsWithIo(String description, WidgetTesterCallback body) {
  testWidgets(description, (tester) async {
    // Let testWidgets report pending errors with their original diagnostics.
    await tester.runAsync(() => body(tester));
  });
}

Future<void> settleWithIo(WidgetTester tester) async {
  final watch = Stopwatch()..start();
  do {
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await tester.pump(const Duration(milliseconds: 16));
    if (!tester.binding.hasScheduledFrame) return;
  } while (watch.elapsed < const Duration(seconds: 10));
  fail('The UI did not settle after allowing native I/O to complete');
}

/// Frame settlement does not guarantee external I/O or an async UI action has
/// completed. Wait for its public result, without changing application timing.
Future<void> waitForObservable(
  WidgetTester tester,
  FutureOr<bool> Function() ready, {
  required String reason,
}) async {
  final watch = Stopwatch()..start();
  while (!await ready()) {
    if (watch.elapsed > const Duration(seconds: 10)) fail(reason);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await tester.pump();
  }
}
