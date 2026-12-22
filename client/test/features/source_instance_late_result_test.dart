import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/core/router.dart';
import 'package:wowgallery/features/source_host/source_browser.dart';

import 'source_session_test.dart' show mount, refresh;

void main() {
  testWidgets('late first-instance refresh cannot populate a second instance', (
    tester,
  ) async {
    final (registry, container) = await mount(tester);
    final pending = Completer<Map<String, dynamic>>();
    final previousReads = registry.reads.length;
    registry.deferred = pending;
    unawaited(refresh(tester));
    await tester.pump();
    expect(registry.reads, hasLength(previousReads + 1));
    expect(registry.reads.last.$1, 'sample.one');

    registry.deferred = null;
    container.read(routerProvider).go('/sources/sample.two');
    await tester.pumpAndSettle();
    expect(registry.reads.last.$1, 'sample.two');
    expect(
      tester.widget<SourceBrowser>(find.byType(SourceBrowser)).instanceId,
      'sample.two',
    );
    expect(find.text('home Work 0 v0'), findsOneWidget);

    pending.complete({
      'items': [
        {
          'id': 'stale-instance-work',
          'title': 'Previous instance result',
          'assets': [],
        },
      ],
    });
    await tester.pumpAndSettle();
    expect(
      tester.widget<SourceBrowser>(find.byType(SourceBrowser)).instanceId,
      'sample.two',
    );
    expect(find.text('Previous instance result'), findsNothing);
    expect(find.text('home Work 0 v0'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
