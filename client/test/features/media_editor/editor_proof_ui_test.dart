import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:wowgallery/core/host_strings.dart';
import 'package:wowgallery/features/media_editor/editor_image_policy.dart';
import 'package:wowgallery/features/media_editor/editor_proof_optics.dart';
import 'package:wowgallery/features/media_editor/editor_proof_stage.dart';

Uint8List _solidPng(int r, int g, int b, {int width = 32, int height = 24}) {
  final img = image.Image(width: width, height: height);
  image.fill(img, color: image.ColorRgb8(r, g, b));
  return Uint8List.fromList(image.encodePng(img));
}

Widget _wrap(Widget child) => MaterialApp(
  theme: ThemeData.dark(useMaterial3: true),
  home: Builder(
    builder: (context) {
      HostStrings.bind(context);
      return child;
    },
  ),
);

void main() {
  setUp(() {
    HostStrings.locale = const Locale('zh');
  });

  testWidgets('EditorPrecisionRuler updates on drag and resets to origin', (
    tester,
  ) async {
    var value = 0.25;
    var committed = 0;
    var resetCalls = 0;

    await tester.pumpWidget(
      _wrap(
        Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => Center(
              child: EditorPrecisionRuler(
                label: '亮度',
                valueText: '${(value * 100).round()}%',
                value: value,
                min: -1,
                max: 1,
                origin: 0,
                onChanged: (next) => setState(() => value = next),
                onChangeEnd: (_) => committed++,
                onReset: value == 0
                    ? null
                    : () => setState(() {
                        value = 0;
                        resetCalls++;
                      }),
              ),
            ),
          ),
        ),
      ),
    );

    expect(find.text('亮度'), findsOneWidget);
    expect(find.text('25%'), findsOneWidget);

    final sliderRect = tester.getRect(find.byType(Slider));
    await tester.tapAt(
      Offset(sliderRect.left + sliderRect.width * 0.85, sliderRect.center.dy),
    );
    await tester.pumpAndSettle();
    expect(value, greaterThan(0.5));
    expect(committed, 1);

    await tester.tap(find.byTooltip(ht('hImageEditorResetParam', ['亮度'])));
    await tester.pumpAndSettle();

    expect(value, closeTo(0.0, 1e-6));
    expect(resetCalls, 1);
    expect(find.text('0%'), findsOneWidget);
  });

  testWidgets('EditorUnifiedShelf renders items and invokes selection', (
    tester,
  ) async {
    var tapped = '';
    await tester.pumpWidget(
      _wrap(
        Scaffold(
          bottomNavigationBar: EditorUnifiedShelf(
            [
              EditorShelfItem(
                label: '裁剪',
                icon: Icons.crop_rotate_rounded,
                modified: true,
                onTap: () => tapped = 'crop',
              ),
              EditorShelfItem(
                label: '调整',
                icon: Icons.tune_rounded,
                selected: true,
                onTap: () => tapped = 'tune',
              ),
            ],
            isMain: true,
          ),
        ),
      ),
    );

    expect(find.text('裁剪'), findsOneWidget);
    expect(find.text('调整'), findsOneWidget);
    await tester.tap(find.text('裁剪'));
    await tester.pumpAndSettle();
    expect(tapped, 'crop');
  });

  testWidgets(
    'EditorProofStage supports split compare, preview zoom/hold, format, save, share, and details',
    (tester) async {
      final original = _solidPng(30, 80, 160);
      final edited = _solidPng(220, 120, 40);
      final output = EditorPreparedImage(
        edited,
        32,
        24,
        format: EditorOutputFormat.png,
      );

      var format = EditorOutputFormat.png;
      var saved = 0;
      var shared = 0;
      var backed = 0;

      await tester.pumpWidget(
        _wrap(
          StatefulBuilder(
            builder: (context, setState) => EditorProofStage(
              originalBytes: original,
              originalWidth: 32,
              originalHeight: 24,
              output: output,
              format: format,
              initialCompare: true,
              busy: false,
              onBack: () => backed++,
              onSelectFormat: (next) => setState(() => format = next),
              onSave: () => saved++,
              onShare: () => shared++,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Compare mode starts active with split curtain and Original/Edited labels.
      expect(find.byKey(const ValueKey('proof-split-curtain')), findsOneWidget);
      expect(find.text(ht('hImageEditorOriginalLabel')), findsOneWidget);
      expect(find.text(ht('hImageEditorEditedLabel')), findsOneWidget);

      // Drag split curtain off-center so the Center button becomes available.
      await tester.drag(
        find.byKey(const ValueKey('proof-split-curtain')),
        const Offset(80, 0),
      );
      await tester.pumpAndSettle();
      expect(find.text(ht('hImageEditorCenterDivider')), findsOneWidget);
      await tester.tap(find.text(ht('hImageEditorCenterDivider')));
      await tester.pumpAndSettle();

      // Switch to Preview mode and verify Hold-original + Zoom actions appear.
      await tester.tap(find.text(ht('hImageEditorProofPreview')));
      await tester.pumpAndSettle();
      expect(find.text(ht('hImageEditorHoldOriginal')), findsOneWidget);
      expect(find.text(ht('hImageEditorZoomIn')), findsOneWidget);

      // Hold to inspect original.
      final holdCenter = tester.getCenter(
        find.text(ht('hImageEditorHoldOriginal')),
      );
      final gesture = await tester.startGesture(holdCenter);
      await tester.pump();
      expect(find.text(ht('hImageEditorViewingOriginal')), findsOneWidget);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.text(ht('hImageEditorViewingOriginal')), findsNothing);

      // Toggle JPEG format chip.
      await tester.tap(find.text('JPEG'));
      await tester.pumpAndSettle();
      expect(format, EditorOutputFormat.jpeg);

      // Trigger Save & Share.
      await tester.tap(find.text(ht('hImageEditorSaveShort')));
      await tester.pumpAndSettle();
      expect(saved, 1);

      await tester.tap(find.byTooltip(ht('hImageEditorShare')));
      await tester.pumpAndSettle();
      expect(shared, 1);

      // Open Export Details sheet.
      await tester.tap(find.byTooltip(ht('hImageEditorExportDetails')));
      await tester.pumpAndSettle();
      expect(find.text(ht('hImageEditorPrivacy')), findsOneWidget);
      expect(find.text(ht('hImageEditorSharingInfo')), findsOneWidget);
      Navigator.of(tester.element(find.text(ht('hImageEditorPrivacy')))).pop();
      await tester.pumpAndSettle();

      // Tap back arrow.
      await tester.tap(find.byTooltip(ht('hImageEditorContinue')));
      await tester.pumpAndSettle();
      expect(backed, 1);
    },
  );
}
