import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> revealSourceQaTarget(
  WidgetTester tester, {
  required Finder target,
  required Finder scrollable,
  double delta = 350,
  int maxScrolls = 60,
}) async {
  if (!delta.isFinite || delta == 0 || maxScrolls <= 0) {
    throw ArgumentError(
      'Nonzero finite scroll distance and positive budget required',
    );
  }
  final distance = delta.abs();
  // Returning preserves the previous offset. An earlier lazy record may have
  // been recycled, so searching only toward the end can never find it.
  for (var step = 0; step < maxScrolls && target.evaluate().isEmpty; step++) {
    final position = tester.state<ScrollableState>(scrollable).position;
    if (position.axisDirection != AxisDirection.down) {
      throw ArgumentError('Source QA expects a downward vertical list');
    }
    if (position.pixels <= position.minScrollExtent + 0.5) break;
    await tester.drag(scrollable, Offset(0, distance));
    await tester.pump(const Duration(milliseconds: 50));
  }
  await tester.scrollUntilVisible(
    target,
    distance,
    scrollable: scrollable,
    maxScrolls: maxScrolls,
  );
  await tester.ensureVisible(target);
}

Future<void> pumpSourceQaReady(
  WidgetTester tester, {
  required bool Function() ready,
  required void Function() checkFailures,
  Duration timeout = const Duration(seconds: 90),
}) async {
  final deadline = tester.binding.clock.now().add(timeout);
  while (true) {
    checkFailures();
    if (ready()) {
      // Flush the frame that consumed the last result and recheck its owner.
      // Unrelated image spinners and animated media need not become idle.
      await tester.pump();
      checkFailures();
      if (ready()) return;
    }
    if (!tester.binding.clock.now().isBefore(deadline)) {
      throw TestFailure('Timed out waiting for the requested source view');
    }
    await tester.pump(const Duration(milliseconds: 100));
  }
}
