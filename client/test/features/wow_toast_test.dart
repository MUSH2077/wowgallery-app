import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/core/theme.dart';
import 'package:wowgallery/shared/widgets/wow_toast.dart';

void main() {
  testWidgets('leaving a screen only dismisses its own notification', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: Text('new screen'))),
    );
    final old = tester.element(find.byType(Scaffold));
    final current = tester.element(find.text('new screen'));
    showWowToast(old, 'old');
    showWowToast(current, 'current');
    hideWowToast(owner: old);
    await tester.pumpAndSettle();
    expect(find.text('current'), findsOneWidget);
    hideWowToast(owner: current);
    await tester.pumpAndSettle();
    expect(find.byType(WowToast), findsNothing);
  });

  testWidgets('two notifications in one frame keep only the latest capsule', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(theme: buildDarkTheme(), home: const Scaffold()),
    );
    final context = tester.element(find.byType(Scaffold));
    showWowToast(context, 'old');
    showWowToast(context, 'current');
    await tester.pumpAndSettle();
    expect(find.byType(WowToast), findsOneWidget);
    expect(find.text('old'), findsNothing);
    expect(find.text('current'), findsOneWidget);
    hideWowToast();
    await tester.pumpAndSettle();
    expect(find.byType(WowToast), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'WowToast floats near the top, invokes action, and cleans up timers',
    (tester) async {
      var undone = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildDarkTheme(),
          home: Scaffold(
            body: Center(
              child: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () => showWowToast(
                    context,
                    'Moved to bin',
                    tone: WowToastTone.neutral,
                    actionLabel: 'Undo',
                    onAction: () => undone++,
                  ),
                  child: const Text('Trigger'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Trigger'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      final toastFinder = find.byType(WowToast);
      expect(toastFinder, findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);

      // Must be positioned near the top half of the screen, never a bottom popup.
      final rect = tester.getRect(toastFinder);
      expect(rect.top, lessThan(120));

      await tester.tap(find.byType(WowToastAction));
      await tester.pumpAndSettle();
      expect(undone, 1);
      expect(toastFinder, findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'dark theme fallback SnackBar uses dark surface instead of white',
    (tester) async {
      final dark = buildDarkTheme();
      final bg = dark.snackBarTheme.backgroundColor!;
      expect(bg.computeLuminance(), lessThan(0.1));
      expect(dark.snackBarTheme.behavior, SnackBarBehavior.floating);
    },
  );
}
