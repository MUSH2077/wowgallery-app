import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/gallery_playback_defaults.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('io.wowgallery.wowgallery/video');

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test(
    'falls back to lowest available resolution when all exceed limit',
    () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            channel,
            (_) async => {'decoder': true, 'display': true},
          );
      final catalog = SourceMediaCatalog.fromJson(
        {
          'workId': 'video:BV1xx411c7mD',
          'assetId': '100',
          'durationMs': 60000,
          'hasAudio': true,
          'videoFormats': [
            {
              'id': 'v80-avc',
              'kind': 'video',
              'codecs': 'avc1.640032',
              'width': 1920,
              'height': 1080,
            },
            {
              'id': 'v64-avc',
              'kind': 'video',
              'codecs': 'avc1.64001f',
              'width': 1280,
              'height': 720,
            },
          ],
          'audioFormats': [
            {
              'id': 'a30280-aac',
              'kind': 'audio',
              'codecs': 'mp4a.40.2',
              'bitRate': 192000,
            },
          ],
        },
        ref: const AssetRef(
          WorkRef('bilibili.one', 'video:BV1xx411c7mD'),
          '100',
        ),
      );
      final picked = await chooseGalleryPlaybackDefaults(
        catalog,
        limit: 480,
        preferAac: true,
        read: PluginCancellation(),
        check: () {},
      );
      expect(picked.preferred?.video.id, 'v64-avc');
      expect(picked.preferred?.audio?.id, 'a30280-aac');
    },
  );

  test('selects silent video cleanly when hasAudio is false', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          channel,
          (_) async => {'decoder': true, 'display': true},
        );
    final catalog = SourceMediaCatalog.fromJson(
      {
        'workId': 'video:BV1xx411c7mD',
        'assetId': '100',
        'durationMs': 60000,
        'hasAudio': false,
        'videoFormats': [
          {
            'id': 'v32-avc',
            'kind': 'video',
            'codecs': 'avc1.64001e',
            'width': 852,
            'height': 480,
          },
        ],
        'audioFormats': [],
      },
      ref: const AssetRef(WorkRef('bilibili.one', 'video:BV1xx411c7mD'), '100'),
    );
    final picked = await chooseGalleryPlaybackDefaults(
      catalog,
      limit: 1080,
      preferAac: true,
      read: PluginCancellation(),
      check: () {},
    );
    expect(picked.preferred?.video.id, 'v32-avc');
    expect(picked.preferred?.audio, isNull);
  });

  test(
    'falls back to HEVC/AV1 and audio when hardware probe reports unknown or unsupported',
    () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            channel,
            (_) async => {'decoder': false, 'display': true},
          );
      final catalog = SourceMediaCatalog.fromJson(
        {
          'workId': 'video:BV1xx411c7mD',
          'assetId': '100',
          'durationMs': 60000,
          'hasAudio': true,
          'videoFormats': [
            {
              'id': 'v80-av01',
              'kind': 'video',
              'codecs': 'av01.0.08M.08',
              'width': 1920,
              'height': 1080,
            },
            {
              'id': 'v64-hev1',
              'kind': 'video',
              'codecs': 'hev1.1.6.L120.90',
              'width': 1280,
              'height': 720,
            },
          ],
          'audioFormats': [
            {
              'id': 'a30280-aac',
              'kind': 'audio',
              'codecs': 'mp4a.40.2',
              'bitRate': 192000,
            },
          ],
        },
        ref: const AssetRef(
          WorkRef('bilibili.one', 'video:BV1xx411c7mD'),
          '100',
        ),
      );
      final picked = await chooseGalleryPlaybackDefaults(
        catalog,
        limit: 1080,
        preferAac: true,
        preferredCodec: 'hevc',
        read: PluginCancellation(),
        check: () {},
      );
      expect(picked.preferred?.video.id, 'v64-hev1');
      expect(picked.preferred?.audio?.id, 'a30280-aac');
    },
  );
}
