import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/features/source_host/settings_template.dart';

void main() {
  for (final sheet in [false, true]) {
    testWidgets('required and private fields, cancel and reopen sheet=$sheet', (
      tester,
    ) async {
      final fields = [
        {'key': 'name', 'label': 'Name', 'required': true},
        {'key': 'token', 'label': 'Token', 'secret': true},
      ];
      Map<String, dynamic>? saved;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  saved = sheet
                      ? await showSettingsFormSheet(
                          context: context,
                          title: 'Form',
                          fields: fields,
                          submitLabel: 'Submit',
                        )
                      : await showDialog<Map<String, dynamic>>(
                          context: context,
                          builder: (_) => SettingsFormDialog(
                            title: 'Form',
                            fields: fields,
                            submitLabel: 'Submit',
                          ),
                        );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      Future<void> open() async {
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
      }

      await open();
      final inputs = find.byType(TextField);
      expect(
        tester.widget<TextField>(inputs.first).textInputAction,
        TextInputAction.next,
      );
      expect(tester.widget<TextField>(inputs.last).obscureText, isTrue);
      await tester.enterText(inputs.last, 'synthetic');
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(inputs.first).decoration!.errorText,
        isNotNull,
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(saved, isNull);
      await open();
      expect(tester.widget<TextField>(inputs.last).controller!.text, isEmpty);
      await tester.enterText(inputs.first, 'demo');
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();
      expect(saved, {'name': 'demo', 'token': ''});
    });
  }
}
