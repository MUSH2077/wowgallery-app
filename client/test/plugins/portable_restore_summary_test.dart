import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/plugins/source_backup.dart';
import 'package:wowgallery/plugins/source_downloads.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import '../features/source_host_test.dart' show fixture;

void main() {
  test(
    'migration distinguishes skipped preferences, missing plugins and existing files',
    () {
      final preview = SourceRestoreSummary.fromNormalized(
        {
          'sources': {
            'instances': [
              for (var i = 0; i < 13; i++)
                {'pluginId': i == 0 ? 'absent' : 'sample'},
            ],
          },
          'downloads': [
            for (var i = 0; i < 8; i++) {'id': 'd$i', 'status': 'completed'},
            {'id': 'd1'},
          ],
          'preferences': {
            'galleryPresentation': {},
            'theme': 1,
            for (var i = 0; i < 4; i++) 'future$i': 'secret',
          },
        },
        supportedPreferences: {'theme'},
        enabledPlugins: {'sample'},
        existingDownloads: {'d1'},
      );
      expect(
        [
          preview.sources,
          preview.preferences,
          preview.skipped,
          preview.missingPlugins,
          preview.paused,
          preview.existing,
        ],
        [13, 2, 4, 1, 7, 1],
      );
    },
  );
  test(
    'repeated import keeps existing records and only creates paused references',
    () async {
      final registry = await fixture();
      final store = SourceDownloadStore(registry.store.preferences);
      final source = SourceBackup(registry.store, store);
      final data = source.export({});
      data['downloads'] = [
        for (var i = 0; i < 8; i++)
          SourceDownload(
            id: 'item-$i',
            ref: AssetRef(WorkRef('sample.one', 'work-$i'), 'image'),
            fileName: 'demo.png',
            mimeType: 'image/png',
            status: 'completed',
          ).toJson(),
      ];
      expect(await source.import(data), 8);
      expect(await source.import(data), 0);
      expect(store.load(), hasLength(8));
      expect(
        store.load().every((d) => d.status == 'paused' && d.localUri == null),
        isTrue,
      );
    },
  );
}
