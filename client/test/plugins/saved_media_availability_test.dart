import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/source_downloads.dart';
import 'package:wowgallery/plugins/saved_media_availability.dart';
import 'package:wowgallery/plugins/platform_bridge.dart';
import 'package:wowgallery/plugins/gallery_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('card scopes cannot replace instance quality or reader preferences', () {
    expect(
      GalleryPreferences.cardOverrides({
        ...GalleryPreferences.defaults,
        'layout': 'list',
        'coverFit': 'contain',
      }),
      isNot(contains('previewQuality')),
    );
    expect(
      GalleryPreferences.cardOverrides({
        'readerMode': 'rtl',
        'coverFit': 'contain',
      }),
      {'coverFit': 'contain'},
    );
  });
  test(
    'legacy combined switch migrates once and granular switches remain independent',
    () {
      final migrated = GalleryPreferences.normalize({'showBadges': false});
      expect(migrated['showLocalStatus'], false);
      expect(migrated['showSourceBadge'], false);
      expect(migrated['showMediaBadges'], false);
      expect(migrated.containsKey('showBadges'), false);
      expect(
        GalleryPreferences.normalize({
          ...migrated,
          'showLocalStatus': true,
        })['showLocalStatus'],
        true,
      );
    },
  );
  test(
    'saved badges require a successful accessible file and refresh after external deletion',
    () async {
      final directory = await Directory.systemTemp.createTemp('saved-status-');
      addTearDown(() => directory.delete(recursive: true));
      final file = await File('${directory.path}/saved.jpg').writeAsBytes([1]);
      const work = WorkRef('one', 'work');
      final records = <SourceDownload>[
        SourceDownload(
          id: 'saved',
          ref: const AssetRef(work, 'a'),
          fileName: 'saved.jpg',
          mimeType: 'image/jpeg',
          status: 'completed',
          localUri: file.path,
        ),
        SourceDownload(
          id: 'failed',
          ref: const AssetRef(WorkRef('two', 'work'), 'a'),
          fileName: 'saved.jpg',
          mimeType: 'image/jpeg',
          status: 'failed',
          localUri: file.path,
        ),
      ];
      final state = SavedMediaAvailability(() => records);
      addTearDown(state.dispose);
      await state.refresh(force: true);
      expect(state.contains(work), true);
      expect(state.contains(const WorkRef('two', 'work')), false);
      await file.delete();
      await state.refresh(force: true);
      expect(state.contains(work), false);
    },
  );
  test(
    'content access is batched once across cards and progress changes',
    () async {
      var calls = 0;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(sourcePlatformChannel, (call) async {
        expect(call.method, 'accessibleSavedMedia');
        calls++;
        return ['content://media/images/1'];
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(sourcePlatformChannel, null),
      );
      final records = [
        for (var i = 1; i <= 2; i++)
          SourceDownload(
            id: '$i',
            ref: AssetRef(WorkRef('one', '$i'), 'a'),
            fileName: 'saved.jpg',
            mimeType: 'image/jpeg',
            status: 'completed',
            localUri: 'content://media/images/$i',
          ),
      ];
      final state = SavedMediaAvailability(() => records);
      addTearDown(state.dispose);
      await Future<void>.delayed(Duration.zero);
      await state.refresh();
      expect(calls, 1);
      expect(state.contains(const WorkRef('one', '1')), true);
      expect(state.contains(const WorkRef('one', '2')), false);
    },
  );
}
