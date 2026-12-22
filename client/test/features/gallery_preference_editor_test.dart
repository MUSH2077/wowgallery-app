import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/features/source_host/gallery_controls.dart';

void main() {
  testWidgets(
    'first override edit retains focus and restoring inheritance updates text',
    (tester) async {
      var value = 'default', overridden = false;
      late StateSetter change;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                change = setState;
                return GalleryPreferenceText(
                  value: value,
                  overridden: overridden,
                  onChanged: (text) => setState(() {
                    value = text;
                    overridden = true;
                  }),
                );
              },
            ),
          ),
        ),
      );
      await tester.tap(find.byType(TextFormField));
      await tester.enterText(find.byType(TextFormField), 'first');
      await tester.pump();
      expect(
        tester
            .widget<EditableText>(find.byType(EditableText))
            .focusNode
            .hasFocus,
        true,
      );
      await tester.enterText(find.byType(TextFormField), 'second');
      await tester.pump();
      expect(value, 'second');
      change(() {
        value = 'global';
        overridden = false;
      });
      await tester.pump();
      expect(
        tester.widget<EditableText>(find.byType(EditableText)).controller.text,
        'global',
      );
    },
  );
}
