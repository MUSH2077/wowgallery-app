import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:wowgallery/shared/widgets/wow_markdown.dart';
import 'package:wowgallery/shared/widgets/wow_containers.dart';

void main() {
  testWidgets(
    'untrusted markdown uses text placeholders, including local and network images',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: WowMarkdown(
              selectable: true,
              data:
                  '## Notes\n\n![local](file:///test.png)\n\n![remote](https://example.test/pixel.png)',
              onLink: (_) => fail('unexpected navigation'),
            ),
          ),
        ),
      );
      expect(find.byType(MarkdownBody), findsOneWidget);
      expect(find.byType(Image), findsNothing);
      expect(find.text('local'), findsOneWidget);
      expect(find.text('remote'), findsOneWidget);
    },
  );
  testWidgets('naming sheet rejects empty input and returns trimmed text', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: const TextScaler.linear(2),
            viewInsets: const EdgeInsets.only(bottom: 240),
          ),
          child: child!,
        ),
        home: const Scaffold(),
      ),
    );
    final result = showWowNameSheet(
      context: tester.element(find.byType(Scaffold)),
      title: 'Group',
      label: 'Name',
      initial: 'one',
      maxLength: 64,
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '   ');
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    await tester.enterText(find.byType(TextField), ' new ');
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();
    expect(await result, 'new');
    expect(tester.takeException(), isNull);
  });
}
