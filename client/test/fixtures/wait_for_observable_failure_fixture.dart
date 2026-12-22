import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/wait_for_observable.dart';

// Deliberately lacks the _test.dart suffix: only the fixed reporting checker
// runs these expected failures, never ordinary full-suite discovery.
Future<void> synchronousBodyFailure(WidgetTester tester) {
  throw StateError('IO_SYNC_BODY_FAILURE');
}

Future<void> asynchronousBodyFailure(WidgetTester tester) async {
  await Future<void>.delayed(Duration.zero);
  fail('IO_ASYNC_BODY_FAILURE');
}

Widget widgetFailureOrigin(BuildContext context) {
  throw StateError('IO_WIDGET_BUILD_FAILURE');
}

Future<void> widgetBuildFailure(WidgetTester tester) async {
  await tester.pumpWidget(Builder(builder: widgetFailureOrigin));
}

Future<void> healthyBody(WidgetTester tester) async {
  await Future<void>.delayed(Duration.zero);
  await tester.pumpWidget(const SizedBox.shrink());
}

void main() {
  testWidgetsWithIo('IO reporting sync body failure', synchronousBodyFailure);
  testWidgetsWithIo('IO reporting async body failure', asynchronousBodyFailure);
  testWidgetsWithIo('IO reporting widget build failure', widgetBuildFailure);
  testWidgetsWithIo('IO reporting healthy body', healthyBody);
}
