import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/library/host_database.dart';
import 'package:wowgallery/plugins/platform_bridge.dart';

import 'accepted_work_media_test.dart' show asset, fixture;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'a live cover still prefers saved media without a thumbnail token',
    () async {
      final (registry, platform, _) = await fixture(previews: true);
      final db = HostDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      registry.store.database = db;
      const uri = 'content://media/external/images/media/72';
      await db.upsertWorkLocalMedia(
        WorkLocalMediaBinding.create(
          workRef: asset.work,
          assetId: asset.id,
          localUri: uri,
          displayName: 'sample.png',
          mimeType: 'image/png',
        ),
      );
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final staged = <String>[];
      messenger.setMockMethodCallHandler(sourcePlatformChannel, (call) async {
        expect(call.method, 'stageSavedDownloadForViewer');
        staged.add(call.arguments['uri'] as String);
        return {'token': 'local', 'path': platform.file.path};
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(sourcePlatformChannel, null),
      );
      await registry.describe(registry.store.find('one'));
      await registry.gallery.setDisplay('one', 'previewQuality', 'original');
      final response = await registry.call('one', 'browse', {});
      final card = SourceWork.fromJson(
        'one',
        jsonMaps(response['items']).single,
      );
      final cover = registry.acceptedCard(card)!;
      registry.calls.clear();
      // SourceArtwork creates ThumbnailReadToken only for thumbnail quality.
      for (final quality in ['original', 'large']) {
        final ref = AssetRef(asset.work, asset.id, quality: quality);
        final local = await registry.mediaForWork(cover, ref);
        expect(local.path, platform.file.path);
      }
      expect(staged, [uri, uri]);
      expect(registry.calls, isEmpty);
      expect(platform.reads, 0);
    },
  );
}
