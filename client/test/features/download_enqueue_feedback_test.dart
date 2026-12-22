import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/core/host_strings.dart';
import 'package:wowgallery/features/source_host/download_enqueue_feedback.dart';
import 'package:wowgallery/plugins/source_downloads.dart';

void main() {
  for (final language in ['en', 'zh']) {
    testWidgets(
      'actual enqueue outcome and explicit unchecked resave ($language)',
      (tester) async {
        HostStrings.locale = Locale(language);
        addTearDown(() => HostStrings.locale = const Locale('zh'));
        var saves = 0;
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => showDownloadEnqueueFeedback(
                    context,
                    const DownloadEnqueueResult(saved: 1, unavailable: 2),
                    resaveUnavailable: () async {
                      saves++;
                    },
                  ),
                  child: const Text('Show'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Show'));
        await tester.pumpAndSettle();
        expect(
          find.text(ht('hDownloadEnqueueCounts', [0, 0, 1, 2])),
          findsOneWidget,
        );
        expect(saves, 0);
        await tester.tap(find.text(ht('hDownloadResaveUnchecked')));
        await tester.pumpAndSettle();
        expect(saves, 1);
      },
    );
  }
}
