import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

Map<String, dynamic> track(String kind) => {
  'id': kind == 'video' ? '80-avc' : '30280-aac',
  'resource': {
    'kind': 'http',
    'locator': 'https://media.example/$kind.m4s?expires=123',
    'mimeType': '$kind/mp4',
    'headers': {'Referer': 'https://player.example/'},
  },
  'codecs': kind == 'video' ? 'avc1.640028' : 'mp4a.40.2',
  'bandwidth': kind == 'video' ? 1500000 : 192000,
  'initializationRange': '0-999',
  'indexRange': '1000-1099',
  if (kind == 'video') ...{'width': 1920, 'height': 1080},
};

Map<String, dynamic> description() => {
  'kind': 'dash',
  'durationMs': 120000,
  'variantId': '80-avc-30280-aac',
  'video': track('video'),
  'audio': track('audio'),
};

void main() {
  test(
    'DASH backup resources remain bounded immutable mirrors of one track',
    () {
      final raw = track('video');
      final backup = <String, dynamic>{
        ...Map<String, dynamic>.from(raw['resource'] as Map),
        'locator': 'https://backup.example/video.m4s',
      };
      raw['backupResources'] = [backup];
      final parsed = SourceDashTrack.fromJson(raw);
      backup['locator'] = 'https://changed.example/video.m4s';
      expect(
        parsed.resource.locator,
        'https://media.example/video.m4s?expires=123',
      );
      expect(
        parsed.backupResources.single.locator,
        'https://backup.example/video.m4s',
      );
      expect(() => parsed.backupResources.clear(), throwsUnsupportedError);
    },
  );
  test('explicit unknown dynamic range never becomes a legacy SDR default', () {
    final unknown = description();
    (unknown['video'] as Map)['hdrType'] = null;
    expect(SourceDashMedia.fromJson(unknown).video.hdrType, isNull);
    expect(SourceDashMedia.fromJson(description()).video.hdrType, 'sdr');
  });
  test('DASH description preserves exact tracks and a stable selection', () {
    final media = SourceDashMedia.fromJson(description());
    expect(media.duration, const Duration(minutes: 2));
    expect(media.variantId, '80-avc-30280-aac');
    expect(media.video.codecs, 'avc1.640028');
    expect(media.audio!.resource.mimeType, 'audio/mp4');
    expect(
      media.video.resource.headers['Referer'],
      'https://player.example/',
    );
    expect(media.video.initializationRange, '0-999');
    expect(media.video.indexRange, '1000-1099');
  });

  test('DASH rejects malformed, mismatched or ambiguous track resources', () {
    final cases = <void Function(Map<String, dynamic>)>[
      (m) => m['kind'] = 'http',
      (m) => m['durationMs'] = 0,
      (m) => m['durationMs'] = 1.5,
      (m) => m['variantId'] = '../arbitrary',
      (m) => (m['video'] as Map)['codecs'] = 'avc1."/>&',
      (m) => (m['video'] as Map)['profileId'] = '',
      (m) => (m['audio'] as Map)['profileId'] = 'q80',
      (m) => (m['video'] as Map)['initializationRange'] = '10-0',
      (m) => (m['video'] as Map)['indexRange'] = '0-2000',
      (m) => (m['video'] as Map)['bandwidth'] = -1,
      (m) => (m['video'] as Map)['width'] = 0,
      (m) => (m['video'] as Map)['frameRate'] = '60/0',
      (m) => ((m['video'] as Map)['resource'] as Map)['kind'] = 'document',
      (m) => ((m['video'] as Map)['resource'] as Map)['locator'] =
          'file:///secret',
      (m) => ((m['video'] as Map)['resource'] as Map)['locator'] =
          'https://account:secret@media.example/video',
      (m) => m['video'] = track('audio'),
      (m) => m['audio'] = track('video'),
      (m) => m.remove('audio'),
      (m) => (m['video'] as Map)['backupResources'] = 'invalid',
      (m) => (m['video'] as Map)['backupResources'] = List.filled(
        9,
        <String, dynamic>{},
      ),
      (m) => (m['video'] as Map)['backupResources'] = [null],
      (m) => (m['video'] as Map)['backupResources'] = [
        (m['video'] as Map)['resource'],
      ],
      (m) =>
          (m['video'] as Map)['backupResources'] = [track('audio')['resource']],
      (m) => (m['video'] as Map)['backupResources'] = [
        {
          'kind': 'http',
          'mimeType': 'video/mp4',
          'locator': 'file:///not-a-mirror',
        },
      ],
    ];
    for (var i = 0; i < cases.length; i++) {
      final value = description();
      cases[i](value);
      expect(
        () => SourceDashMedia.fromJson(value),
        throwsFormatException,
        reason: 'Invalid input case $i',
      );
    }
    final silent = description()..remove('audio');
    silent['hasAudio'] = false;
    expect(SourceDashMedia.fromJson(silent).audio, isNull);
  });
}
