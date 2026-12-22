// Metadata fixtures adapted from mp4ff dfla_test.go / dec3_test.go at
// c32854b13def1229dbc1449b9b40d0341d8d022e (MIT).
// Copyright (c) 2019-2022 Edgeware AB, 2023- Eyevinn Technology AB.
// Copyright (c) 2015 Jean-François Bustarret.
// Full notice: client/assets/licenses/mp4ff-MIT.txt.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:random_access_source/random_access_source.dart';
import 'package:wowgallery/plugins/video_save_iso_audio_extensions.dart';
import 'package:wowgallery/plugins/video_save_iso_structure.dart';

Uint8List hex(String value) => Uint8List.fromList([
  for (var i = 0; i < value.length; i += 2)
    int.parse(value.substring(i, i + 2), radix: 16),
]);

const flacExample =
    '00000000800000221000100000000e0035630ac442f000a2b13ccfe8593b6367139498c2e06f9583a1fa';

Future<VideoSaveIsoFlacConfiguration> flac(
  Uint8List bytes, {
  int maxFieldBytes = 65536,
}) async {
  final (reader, box) = await fixture(
    'dfLa',
    bytes,
    maxFieldBytes: maxFieldBytes,
  );
  return VideoSaveIsoAudioExtensions.readFlac(reader, box);
}

Future<VideoSaveIsoEac3Configuration> eac3(
  Uint8List bytes, {
  int maxFieldBytes = 65536,
}) async {
  final (reader, box) = await fixture(
    'dec3',
    bytes,
    maxFieldBytes: maxFieldBytes,
  );
  return VideoSaveIsoAudioExtensions.readEac3(reader, box);
}

Matcher error(String code) =>
    isA<VideoSaveIsoException>().having((e) => e.code, 'code', code);

