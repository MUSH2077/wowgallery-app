import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:pro_image_editor/pro_image_editor.dart';
import 'package:wowgallery/core/host_strings.dart';
import 'package:wowgallery/features/media_editor/editor_configs.dart';
import 'package:wowgallery/features/media_editor/editor_capture_geometry.dart';
import 'package:wowgallery/features/media_editor/editor_i18n.dart';
import 'package:wowgallery/features/media_editor/source_image_editor_screen.dart';

void main() {
  test(
    'all enabled editor tools follow the host English/Chinese resources',
    () {
      final before = HostStrings.locale;
      addTearDown(() => HostStrings.locale = before);
      for (final locale in ['en', 'zh']) {
        HostStrings.locale = Locale(locale);
        final labels = imageEditorI18n();
        expect(labels.paintEditor.color, locale == 'zh' ? '颜色' : 'Color');
        expect(labels.paintEditor.opacity, locale == 'zh' ? '不透明度' : 'Opacity');
        expect(
          labels.cropRotateEditor.bottomNavigationBarText,
          locale == 'zh' ? '裁剪与旋转' : 'Crop/ Rotate',
        );
        expect(labels.various.closeEditorWarningTitle, isNotEmpty);
        expect(
          SourceImageEditorScreen,
          isNotNull,
        ); // Compile the complete host route too.
      }
    },
  );

  testWidgets('tiny transparent image captures at source pixels with DPR 3', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 3;
    tester.view.physicalSize = const Size(1200, 1800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final key = GlobalKey<ProImageEditorState>();
    var ready = false;
    double? ratio() {
      if (!ready) return null;
      final sizes = key.currentState!.sizesManager;
      return editorCapturePixelRatio(
        sizes.originalImageSize!.width,
        sizes.decodedImageSize.width,
      );
    }

    final source = image.Image(width: 4, height: 3, numChannels: 4)
      ..setPixelRgba(1, 1, 255, 0, 0, 255)
      ..setPixelRgba(2, 1, 0, 255, 0, 128);
    final bytes = Uint8List.fromList(image.encodePng(source));
    await tester.pumpWidget(
      MaterialApp(
        home: ProImageEditor.memory(
          bytes,
          key: key,
          configs: imageEditorConfigs(
            theme: ThemeData(),
            pixelRatio: ratio,
            appBar: (_, stream) => ReactiveAppbar(
              stream: stream,
              builder: (_) => AppBar(title: const Text('QA editor')),
            ),
          ),
          callbacks: ProImageEditorCallbacks(
            onImageEditingComplete: (_) async {},
            mainEditorCallbacks: MainEditorCallbacks(
              onImageDecoded: () => ready = true,
            ),
          ),
        ),
      ),
    );
    for (var i = 0; i < 100 && !ready; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(
      ready,
      isTrue,
      reason: 'The real third-party editor must decode its input',
    );
    await tester.pump(const Duration(milliseconds: 100));
    Uint8List? captured;
    Object? failure;
    var done = false;
    final capture = key.currentState!
        .captureEditorImage()
        .then(
          (value) {
            captured = value;
          },
          onError: (Object error) {
            failure = error;
          },
        )
        .whenComplete(() => done = true);
    for (var i = 0; i < 200 && !done; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(
      done,
      isTrue,
      reason: 'Capture must settle within bounded fixture pumps',
    );
    await capture;
    expect(failure, isNull);
    final pixels = image.decodePng(captured!)!;
    expect((pixels.width, pixels.height), (4, 3));
    expect(pixels.getPixel(0, 0).a, 0);
    expect(pixels.getPixel(3, 2).a, 0);
    expect(pixels.getPixel(1, 1).r, 255);
    expect(pixels.getPixel(1, 1).a, 255);
    expect(pixels.getPixel(2, 1).g, 255);
    expect(pixels.getPixel(2, 1).a, 128);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
