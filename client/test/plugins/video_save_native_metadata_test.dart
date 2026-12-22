import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/plugins/video_save_native_inspection.dart';
import 'package:wowgallery/plugins/video_save_packet_report.dart';

import 'video_save_native_inspection_test.dart'
    show CompletedProbe, flatPacket, hash, nativeError, testRoot;

// Shape emitted by the pinned wrapper's flat writer, not an Android receipt.
const videoMetadata =
    '''streams.stream.0.index=0
streams.stream.0.codec_name="h264"
streams.stream.0.profile="High"
streams.stream.0.codec_type="video"
streams.stream.0.codec_tag="0x0000"
streams.stream.0.width=160
streams.stream.0.height=90
streams.stream.0.sample_aspect_ratio="4:3"
streams.stream.0.pix_fmt="yuv420p10le"
streams.stream.0.level=40
streams.stream.0.color_range="tv"
streams.stream.0.color_space="bt2020nc"
streams.stream.0.color_transfer="smpte2084"
streams.stream.0.color_primaries="bt2020"
streams.stream.0.chroma_location="left"
streams.stream.0.field_order="progressive"
streams.stream.0.time_base="1/16384"
streams.stream.0.start_pts=0
streams.stream.0.duration_ts=524288
streams.stream.0.bits_per_raw_sample="10"
streams.stream.0.extradata_size=39
streams.stream.0.extradata_hash="SHA256:$hash"
format.nb_streams=2
format.format_name="matroska,webm"
''';

