import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:wowgallery/shared/widgets/wow_markdown.dart';
import 'package:wowgallery/shared/widgets/wow_containers.dart';

void main() {
  testWidgets(
    'landscape keyboard leaves form actions reachable at double scale',
    (tester) async {
      tester.view.physicalSize = const Size(720, 360);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(2),
              viewInsets: const EdgeInsets.only(bottom: 180),
            ),
            child: child!,
          ),
          home: const Scaffold(),
        ),
      );
      final result = showWowNameSheet(
        context: tester.element(find.byType(Scaffold)),
        title: 'Group name',
        label: 'Name',
        initial: 'abc',
        maxLength: 64,
      );
      await tester.pumpAndSettle();
      expect(
        MediaQuery.sizeOf(tester.element(find.byType(WowFormSheet))),
        const Size(720, 360),
      );
      await tester.enterText(find.byType(TextField), 'updated');
      await tester.pumpAndSettle();
      final save = find.byType(FilledButton);
      await tester.ensureVisible(save);
      await tester.pumpAndSettle();
      expect(save.hitTestable(), findsOneWidget);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(find.byType(WowFormSheet), findsNothing);
      expect(await result, 'updated');
    },
  );
  testWidgets('cancel, discard and save produce distinct choices', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    for (final entry in {
      'Cancel': null,
      'Discard': false,
      'Save': true,
    }.entries) {
      final decision = showDialog<bool>(
        context: tester.element(find.byType(Scaffold)),
        builder: (_) => const WowConfirmDialog(
          title: 'Changes',
          cancelLabel: 'Cancel',
          discardLabel: 'Discard',
          confirmLabel: 'Save',
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(entry.key));
      await tester.pumpAndSettle();
      expect(await decision, entry.value);
    }
  });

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
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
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
