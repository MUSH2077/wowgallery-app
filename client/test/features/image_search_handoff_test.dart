import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/features/source_host/gallery_preview_origin.dart';

void main() {
  testWidgets(
    'GalleryMediaHandoff.openForResult returns popped value and disposes origin',
    (tester) async {
      bool? returned;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  returned = await GalleryMediaHandoff.openForResult<bool>(
                    context,
                    origin: null,
                    builder: (handoff) => Scaffold(
                      body: Builder(
                        builder: (inner) => ElevatedButton(
                          onPressed: () => Navigator.of(inner).pop(true),
                          child: Text(
                            handoff == null ? 'NoHandoff' : 'Handoff',
                          ),
                        ),
                      ),
                    ),
                  );
                },
                child: const Text('Launch'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Launch'));
      await tester.pumpAndSettle();
      expect(find.text('NoHandoff'), findsOneWidget);

      await tester.tap(find.text('NoHandoff'));
      await tester.pumpAndSettle();
      expect(returned, isTrue);
    },
  );

  testWidgets(
    'GalleryMediaHandoff.openForResult handles disableAnimations gracefully',
    (tester) async {
      String? result;
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () async {
                    result = await GalleryMediaHandoff.openForResult<String>(
                      context,
                      builder: (_) => Scaffold(
                        body: Builder(
                          builder: (inner) => ElevatedButton(
                            onPressed: () => Navigator.of(inner).pop('ok'),
                            child: const Text('Done'),
                          ),
                        ),
                      ),
                    );
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(result, 'ok');
    },
  );
}
