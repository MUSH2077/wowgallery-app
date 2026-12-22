import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/video_save_selection.dart';

SourceMediaCatalog catalog({
  String instance = 'fixture.one',
  String work = 'video:BV1h5QaY5EaH',
  String cid = '42',
  String codec = 'avc1.640028',
  String audioCodec = 'mp4a.40.2',
  bool silent = false,
  bool durationKnown = true,
}) => SourceMediaCatalog.fromJson({
  'workId': work,
  'assetId': cid,
  if (durationKnown) 'durationMs': 20000,
  'hasAudio': !silent,
  'videoFormats': [
    {
      'id': 'video-80',
      'kind': 'video',
      'profileId': 'q80',
      'mimeType': 'video/mp4',
      'codecs': codec,
      'width': 1920,
      'height': 1080,
    },
  ],
  'audioFormats': [
    if (!silent)
      {
        'id': 'audio-high',
        'kind': 'audio',
        'mimeType': 'audio/mp4',
        'codecs': audioCodec,
      },
  ],
}, ref: AssetRef(WorkRef(instance, work), cid));

void main() {
  test('saved format references cannot retain transport URLs', () {
    final source = catalog(work: 'https://media.example/video?token=private');
    expect(
      () => VideoSaveSelection.fromSelection(
        SourceMediaSelection.choose(
          source,
          videoId: 'video-80',
          audioId: 'audio-high',
        ),
      ),
      throwsFormatException,
    );
  });
  test(
    'a restored selection keeps exact tracks but grants no media access',
    () {
      final source = catalog();
      final saved = VideoSaveSelection.fromSelection(
        SourceMediaSelection.choose(
          source,
          videoId: 'video-80',
          audioId: 'audio-high',
        ),
      );
      final json =
          jsonDecode(jsonEncode(saved.toJson())) as Map<String, dynamic>;
      final restored = VideoSaveSelection.fromJson(json);
      final chosen = restored.choose(catalog());
      expect(chosen.video.id, 'video-80');
      expect(chosen.audio!.id, 'audio-high');
      expect(chosen.video.hdrType, isNull);
      expect(restored.variantId, saved.variantId);
      expect(jsonEncode(json), isNot(contains('http')));
      expect(jsonEncode(json), isNot(contains('cookie')));
      expect(jsonEncode(json), isNot(contains('account')));
      expect(saved.container, 'mp4');
    },
  );

  test('FLAC remains selected and requests MKV without AAC substitution', () {
    final source = catalog(audioCodec: 'fLaC');
    final saved = VideoSaveSelection.fromSelection(
      SourceMediaSelection.choose(
        source,
        videoId: 'video-80',
        audioId: 'audio-high',
      ),
    );
    expect(saved.choose(catalog(audioCodec: 'fLaC')).audio!.codecs, 'fLaC');
    expect(saved.container, 'mkv');
    expect(() => saved.choose(catalog()), throwsFormatException);
  });

  test('silent selections require current explicit source evidence', () {
    final source = catalog(silent: true);
    final saved = VideoSaveSelection.fromSelection(
      SourceMediaSelection.choose(source, videoId: 'video-80', audioId: null),
    );
    expect(saved.choose(catalog(silent: true)).audio, isNull);
    expect(() => saved.choose(catalog()), throwsFormatException);
  });

  for (final replacement in ['instance', 'work', 'cid', 'codec', 'duration']) {
    test('a restored selection refuses changed $replacement', () {
      final source = catalog();
      final saved = VideoSaveSelection.fromSelection(
        SourceMediaSelection.choose(
          source,
          videoId: 'video-80',
          audioId: 'audio-high',
        ),
      );
      final changed = catalog(
        instance: replacement == 'instance' ? 'fixture.two' : 'fixture.one',
        work: replacement == 'work'
            ? 'video:BV1xx411c7mD'
            : 'video:BV1h5QaY5EaH',
        cid: replacement == 'cid' ? '43' : '42',
        codec: replacement == 'codec' ? 'hev1.1.6.L120.90' : 'avc1.640028',
        durationKnown: replacement != 'duration',
      );
      expect(() => saved.choose(changed), throwsFormatException);
    });
  }
}
