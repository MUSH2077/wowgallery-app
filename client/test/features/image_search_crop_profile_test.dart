import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/image_search/image_search_crop_profile.dart';
import 'package:wowgallery/features/image_search/image_search_crop_screen.dart';
import 'package:wowgallery/features/image_search/image_search_session.dart';
import 'package:wowgallery/l10n/app_localizations.dart';

import '../plugins/image_search_codec_test.dart' as pixels;
import '../plugins/image_search_controller_test.dart' as search;
import '../plugins/media_work_session_test.dart' as media;

SourceImageSearchDescription _sampleLimits() =>
    SourceImageSearchDescription.fromJson({
      'acceptedMimeTypes': ['image/jpeg', 'image/png'],
      'maxBytes': 2 * 1024 * 1024,
      'maxWidth': 1920,
      'maxHeight': 1080,
      'uploadTargets': [
        {'origin': 'https://search.example', 'path': '/search'},
      ],
    });

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;

  setUpAll(() async {
    root = media.root = await Directory.systemTemp.createTemp('search-crop-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => root.path,
        );
  });

  tearDownAll(() async {
    if (root.existsSync()) await root.delete(recursive: true);
  });

  group('ImageSearchCropProfile', () {
    test('recommends 16:9 and 4:3 presets for scene providers', () {
      final profile = ImageSearchCropProfile.forSelection(
        categories: const ['scene'],
        recipientNames: const ['Scene Engine'],
        limits: _sampleLimits(),
      );
      expect(profile.guidanceKey, 'hImageSearchCropHintScene');
      expect(profile.presets.first.id, '16x9');
      expect(profile.presets.first.recommended, isTrue);
      expect(profile.presets[1].id, '4x3');
      expect(profile.presets[1].recommended, isTrue);
      expect(profile.presets.first.matches(16 / 9), isTrue);
      expect(profile.presets.first.matches(4 / 3), isFalse);
      expect(profile.maxWidth, 1920);
      expect(profile.maxHeight, 1080);
      expect(profile.maxBytes, 2 * 1024 * 1024);
      expect(profile.toAspectRatioItems().length, profile.presets.length);
    });

    test('recommends 1:1 and 3:4 presets for character providers', () {
      final profile = ImageSearchCropProfile.forSelection(
        categories: const ['character'],
        recipientNames: const ['Character Engine'],
      );
      expect(profile.guidanceKey, 'hImageSearchCropHintCharacter');
      expect(profile.presets[0].id, '1x1');
      expect(profile.presets[0].recommended, isTrue);
      expect(profile.presets[1].id, '3x4');
      expect(profile.presets[1].recommended, isTrue);
      expect(profile.limitsSummary(), isNull);
    });

    test('recommends free crop first for artwork and mixed providers', () {
      final artwork = ImageSearchCropProfile.forSelection(
        categories: const ['artwork'],
        recipientNames: const ['Artwork Engine'],
      );
      expect(artwork.guidanceKey, 'hImageSearchCropHintArtwork');
      expect(artwork.presets.first.id, 'free');
      expect(artwork.presets.first.matches(-1), isTrue);

      final mixed = ImageSearchCropProfile.forSelection(
        categories: const ['scene', 'character', 'scene'],
        recipientNames: const ['Scene', 'Character'],
        limits: _sampleLimits(),
      );
      expect(mixed.guidanceKey, 'hImageSearchCropHintMixed');
      expect(mixed.categories, const ['scene', 'character']);
      expect(mixed.presets.any((p) => p.id == '16x9'), isTrue);
      expect(mixed.presets.any((p) => p.id == '1x1'), isTrue);
    });
  });

  test(
    'ImageSearchSession tracks crop state, shared limits, and resets to original',
    () async {
      final fixture = await search.fixture();
      final source = fixture.registry.platform as media.WorkPlatform;
      final originalBytes = image.encodePng(pixels.quadrants());
      await source.file.writeAsBytes(originalBytes);

      final session = ImageSearchSession(
        fixture.registry,
        fixture.work,
        page: 1,
        quality: 'original',
      );
      addTearDown(session.close);

      await session.prepare(['a']);
      expect(session.hasCrop, isFalse);
      expect(session.sharedLimits, isNotNull);
      final originalPreviewWidth = session.selection!.width;

      // Apply a smaller cropped image
      final cropped = image.encodePng(image.Image(width: 64, height: 36));
      await session.prepare(['a'], croppedPixels: cropped);
      expect(session.hasCrop, isTrue);
      expect(session.selection!.width, 64);
      expect(session.selection!.height, 36);
      expect(fixture.registry.calls, isEmpty);

      // Reset crop back to original source pixels without any upload
      await session.resetCrop(['a']);
      expect(session.hasCrop, isFalse);
      expect(session.selection!.width, originalPreviewWidth);
      expect(fixture.registry.calls, isEmpty);
    },
  );

  testWidgets(
    'ImageSearchCropScreen auto-opens crop editor with site presets and limits badge',
    (tester) async {
      final png = image.encodePng(image.Image(width: 160, height: 120));
      final notifier = ValueNotifier<int>(0);
      addTearDown(notifier.dispose);
      final profile = ImageSearchCropProfile.forSelection(
        categories: const ['scene'],
        recipientNames: const ['Scene Engine'],
        limits: _sampleLimits(),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.light(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: ImageSearchCropScreen(
            png,
            inputChanges: notifier,
            inputIsCurrent: () => true,
            profile: profile,
          ),
        ),
      );

      for (var i = 0; i < 60; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump(const Duration(milliseconds: 20));
        if (find
            .byKey(const ValueKey('image-search-crop-site-bar'))
            .evaluate()
            .isNotEmpty) {
          break;
        }
      }

      expect(
        find.byKey(const ValueKey('image-search-crop-site-bar')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('image-search-crop-limits-badge')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('image-search-crop-preset-16x9')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('image-search-crop-preset-4x3')),
        findsOneWidget,
      );
    },
  );
}
