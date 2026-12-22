import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/features/source_host/gallery_image_dimensions.dart';

Future<void> settleNativeImageFrames(WidgetTester tester, File file) async {
  // Native buffers and header parsing complete outside the fake test clock.
  // Yield through both callbacks and the resulting widget frame before settle.
  for (var n = 0; n < 3; n++) {
    await tester.runAsync(() => galleryImageSize(file));
    await tester.pump();
  }
  await tester.pumpAndSettle();
}
