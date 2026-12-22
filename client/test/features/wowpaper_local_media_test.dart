import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/wowpaper/wallpaper_local_media.dart';
import 'package:wowgallery/plugins/source_downloads.dart';
import 'package:wowgallery/plugins/video_save_selection.dart';

import '../plugins/video_save_selection_test.dart' show catalog;

void main() {
  const work = WorkRef('source', 'work');
  const asset = AssetRef(work, 'page-2');
  const other = AssetRef(work, 'page-1');
  const saved = 'content://media/external/images/media/18';
  SourceDownload download(
    AssetRef ref,
    String? uri, {
    String status = 'completed',
    bool video = false,
  }) => SourceDownload(
    id: 'download',
    ref: ref,
    fileName: video ? 'video.mp4' : 'image.jpg',
    mimeType: video ? 'video/mp4' : 'image/jpeg',
    localUri: uri,
    status: status,
  );

  test('only a completed save for the exact page is eligible', () {
    expect(
      wallpaperSavedMedia(asset, [
        download(other, saved),
        download(asset, saved, status: 'running'),
        download(asset, 'file:///cache/source-123'),
        download(asset, 'https://example.test/image.jpg'),
      ], video: false),
      isNull,
    );
    expect(
      wallpaperSavedMedia(asset, [
        download(asset, saved),
      ], video: false)?.localUri,
      saved,
    );
  });

  test('two different saved files do not implicitly select a version', () {
    expect(
      wallpaperSavedMedia(asset, [
        download(asset, saved),
        download(asset, 'content://media/external/images/media/19'),
      ], video: false),
      isNull,
    );
  });

  test('an explicit video rendition requires a matching completed save', () {
    const selected = AssetRef(work, 'video', variantId: '720p');
    const other = AssetRef(work, 'video', variantId: '480p');
    const savedVideo = 'content://media/external/video/media/17';
    final wrong = download(other, savedVideo, video: true);
    expect(wallpaperSavedMedia(selected, [wrong], video: true), isNull);
    expect(
      wallpaperSavedMedia(const AssetRef(work, 'video'), [wrong], video: true),
      same(wrong),
    );
    final matching = download(selected, savedVideo, video: true);
    expect(
      wallpaperSavedMedia(selected, [wrong, matching], video: true),
      same(matching),
    );
  });

  test('structured video matches the durable saved track choice', () {
    SourceMediaSelection choose(SourceMediaCatalog current) =>
        SourceMediaSelection.choose(
          current,
          videoId: 'video-80',
          audioId: 'audio-high',
        );
    final selected = choose(catalog());
    final second = choose(catalog(audioCodec: 'flac'));
    final ref = selected.catalog.ref;
    final active = AssetRef(ref.work, ref.id, variantId: 'controller-key');
    SourceDownload savedChoice(SourceMediaSelection choice, int id) => download(
      AssetRef(
        ref.work,
        ref.id,
        variantId: VideoSaveSelection.fromSelection(choice).variantId,
      ),
      'content://media/external/video/media/$id',
      video: true,
    );
    final matching = savedChoice(selected, 17);
    final wrong = savedChoice(second, 18);
    expect(
      wallpaperSavedMedia(active, [wrong], video: true, selection: selected),
      isNull,
    );
    expect(
      wallpaperSavedMedia(
        active,
        [wrong, matching],
        video: true,
        selection: selected,
      ),
      same(matching),
    );
    expect(
      wallpaperSavedMedia(
        active,
        [matching],
        video: true,
        selection: choose(catalog(durationKnown: false)),
      ),
      isNull,
    );
  });
}