void additionalTests() {
  test('FLAC zero total MD5 and frame bounds stay unknown', () async {
    final config = await flac(
      hex('0000000080000022001000200000000000000bb8037000000000${'00' * 16}'),
    );
    expect(config.sampleRate, 48000);
    expect(config.channels, 2);
    expect(config.bitsPerSample, 24);
    expect(config.minimumFrameBytes, isNull);
    expect(config.maximumFrameBytes, isNull);
    expect(config.totalSamples, isNull);
    expect(config.pcmMd5, isNull);
  });
  test(
    'FLAC high-rate 32-bit eight-channel declarations retain 36-bit count',
    () async {
      final config = await flac(
        hex('0000000080000022001000200000000000002ee00fffffffffff${'00' * 16}'),
      );
      expect(config.sampleRate, 192000);
      expect(config.channels, 8);
      expect(config.bitsPerSample, 32);
      expect(config.totalSamples, 68719476735);
    },
  );
  test(
    'FLAC full 20-bit rate does not overflow a signed packed 64-bit read',
    () async {
      final config = await flac(
        hex('000000008000002200100020000000000000dbba003000000001${'00' * 16}'),
      );
      expect(config.sampleRate, 900000);
      expect(config.channels, 1);
      expect(config.bitsPerSample, 4);
      expect(config.totalSamples, 1);
    },
  );
  for (final index in [0, 3, 4, 7]) {
    test(
      'FLAC unknown version flags block type or length at byte $index is refused',
      () async {
        final bytes = hex(flacExample);
        bytes[index] ^= 1;
        await expectLater(
          flac(bytes),
          throwsA(error('audio_configuration_unsupported')),
        );
      },
    );
  }
  test(
    'FLAC absent last metadata flag is unsupported rather than ignoring blocks',
    () async {
      final bytes = hex(flacExample)..[4] = 0;
      await expectLater(
        flac(bytes),
        throwsA(error('audio_configuration_unsupported')),
      );
    },
  );
  test(
    'FLAC extra metadata or trailing bytes cannot be silently discarded',
    () async {
      await expectLater(
        flac(Uint8List.fromList([...hex(flacExample), 0])),
        throwsA(error('audio_configuration_unsupported')),
      );
    },
  );
  test('FLAC metadata and finite reader budgets are both enforced', () async {
    await expectLater(
      flac(hex(flacExample).sublist(0, 41)),
      throwsA(error('audio_configuration_invalid')),
    );
    await expectLater(
      flac(hex(flacExample), maxFieldBytes: 41),
      throwsA(error('limit')),
    );
  });
  for (final mutation in [
    'block_min',
    'block_order',
    'frame_order',
    'zero_rate',
    'bad_depth',
  ]) {
    test('FLAC invalid $mutation declaration is refused', () async {
      final bytes = hex(flacExample);
      switch (mutation) {
        case 'block_min':
          bytes[8] = 0;
          bytes[9] = 15;
        case 'block_order':
          bytes[10] = 0;
          bytes[11] = 16;
        case 'frame_order':
          bytes[12] = 1;
        case 'zero_rate':
          bytes[18] = 0;
          bytes[19] = 0;
          bytes[20] &= 0x0f;
        case 'bad_depth':
          bytes[20] &= 0xfe;
          bytes[21] &= 0x0f;
      }
      await expectLater(
        flac(bytes),
        throwsA(error('audio_configuration_invalid')),
      );
    });
  }
  test(
    'upstream EAC3 7.1 fixture exposes dependent map without summing presentations',
    () async {
      final config = await eac3(hex('0c00200f0202'));
      expect(config.substreams.single.dependentSubstreamCount, 1);
      expect(config.substreams.single.channelLocationMask, 2);
      expect(config.substreams.single.baseChannelCount, 6);
      expect(config.substreams.single.bedChannelCount, 8);
      expect(config.jocExtensionPresent, isFalse);
      expect(config.jocComplexity, isNull);
    },
  );
  for (var i = 0; i < 9; i++) {
    test(
      'EAC3 channel location bit $i preserves single or paired positions',
      () async {
        final bytes = hex('0c00200f0200');
        bytes[4] |= (1 << i) >> 8;
        bytes[5] = (1 << i) & 255;
        final config = await eac3(bytes);
        expect(
          config.substreams.single.bedChannelCount,
          [8, 8, 7, 7, 8, 8, 8, 7, 7][i],
        );
      },
    );
  }
  test('EAC3 replacement channel location is not counted twice', () async {
    final config = await eac3(hex('0c0020080204'));
    expect(config.substreams.single.audioCodingMode, 4);
    expect(config.substreams.single.baseChannelCount, 3);
    expect(config.substreams.single.bedChannelCount, 3);
  });
  test(
    'EAC3 associated substream zero explicitly requires external main-track mixing',
    () async {
      final config = await eac3(hex('0800208f00'));
      expect(config.substreams.single.associatedService, isTrue);
      expect(config.requiresExternalMixing, isTrue);
    },
  );
  test(
    'EAC3 independent presentations remain separate and list is bounded at eight',
    () async {
      final config = await eac3(hex('0807${'200400' * 8}'));
      expect(config.substreams, hasLength(8));
      expect(config.substreams.every((s) => s.bedChannelCount == 2), isTrue);
    },
  );
  for (final pair in [('600400', 44100), ('a00400', 32000)]) {
    test('EAC3 sample rate code resolves to ${pair.$2}', () async {
      expect((await eac3(hex('0800${pair.$1}'))).sampleRate, pair.$2);
    });
  }
  test(
    'EAC3 independent substreams must declare the same sample rate',
    () async {
      await expectLater(
        eac3(hex('0801200400600400')),
        throwsA(error('audio_configuration_invalid')),
      );
    },
  );
  for (final value in [
    '0800e00400',
    '0800220400',
    '0800200480',
    '0800200401',
    '08001e0400',
    '0800240400',
  ]) {
    test(
      'EAC3 unsupported version or rate and reserved fields $value are refused',
      () async {
        await expectLater(
          eac3(hex(value)),
          throwsA(error('audio_configuration_unsupported')),
        );
      },
    );
  }
  for (final value in [
    '0000200400',
    '0800200f1200',
    '0801200400',
    '0800200f02',
  ]) {
    test(
      'EAC3 invalid rate dependent count or truncated table $value is refused',
      () async {
        await expectLater(
          eac3(hex(value)),
          throwsA(error('audio_configuration_invalid')),
        );
      },
    );
  }
  for (final suffix in ['01', '00', '8110', '0100', '0111', '0001', '011000']) {
    test(
      'EAC3 unknown incomplete or out-of-range extension $suffix is refused',
      () async {
        await expectLater(
          eac3(hex('0800200f00$suffix')),
          throwsA(error('audio_configuration_unsupported')),
        );
      },
    );
  }
  test('EAC3 explicitly clear extension pair is not a JOC proof', () async {
    final config = await eac3(hex('0800200f000000'));
    expect(config.jocExtensionPresent, isFalse);
    expect(config.jocComplexity, isNull);
  });
  test(
    'EAC3 metadata and reader budgets cannot be bypassed by extra padding',
    () async {
      await expectLater(
        eac3(Uint8List(37)),
        throwsA(error('audio_configuration_unsupported')),
      );
      await expectLater(
        eac3(hex('1800200f000110'), maxFieldBytes: 6),
        throwsA(error('limit')),
      );
    },
  );
  test(
    'configuration readers reject wrong types and another readers box',
    () async {
      final (first, firstBox) = await fixture('dec3', hex('0800200400'));
      final (_, foreignBox) = await fixture('dec3', hex('0800200400'));
      await expectLater(
        VideoSaveIsoAudioExtensions.readFlac(first, firstBox),
        throwsA(error('audio_configuration_type')),
      );
      await expectLater(
        VideoSaveIsoAudioExtensions.readEac3(first, foreignBox),
        throwsA(error('foreign')),
      );
    },
  );
  test('revoked owner cannot start a configuration read', () async {
    var current = true;
    final (reader, box) = await fixture(
      'dfLa',
      hex(flacExample),
      checkCurrent: () {
        if (!current) throw StateError('revoked');
      },
    );
    current = false;
    await expectLater(
      VideoSaveIsoAudioExtensions.readFlac(reader, box),
      throwsStateError,
    );
  });
}

