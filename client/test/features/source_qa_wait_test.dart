import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../integration_test/support/source_qa_wait.dart';

void main() {
  testWidgets('ready source view does not wait for unrelated media animation', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Column(
            children: [Text('Metadata ready'), CircularProgressIndicator()],
          ),
        ),
      ),
    );
    await pumpSourceQaReady(
      tester,
      ready: () =>
          find.text('Metadata ready').hitTestable().evaluate().length == 1,
      checkFailures: () => expect(tester.takeException(), isNull),
    );
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });

  testWidgets('pending source work still fails at its bounded deadline', (
    tester,
  ) async {
    Object? failure;
    try {
      await pumpSourceQaReady(
        tester,
        ready: () => false,
        checkFailures: () {},
        timeout: const Duration(milliseconds: 300),
      );
    } catch (error) {
      failure = error;
    }
    expect(failure, isA<TestFailure>());
  });

  testWidgets('a result replaced in the next frame must become ready again', (
    tester,
  ) async {
    await tester.pumpWidget(const SizedBox.shrink());
    var ready = true;
    var replacementFinished = false;
    Timer? replacement;
    addTearDown(() => replacement?.cancel());
    tester.binding.addPostFrameCallback((_) {
      ready = false;
      replacement = Timer(const Duration(milliseconds: 200), () {
        ready = true;
        replacementFinished = true;
      });
    });
    tester.binding.scheduleFrame();
    await pumpSourceQaReady(
      tester,
      ready: () => ready,
      checkFailures: () => expect(tester.takeException(), isNull),
    );
    expect(replacementFinished, isTrue);
  });

  testWidgets(
    'source failure propagates without becoming a readiness timeout',
    (tester) async {
      final original = StateError('original source failure');
      await expectLater(
        pumpSourceQaReady(
          tester,
          ready: () => false,
          checkFailures: () => throw original,
        ),
        throwsA(same(original)),
      );
    },
  );
}
