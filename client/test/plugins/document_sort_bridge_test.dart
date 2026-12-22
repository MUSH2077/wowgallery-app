import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/platform_bridge.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'authorized document lists and details expose MKV playback without changing other media',
    () async {
      SharedPreferences.setMockInitialValues({});
      final bridge = PlatformSourceBridge(
        SourceStore(
          await SharedPreferences.getInstance(),
          SourceSecrets(
            read: (_) async => null,
            write: (_, __) async {},
            delete: (_) async {},
          ),
        ),
      );
      const root = 'content://fixture/tree/root';
      const videoId = '$root/document/video%3A9007199254740993';
      const source = SourceInstance(
        id: 'device.mkv',
        pluginId: 'device',
        name: 'Test folder',
        config: {'directoryUri': root},
      );
      const video = {
        'id': videoId,
        'title': 'Owned episode',
        'assets': [
          {
            'id': videoId,
            'fileName': 'Episode.MKV',
            'mimeType': 'application/octet-stream',
            'size': 5 * 1024 * 1024 * 1024,
            'width': 1920,
            'height': 1080,
          },
        ],
      };
      const image = {
        'id': '$root/document/image',
        'title': 'Photo.PNG',
        'assets': [
          {
            'id': '$root/document/image',
            'mimeType': 'application/octet-stream',
          },
        ],
      };
      const unsupported = {
        'id': '$root/document/audio',
        'title': 'Song.flac',
        'assets': [
          {'id': '$root/document/audio', 'mimeType': 'audio/flac'},
        ],
      };
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const channel = MethodChannel('io.wowgallery.wowgallery/source_platform');
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.arguments, {
          'root': root,
          'uri': call.method == 'documentInfo' ? videoId : root,
          'query': '',
          'offset': 0,
          'sort': 'name',
        });
        return switch (call.method) {
          'documentInfo' => video,
          'listDocuments' => {
            'items': [video, image, unsupported],
            'nextCursor': {'offset': 3},
          },
          _ => throw StateError('Unexpected native metadata request'),
        };
      });

      final listed = jsonMap(
        await bridge.call(source, 'documents', {
          'action': 'list',
        }, CancelToken()),
      );
      expect(listed['nextCursor'], {'offset': 3});
      final items = jsonMaps(listed['items']);
      final detail = jsonMap(
        await bridge.call(source, 'documents', {
          'action': 'detail',
          'id': videoId,
        }, CancelToken()),
      );
      for (final raw in [items.first, detail]) {
        final work = SourceWork.fromJson(source.id, raw);
        expect(work.id, videoId);
        final media = work.mediaItems.single;
        expect(media.mimeType, 'video/x-matroska');
        expect(media.kind, SourceMediaKind.video);
        expect(media.imageSupported, isFalse);
        expect(media.data['size'], 5 * 1024 * 1024 * 1024);
        expect((media.width, media.height), (1920, 1080));
        expect(media.playableVariants.single.id, 'original');
        expect(media.playableVariants.single.mimeType, 'video/x-matroska');
        expect(media.playableVariants.single.downloadable, isTrue);
      }
      final stillImage = SourceWork.fromJson(
        source.id,
        items[1],
      ).mediaItems.single;
      expect(stillImage.mimeType, 'image/png');
      expect(stillImage.imageSupported, isTrue);
      expect(stillImage.playableVariants, isEmpty);
      expect(items[2], unsupported);
    },
  );
  test(
    'document ordering preserves grants, native paging and permission errors',
    () async {
      SharedPreferences.setMockInitialValues({});
      final bridge = PlatformSourceBridge(
        SourceStore(
          await SharedPreferences.getInstance(),
          SourceSecrets(
            read: (_) async => null,
            write: (_, __) async {},
            delete: (_) async {},
          ),
        ),
      );
      const source = SourceInstance(
        id: 'device.sort',
        pluginId: 'device',
        name: 'Test folder',
        config: {'directoryUri': 'content://fixture/tree/root'},
      );
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const channel = MethodChannel('io.wowgallery.wowgallery/source_platform');
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'listDocuments');
        expect(call.arguments, {
          'root': 'content://fixture/tree/root',
          'uri': 'content://fixture/tree/root',
          'query': '',
          'offset': 60,
          'sort': 'natural_desc',
        });
        throw PlatformException(
          code: 'document_permission',
          message: 'Revoked grant',
        );
      });
      final denied = throwsA(
        isA<PluginExecutionException>().having(
          (e) => e.code,
          'code',
          'permission',
        ),
      );
      await expectLater(
        bridge.call(source, 'documents', {
          'sort': 'natural_desc',
          'cursor': {'offset': 60},
        }, CancelToken()),
        denied,
      );
      await expectLater(
        bridge.call(source.copyWith(config: {}), 'documents', {
          'sort': 'natural',
        }, CancelToken()),
        denied,
      );
    },
  );
}
