import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../integration_test/support/source_qa_wait.dart';

void main() {
  testWidgets('a returned lazy list can reveal an earlier recycled record', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView.builder(
            itemCount: 100,
            itemExtent: 150,
            itemBuilder: (_, index) =>
                Text('record $index', key: ValueKey(index)),
          ),
        ),
      ),
    );
    final scrollable = find.byType(Scrollable);
    await revealSourceQaTarget(
      tester,
      target: find.byKey(const ValueKey(75)),
      scrollable: scrollable,
    );
    expect(find.byKey(const ValueKey(1)), findsNothing);
    final returnedOffset = tester
        .state<ScrollableState>(scrollable)
        .position
        .pixels;
    expect(returnedOffset, greaterThan(9000));
    await revealSourceQaTarget(
      tester,
      target: find.byKey(const ValueKey(1)),
      scrollable: scrollable,
    );
    expect(find.byKey(const ValueKey(1)).hitTestable(), findsOneWidget);
    expect(
      tester.state<ScrollableState>(scrollable).position.pixels,
      lessThan(returnedOffset),
    );
  });
}
