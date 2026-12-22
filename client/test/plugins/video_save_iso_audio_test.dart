import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/plugins/video_save_iso_audio.dart';
import 'package:wowgallery/plugins/video_save_iso_structure.dart';

void main() {
  test('AAC inspection reads padded descriptor sizes used by MP4 writers', () {
    final config = VideoSaveAacConfiguration.readEsds(
      _esds([0x11, 0x88], padded: true),
    );
    expect([config.sampleRate, config.channels], [48000, 1]);
  });
  for (final scenario in [
    ('external ES descriptor', 8, 0x40, 'codec_unsupported'),
    ('unknown object type', 11, 0x66, 'codec_unsupported'),
    ('unknown stream type', 12, 0x11, 'codec_unsupported'),
    ('wrong descriptor size', 5, 0x7f, 'codec_structure'),
    ('wrong full-box version', 0, 1, 'codec_structure'),
  ]) {
    test('AAC inspection refuses ${scenario.$1}', () {
      final bytes = _esds([0x12, 0x10])..[scenario.$2] = scenario.$3;
      expect(
        () => VideoSaveAacConfiguration.readEsds(bytes),
        throwsA(
          isA<VideoSaveIsoException>().having(
            (e) => e.code,
            'code',
            scenario.$4,
          ),
        ),
      );
    });
  }
  for (final asc in <List<int>>[
    [],
    [0x12],
    [0x12, 0x00],
    [0x7a, 0x10],
    [0x12, 0x10, 1],
    [0x11, 0x88, 0x56, 0xe5, 0x80],
  ]) {
    test('AAC inspection refuses unsupported or truncated ASC $asc', () {
      expect(
        () => VideoSaveAacConfiguration.readEsds(_esds(asc)),
        throwsA(isA<VideoSaveIsoException>()),
      );
    });
  }
  test('AAC inspection bounds descriptor metadata before parsing', () {
    expect(
      () => VideoSaveAacConfiguration.readEsds(Uint8List(4097)),
      throwsA(
        isA<VideoSaveIsoException>().having((e) => e.code, 'code', 'limit'),
      ),
    );
  });
  test('AAC inspection accepts the explicit absent-SBR sync extension', () {
    final config = VideoSaveAacConfiguration.readEsds(
      _esds([0x11, 0x88, 0x56, 0xe5, 0x00]),
    );
    expect(config.sampleRate, 48000);
    expect(config.channels, 1);
    expect(config.codecs, 'mp4a.40.2');
  });
  test('AAC inspection reads a bounded LC stereo decoder configuration', () {
    // ISO decoder descriptors and a 44.1 kHz stereo AAC-LC ASC. Metadata only;
    // no invented compressed samples or native decoding claim.
    final config = VideoSaveAacConfiguration.readEsds(_esds([0x12, 0x10]));
    expect(config.codecs, 'mp4a.40.2');
    expect(config.sampleRate, 44100);
    expect(config.channels, 2);
    expect(config.samplesPerFrame, 1024);
  });
}

Uint8List _esds(List<int> asc, {bool padded = false}) {
  List<int> descriptor(int tag, List<int> body) => [
    tag,
    if (padded) ...[0x80, 0x80, 0x80],
    body.length,
    ...body,
  ];
  final decoder = descriptor(4, [
    0x40,
    0x15,
    0,
    0,
    0,
    0,
    1,
    0xf4,
    0,
    0,
    1,
    0xf4,
    0,
    ...descriptor(5, asc),
  ]);
  return Uint8List.fromList([
    0,
    0,
    0,
    0,
    ...descriptor(3, [
      0,
      1,
      0,
      ...decoder,
      ...descriptor(6, [2]),
    ]),
  ]);
}