void main() {
  late Directory root;
  late File input;
  setUp(() async {
    root = await testRoot();
    input = await File('${root.path}/owned.mp4').writeAsBytes([1]);
  });
  tearDown(() => root.delete(recursive: true));

  VideoSaveNativeInspection inspect(
    String metadata, {
    VideoSaveStreamRole role = VideoSaveStreamRole.video,
  }) => VideoSaveNativeInspection.start(
    staging: root,
    file: input,
    role: role,
    expectedPackets: 1,
    maxReportBytes: VideoSaveNativeInspection.reportBudgetFor(1),
    checkCurrent: () {},
    executor: MetadataProbe(metadata),
  );

  test(
    'observes total tracks, container and bounded scalar declarations',
    () async {
      final job = inspect(videoMetadata);
      final report = await job.result;
      final value = report.metadata;
      expect(value.totalStreams, 2);
      expect(value.formatName, 'matroska,webm');
      expect(value.codecTag, '0x0000');
      expect(value.profile, 'High');
      expect(value.pixelFormat, 'yuv420p10le');
      expect(value.level, 40);
      expect(value.bitsPerRawSample, 10);
      expect(value.bitsPerSample, isNull);
      expect(value.colorRange, 'tv');
      expect(value.colorSpace, 'bt2020nc');
      expect(value.colorPrimaries, 'bt2020');
      expect(value.colorTransfer, 'smpte2084');
      expect(value.sampleAspectRatio?.numerator, 4);
      expect(value.sampleAspectRatio?.denominator, 3);
      expect(value.fieldOrder, 'progressive');
      expect(value.chromaLocation, 'left');
      expect(value.streamSideDataObserved, isFalse);
      expect(value.hdrSideDataSupported, isFalse);
      await job.close();
    },
  );

  test(
    'unspecified fields remain unknown instead of implying SDR or 1:1',
    () async {
      const raw =
          '$videoMetadata'
          'streams.stream.0.bits_per_sample=0\n';
      final job = inspect(
        raw
            .replaceFirst('"High"', '"unknown"')
            .replaceFirst('"yuv420p10le"', '"unknown"')
            .replaceFirst('level=40', 'level=-99')
            .replaceFirst('"4:3"', '"N/A"')
            .replaceFirst('"tv"', '"unknown"')
            .replaceFirst('"bt2020nc"', '"unknown"')
            .replaceFirst('"smpte2084"', '"unknown"')
            .replaceFirst('"bt2020"', '"unknown"')
            .replaceFirst('"left"', '"unspecified"')
            .replaceFirst('"progressive"', '"unknown"')
            .replaceFirst(
              'bits_per_raw_sample="10"',
              'bits_per_raw_sample="N/A"',
            ),
      );
      final value = (await job.result).metadata;
      expect(value.profile, isNull);
      expect(value.pixelFormat, isNull);
      expect(value.level, isNull);
      expect(value.bitsPerSample, isNull);
      expect(value.bitsPerRawSample, isNull);
      expect(value.sampleAspectRatio, isNull);
      expect(value.colorRange, isNull);
      expect(value.colorSpace, isNull);
      expect(value.colorPrimaries, isNull);
      expect(value.colorTransfer, isNull);
      expect(value.fieldOrder, isNull);
      expect(value.chromaLocation, isNull);
      await job.close();
    },
  );

  test(
    'missing legacy observations stay unknown and known level zero survives',
    () async {
      final job = inspect(
        videoMetadata
            .replaceFirst('level=40', 'level=0')
            .replaceFirst('format.nb_streams=2\n', '')
            .replaceFirst('format.format_name="matroska,webm"\n', '')
            .replaceFirst('streams.stream.0.sample_aspect_ratio="4:3"\n', ''),
      );
      final value = (await job.result).metadata;
      expect(value.totalStreams, isNull);
      expect(value.formatName, isNull);
      expect(value.sampleAspectRatio, isNull);
      expect(value.level, 0);
      await job.close();
    },
  );

  test(
    'retains reserved color labels without inventing a numeric CICP code',
    () async {
      final job = inspect(videoMetadata.replaceFirst('"bt2020"', '"reserved"'));
      expect((await job.result).metadata.colorPrimaries, 'reserved');
      await job.close();
    },
  );

  test(
    'retains MOV aliases, a bit-depth integer and fixed profile punctuation',
    () async {
      const raw =
          '$videoMetadata'
          'streams.stream.0.bits_per_sample=24\n';
      final job = inspect(
        raw
            .replaceFirst('"matroska,webm"', '"mov,mp4,m4a,3gp,3g2,mj2"')
            .replaceFirst('"High"', '"DTS 96/24"'),
      );
      final value = (await job.result).metadata;
      expect(value.formatName, 'mov,mp4,m4a,3gp,3g2,mj2');
      expect(value.profile, 'DTS 96/24');
      expect(value.bitsPerSample, 24);
      await job.close();
    },
  );

  test(
    'audio selection retains actual nonzero ordinal and unknown video properties',
    () async {
      final job = inspect('''streams.stream.0.index=1
streams.stream.0.codec_name="aac"
streams.stream.0.codec_type="audio"
streams.stream.0.codec_tag="0x6134706d"
streams.stream.0.profile="LC"
streams.stream.0.sample_rate="48000"
streams.stream.0.channels=2
streams.stream.0.bits_per_sample=0
streams.stream.0.time_base="1/48000"
format.nb_streams=2
format.format_name="mov,mp4,m4a,3gp,3g2,mj2"
''', role: VideoSaveStreamRole.audio);
      final value = (await job.result).metadata;
      expect(value.streamIndex, 1);
      expect(value.totalStreams, 2);
      expect(value.sampleRate, 48000);
      expect(value.channels, 2);
      expect(value.profile, 'LC');
      expect(value.bitsPerSample, isNull);
      expect(value.width, isNull);
      expect(value.pixelFormat, isNull);
      expect(value.sampleAspectRatio, isNull);
      await job.close();
    },
  );

  test('reserves distinct packet, metadata and phase journal budgets', () {
    expect(VideoSaveNativeInspection.metadataMaxBytes, 4096);
    expect(VideoSaveNativeInspection.packetMaxBytes, 512);
    expect(VideoSaveNativeInspection.journalReserveBytes, 2048);
    expect(VideoSaveNativeInspection.reportBudgetFor(1), 5120);
    expect(VideoSaveNativeInspection.stagingBudgetFor(1), 7168);
    expect(VideoSaveNativeInspection.reportBudgetFor(1048575), 536875008);
    expect(VideoSaveNativeInspection.stagingBudgetFor(1048575), 536877056);
  });

  test('oversized native metadata fails before any packet work', () async {
    final job = inspect('$videoMetadata${List.filled(4096, 'X').join()}\n');
    await expectLater(job.result, throwsA(nativeError('output_bounds')));
    await job.close();
  });

  for (final entry in <String, String>{
    'unselected second stream':
        '$videoMetadata'
        'streams.stream.1.index=1\n',
    'program child':
        '$videoMetadata'
        'programs.program.0.streams.stream.0.index=0\n',
    'HDR side data':
        '$videoMetadata'
        'streams.stream.0.side_data_list.side_data.0.max_luminance="1000/1"\n',
    'tag child':
        '$videoMetadata'
        'format.tags.title="arbitrary"\n',
    'filename':
        '$videoMetadata'
        'format.filename="file:/other.mp4"\n',
    'duplicate scalar':
        '$videoMetadata'
        'streams.stream.0.width=160\n',
    'duplicate count':
        '$videoMetadata'
        'format.nb_streams=2\n',
    'missing format name': videoMetadata.replaceFirst(
      'format.format_name="matroska,webm"\n',
      '',
    ),
    'missing total count': videoMetadata.replaceFirst(
      'format.nb_streams=2\n',
      '',
    ),
    'zero count': videoMetadata.replaceFirst('nb_streams=2', 'nb_streams=0'),
    'unknown count': videoMetadata.replaceFirst(
      'nb_streams=2',
      'nb_streams="N/A"',
    ),
    'negative count': videoMetadata.replaceFirst(
      'nb_streams=2',
      'nb_streams=-1',
    ),
    'leading-zero count': videoMetadata.replaceFirst(
      'nb_streams=2',
      'nb_streams=02',
    ),
    'unlisted format': videoMetadata.replaceFirst(
      '"matroska,webm"',
      '"mpegts"',
    ),
    'too-short tag': videoMetadata.replaceFirst('"0x0000"', '"0x000"'),
    'too-long tag': videoMetadata.replaceFirst('"0x0000"', '"0x100000000"'),
    'nonhex tag': videoMetadata.replaceFirst('"0x0000"', '"0xZ000"'),
    'zero SAR': videoMetadata.replaceFirst('"4:3"', '"0:1"'),
    'negative SAR': videoMetadata.replaceFirst('"4:3"', '"-1:1"'),
    'zero SAR denominator': videoMetadata.replaceFirst('"4:3"', '"1:0"'),
    'noninteger SAR': videoMetadata.replaceFirst('"4:3"', '"1.5:1"'),
    'fraction SAR delimiter': videoMetadata.replaceFirst('"4:3"', '"4/3"'),
    'profile escape': videoMetadata.replaceFirst('"High"', '"High\\n"'),
  }.entries) {
    test('refuses ${entry.key}', () async {
      final job = inspect(entry.value);
      await expectLater(
        job.result,
        throwsA(
          anyOf(
            nativeError('metadata_structure'),
            isA<VideoSavePacketException>().having(
              (e) => e.code,
              'code',
              'packet_structure',
            ),
          ),
        ),
      );
      await job.close();
    });
  }

  for (final entry in <String, String>{
    'total overflow': videoMetadata.replaceFirst(
      'nb_streams=2',
      'nb_streams=4294967296',
    ),
    'index beyond count': videoMetadata.replaceFirst('index=0', 'index=2'),
    'SAR numerator overflow': videoMetadata.replaceFirst(
      '"4:3"',
      '"2147483648:1"',
    ),
    'SAR denominator overflow': videoMetadata.replaceFirst(
      '"4:3"',
      '"1:2147483648"',
    ),
    'negative bit depth': videoMetadata.replaceFirst('"10"', '"-1"'),
    'bit depth overflow': videoMetadata.replaceFirst('"10"', '"2147483648"'),
    'negative known level': videoMetadata.replaceFirst('level=40', 'level=-1'),
    'level overflow': videoMetadata.replaceFirst(
      'level=40',
      'level=2147483648',
    ),
  }.entries) {
    test('rejects numeric bounds ${entry.key}', () async {
      final job = inspect(entry.value);
      await expectLater(job.result, throwsA(nativeError('metadata_bounds')));
      await job.close();
    });
  }

  for (final entry in <String, String>{
    'range': videoMetadata.replaceFirst('"tv"', '"extended"'),
    'matrix': videoMetadata.replaceFirst('"bt2020nc"', '"future"'),
    'primaries': videoMetadata.replaceFirst('"bt2020"', '"vgamut"'),
    'transfer': videoMetadata.replaceFirst('"smpte2084"', '"vlog"'),
    'field order': videoMetadata.replaceFirst('"progressive"', '"mixed"'),
    'chroma location': videoMetadata.replaceFirst('"left"', '"middle"'),
  }.entries) {
    test('unknown ${entry.key} vocabulary remains unsupported', () async {
      final job = inspect(entry.value);
      await expectLater(
        job.result,
        throwsA(nativeError('unsupported_metadata_value')),
      );
      await job.close();
    });
  }
}

class MetadataProbe implements VideoSaveProbeExecutor {
  MetadataProbe(this.metadata);
  final String metadata;
  @override
  Future<VideoSaveProbeExecution> start(List<String> arguments) async {
    final output = File(arguments[arguments.indexOf('-o') + 1]);
    await output.writeAsString(
      arguments[arguments.indexOf('-show_entries') + 1].startsWith('packet=')
          ? flatPacket
          : metadata,
    );
    return CompletedProbe();
  }
}