Future<(VideoSaveIsoBoxReader, VideoSaveIsoBox)> fixture(
  String type,
  Uint8List payload, {
  void Function()? checkCurrent,
  int maxFieldBytes = 65536,
}) async {
  final bytes = Uint8List(8 + payload.length);
  ByteData.sublistView(bytes).setUint32(0, bytes.length);
  bytes.setRange(4, 8, type.codeUnits);
  bytes.setRange(8, bytes.length, payload);
  final reader = await VideoSaveIsoBoxReader.open(
    BytesRASource(bytes),
    checkCurrent: checkCurrent ?? () {},
    maxFieldBytes: maxFieldBytes,
  );
  return (reader, (await reader.children(start: 0, end: bytes.length)).single);
}

void main() {
  additionalTests();
  test(
    'upstream EAC3 JOC fixture preserves declared extension complexity',
    () async {
      final (reader, box) = await fixture('dec3', hex('1800200f000110'));
      final config = await VideoSaveIsoAudioExtensions.readEac3(reader, box);
      expect(config.dataRateKbps, 768);
      expect(config.sampleRate, 48000);
      expect(config.substreams, hasLength(1));
      expect(config.substreams.single.bitstreamId, 16);
      expect(config.substreams.single.audioCodingMode, 7);
      expect(config.substreams.single.lfePresent, isTrue);
      expect(config.substreams.single.bedChannelCount, 6);
      expect(config.jocExtensionPresent, isTrue);
      expect(config.jocComplexity, 16);
      expect(config.requiresExternalMixing, isFalse);
      expect(
        config.configurationSha256,
        'fc79bcd5903ea2fb49313ecd93ec32bc5b13569316c145accd7ca0314e5c5dd7',
      );
      expect(() => config.substreams.clear(), throwsUnsupportedError);
    },
  );
  test(
    'upstream FLAC example exposes native STREAMINFO without claiming audio proof',
    () async {
      final (reader, box) = await fixture('dfLa', hex(flacExample));
      final config = await VideoSaveIsoAudioExtensions.readFlac(reader, box);
      expect(config.sampleRate, 44100);
      expect(config.channels, 2);
      expect(config.bitsPerSample, 16);
      expect(config.minimumBlockSamples, 4096);
      expect(config.maximumBlockSamples, 4096);
      expect(config.minimumFrameBytes, 14);
      expect(config.maximumFrameBytes, 13667);
      expect(config.totalSamples, 10662204);
      expect(config.pcmMd5, 'cfe8593b6367139498c2e06f9583a1fa');
      expect(
        config.configurationSha256,
        'eff9c5d658904afee5172a21359c2a51b973edabb5e028bd7d716b94d1edf220',
      );
      expect(
        config.nativeExtradataSha256,
        'bdc84ec0d5ea0791515ce405fdf1d78a0bc84ed7d5cdd2d61410df797700ac56',
      );
      expect(config.streamInfoSha256, config.nativeExtradataSha256);
    },
  );
}
