import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

void main() {
  test('download-only variants are independent of playback', () {
    final v = SourceMediaVariant.fromJson({
      'id': 'original',
      'mimeType': 'video/webm',
      'purposes': ['download'],
    });
    expect(v.playable, false);
    expect(v.downloadable, true);
  });
  test('old sources remain image-only; optional playback is explicit', () {
    final old = SourceDescription.fromJson({
      'operations': ['resolveMedia'],
    });
    expect(old.playback.supported, false);
    final current = SourceDescription.fromJson({
      'operations': ['resolveMedia'],
      'playback': {
        'containers': ['video/mp4', 'video/webm', 'application/x-mpegURL'],
      },
    });
    expect(current.playback.containers, ['video/mp4', 'video/webm']);
    expect(current.playback.supported, true);
  });
  test('media variants retain real labels and optional audio semantics', () {
    final media = SourceMediaItem.fromJson({
      'id': 'v',
      'mediaKind': 'video',
      'loop': true,
      'hasAudio': false,
      'durationMs': 1200,
      'variants': [
        {
          'id': 'mp4-low',
          'mimeType': 'video/mp4',
          'purposes': ['playback', 'download'],
          'bitRate': 256000,
        },
        {
          'id': 'hls',
          'mimeType': 'application/x-mpegURL',
          'purposes': ['playback'],
        },
      ],
    });
    expect(media.hasAudio, false);
    expect(media.loop, true);
    expect(media.playableVariants.map((v) => v.id), ['mp4-low']);
    expect(SourceMediaItem.fromJson({'id': 'old'}).hasAudio, isNull);
  });
  test(
    'variant is optional and does not change legacy asset serialization',
    () {
      const work = WorkRef('instance', 'work');
      expect(
        const AssetRef(work, 'asset').toJson().containsKey('variantId'),
        false,
      );
      expect(
        const AssetRef(
          work,
          'asset',
          variantId: 'mp4-low',
        ).toJson()['variantId'],
        'mp4-low',
      );
    },
  );
}
