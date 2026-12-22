import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';
import 'package:wowgallery/features/source_host/gallery_work_preview.dart';
import 'package:wowgallery/features/source_host/source_widgets.dart';
import 'package:wowgallery/plugins/playback_session.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';

import 'gallery_card_preview_test.dart' show cardApp, closeCard, openCard;
import 'gallery_work_preview_video_test.dart'
    show ClipPlatform, ClipRegistry, clipWork, nativeTurn;
import 'source_host_test.dart' show fixture;

class FailedVideoRegistry extends ClipRegistry {
  FailedVideoRegistry(super.store, this.code);
  final String code;

  @override
  Future<PlaybackSession> openPlayback(
    AssetRef ref, {
    String? variantId,
    PluginCancellation? cancellation,
  }) async {
    cancels.add(cancellation!);
    await gate!.future;
    throw PluginExecutionException('Synthetic playback failure', code: code);
  }
}

void main() {
  for (final code in [
    'auth',
    'auth_changed',
    'permission',
    'forbidden',
    'disabled',
    'network',
  ]) {
    testWidgets('video $code failure applies held-cover revocation policy', (
      tester,
    ) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final registry = FailedVideoRegistry((await fixture()).store, code)
        ..gate = Completer<void>();
      addTearDown(registry.disposeCache);
      final oldPlatform = VideoPlayerPlatform.instance;
      VideoPlayerPlatform.instance = ClipPlatform();
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await nativeTurn(tester);
        VideoPlayerPlatform.instance = oldPlatform;
      });
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawColor(Colors.purple, BlendMode.src);
      final picture = recorder.endRecording();
      final image = picture.toImageSync(24, 24);
      picture.dispose();
      addTearDown(image.dispose);
      await cardApp(
        tester,
        registry,
        clipWork(),
        cover: SizedBox(height: 120, child: RawImage(image: image)),
      );
      await openCard(tester);
      await nativeTurn(tester);
      final preview = tester.widget<GalleryWorkPreview>(
        find.byType(GalleryWorkPreview),
      );
      final origin = preview.session.origin!;
      final held = origin.image!;
      expect(held.isCloneOf(image), isTrue);
      expect(registry.cancels, hasLength(1));
      registry.gate!.complete();
      await nativeTurn(tester);
      expect(find.byType(SourceFailure), findsOneWidget);
      final denied = code != 'network';
      expect(held.debugDisposed, denied);
      expect(origin.canPaint, !denied);
      await closeCard(tester);
      expect(held.debugDisposed, isTrue);
      expect(image.debugDisposed, isFalse);
    });
  }
}
