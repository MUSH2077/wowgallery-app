import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:random_access_source/random_access_source.dart';
import 'package:wowgallery/plugins/video_save_matroska.dart';
import 'package:wowgallery/plugins/video_save_packet_comparison.dart';
import 'package:wowgallery/plugins/video_save_packet_report.dart';
import 'video_save_matroska_test.dart'
    show avcTrack, ebmlHeader, element, f, text, u;

Future<VideoSaveMatroskaPacketTiming> blockTiming({
  int? defaultNs = 16666666,
  int? explicitMs,
  bool flac = false,
}) async {
  VideoSaveMatroskaSample? sample;
  final result = await VideoSaveMatroskaInspection.walkSamples(
    BytesRASource(
      Uint8List.fromList([
        ...ebmlHeader(),
        ...element(0x18538067, [
          ...element(0x1549a966, u(0x2ad7b1, 1000000)),
          ...element(
            0x1654ae6b,
            flac
                ? element(0xae, [
                    ...u(0xd7, 1),
                    ...u(0x73c5, 123),
                    ...u(0x83, 2),
                    ...u(0x9c, 0),
                    ...text(0x86, 'A_FLAC'),
                    ...element(0x63a2, [
                      ...'fLaC'.codeUnits,
                      0x80,
                      0,
                      0,
                      34,
                      ...List.filled(34, 0),
                    ]),
                    ...element(0xe1, [...f(0xb5, 44100, 8), ...u(0x9f, 1)]),
                  ])
                : avcTrack(
                    extra: [
                      ...u(0x9c, 0),
                      if (defaultNs != null) ...u(0x23e383, defaultNs),
                    ],
                  ),
          ),
          ...element(0x1f43b675, [
            ...u(0xe7, 0),
            ...element(0xa0, [
              ...element(0xa1, [0x81, 0, 33, 0, 1, 2, 3, 4]),
              if (explicitMs != null) ...u(0x9b, explicitMs),
            ]),
          ]),
        ]),
      ]),
    ),
    checkCurrent: () {},
    onSample: (value) {
      sample = value;
    },
  );
  return VideoSaveMatroskaPacketTiming.fromSample(
    sample!,
    result.inspection.tracks.single,
  );
}

Future<VideoSavePacket> packet({
  int stream = 0,
  int? pts = 3003,
  int? dts = 0,
  int? duration = 3003,
  int size = 4,
  String flags = 'K__',
  String? hash,
}) async => (await VideoSavePacketReport.read(
  Stream.value(
    utf8.encode(
      'packet|stream_index=$stream|pts=${pts ?? 'N/A'}|dts=${dts ?? 'N/A'}|duration=${duration ?? 'N/A'}|size=$size|pos=128|flags=$flags|data_hash=SHA256:${hash ?? 'a' * 64}\n',
    ),
  ),
  checkCurrent: () {},
  maxPackets: 1,
  maxBytes: 1024,
).toList()).single;

VideoSavePacketComparison comparison({
  String container = 'mp4',
  SourceMediaKind kind = SourceMediaKind.video,
  int count = 1,
  int inputNum = 1,
  int inputDen = 90000,
  int outputNum = 1,
  int outputDen = 180000,
  void Function()? check,
}) => VideoSavePacketComparison(
  expectedPackets: count,
  inputStreamIndex: 0,
  outputStreamIndex: 1,
  inputTimeBaseNumerator: inputNum,
  inputTimeBaseDenominator: inputDen,
  outputTimeBaseNumerator: outputNum,
  outputTimeBaseDenominator: outputDen,
  container: container,
  kind: kind,
  checkCurrent: check ?? () {},
);

void main() {
  test(
    'MKV omitted BlockDuration binds exact source nanosecond default and demux floor rather than nearest',
    () async {
      final pair = comparison(container: 'mkv', outputDen: 1000);
      pair.add(
        await packet(duration: 1500),
        await packet(stream: 1, pts: 33, dts: null, duration: 16),
        matroskaTiming: await blockTiming(),
      );
      final evidence = pair.finish();
      expect(evidence.matroskaPresentationEndMilliseconds, 50);
      expect(evidence.output.packetCount, 1);
    },
  );
  test(
    'MKV AAC-like 1024/24000 duration follows the same raw default rule with an independent writer end',
    () async {
      final pair = comparison(
        container: 'mkv',
        kind: SourceMediaKind.audio,
        inputDen: 24000,
        outputDen: 1000,
      );
      pair.add(
        await packet(pts: 792, dts: 792, duration: 1024),
        await packet(stream: 1, pts: 33, dts: 33, duration: 42),
        matroskaTiming: await blockTiming(defaultNs: 42666666),
      );
      expect(pair.finish().matroskaPresentationEndMilliseconds, 76);
    },
  );
  test(
    'MKV explicit BlockDuration retains nearest rescaled original duration',
    () async {
      final pair = comparison(container: 'mkv', outputDen: 1000);
      pair.add(
        await packet(duration: 1500),
        await packet(stream: 1, pts: 33, dts: null, duration: 17),
        matroskaTiming: await blockTiming(explicitMs: 17),
      );
      expect(pair.finish().matroskaPresentationEndMilliseconds, 50);
    },
  );
  test(
    'MKV FLAC frame duration uses the demuxer floor without a stored duration',
    () async {
      final timing = await blockTiming(flac: true);
      final input = await packet(pts: 1455, dts: 1455, duration: 4096);
      for (final duration in [92, 93]) {
        final pair = comparison(
          container: 'mkv',
          kind: SourceMediaKind.audio,
          inputDen: 44100,
          outputDen: 1000,
        );
        final output = await packet(
          stream: 1,
          pts: 33,
          dts: 33,
          duration: duration,
        );
        if (duration == 92) {
          pair.add(input, output, matroskaTiming: timing);
          expect(pair.finish().matroskaPresentationEndMilliseconds, 126);
        } else {
          expect(
            () => pair.add(input, output, matroskaTiming: timing),
            throwsA(
              isA<VideoSavePacketException>().having(
                (error) => error.code,
                'code',
                'packet_clock_changed',
              ),
            ),
          );
        }
      }
    },
  );
  for (final (name, defaultNs, explicitMs, outputDuration)
      in <(String, int?, int?, int)>[
        ('changed raw default', 16666667, null, 16),
        ('unknown raw duration', null, null, 17),
        ('nearest instead of demux floor', 16666666, null, 17),
        ('changed explicit duration', 16666666, 16, 16),
        ('native duration differs from block', 16666666, 17, 16),
      ]) {
    test('MKV rejects $name without a general millisecond tolerance', () async {
      final pair = comparison(container: 'mkv', outputDen: 1000);
      final input = await packet(duration: 1500);
      final output = await packet(
        stream: 1,
        pts: 33,
        dts: null,
        duration: outputDuration,
      );
      final timing = await blockTiming(
        defaultNs: defaultNs,
        explicitMs: explicitMs,
      );
      expect(
        () => pair.add(input, output, matroskaTiming: timing),
        throwsA(isA<VideoSavePacketException>()),
      );
      expect(pair.finish, throwsA(isA<VideoSavePacketException>()));
    });
  }
  test(
    'stream copy preserves packet identity and exact rational clocks across stream indices',
    () async {
      final pair = comparison();
      pair.add(
        await packet(),
        await packet(stream: 1, pts: 6006, dts: 0, duration: 6006),
      );
      final result = pair.finish();
      expect(
        result.input.payloadSequenceSha256,
        result.output.payloadSequenceSha256,
      );
      expect(result.output.packetCount, 1);
      expect(result.unknownOutputDts, 0);
    },
  );
  test(
    'exact checks retain negative priming and large products without integer overflow',
    () async {
      final negative = comparison();
      negative.add(
        await packet(pts: -1024, dts: -1024),
        await packet(stream: 1, pts: -2048, dts: -2048, duration: 6006),
      );
      negative.finish();
      final large = comparison(
        inputNum: 2147483647,
        inputDen: 2147483646,
        outputNum: 2147483647,
        outputDen: 2147483646,
      );
      large.add(
        await packet(pts: 9007199254740900, dts: 9007199254740890),
        await packet(stream: 1, pts: 9007199254740900, dts: 9007199254740890),
      );
      large.finish();
    },
  );
  test(
    'MKV permits only the pinned nearest millisecond quantization and explicit unstored video DTS',
    () async {
      final pair = comparison(container: 'mkv', outputDen: 1000);
      pair.add(
        await packet(dts: -3003),
        await packet(stream: 1, pts: 33, dts: null, duration: 33),
      );
      expect(pair.finish().unknownOutputDts, 1);
    },
  );
  test(
    'millisecond ties round away from zero, including negative timestamps',
    () async {
      final pair = comparison(container: 'mkv', outputDen: 1000);
      pair.add(
        await packet(pts: -45, dts: -45, duration: 45),
        await packet(stream: 1, pts: -1, dts: -1, duration: 1),
      );
      pair.finish();
    },
  );
  for (final field in [
    'payload',
    'size',
    'stream',
    'key',
    'discard',
    'corrupt',
    'pts',
    'dts',
    'duration',
    'unknown-pts',
    'unknown-dts',
    'unknown-duration',
    'zero-duration',
  ]) {
    test(
      'MP4 refuses a changed or unknown $field and cannot finish afterwards',
      () async {
        final pair = comparison();
        final output = await packet(
          stream: field == 'stream' ? 2 : 1,
          pts: field == 'unknown-pts'
              ? null
              : field == 'pts'
              ? 6007
              : 6006,
          dts: field == 'unknown-dts'
              ? null
              : field == 'dts'
              ? 1
              : 0,
          duration: field == 'unknown-duration'
              ? null
              : field == 'zero-duration'
              ? 0
              : field == 'duration'
              ? 6005
              : 6006,
          size: field == 'size' ? 5 : 4,
          hash: field == 'payload' ? 'b' * 64 : null,
          flags: switch (field) {
            'key' => '___',
            'discard' => 'KD_',
            'corrupt' => 'K_C',
            _ => 'K__',
          },
        );
        final input = await packet();
        expect(
          () => pair.add(input, output),
          throwsA(isA<VideoSavePacketException>()),
        );
        expect(pair.finish, throwsA(isA<VideoSavePacketException>()));
      },
    );
  }
  test(
    'MKV does not grant an arbitrary one tick tolerance or guess a timeline shift',
    () async {
      final input = await packet();
      for (final ticks in [32, 34, 1033]) {
        final pair = comparison(container: 'mkv', outputDen: 1000);
        final output = await packet(
          stream: 1,
          pts: ticks,
          dts: 0,
          duration: 33,
        );
        expect(
          () => pair.add(input, output),
          throwsA(isA<VideoSavePacketException>()),
        );
      }
    },
  );
  test(
    'unknown audio DTS, a nonmillisecond MKV clock and foreign container remain unsupported',
    () async {
      final pair = comparison(
        container: 'mkv',
        kind: SourceMediaKind.audio,
        outputDen: 1000,
      );
      final input = await packet();
      final output = await packet(stream: 1, pts: 33, dts: null, duration: 33);
      expect(
        () => pair.add(input, output),
        throwsA(isA<VideoSavePacketException>()),
      );
      expect(
        () => comparison(container: 'mkv'),
        throwsA(isA<VideoSavePacketException>()),
      );
      expect(
        () => comparison(container: 'other'),
        throwsA(isA<VideoSavePacketException>()),
      );
    },
  );
  test(
    'missing, extra and reused packet sequences cannot be accepted',
    () async {
      expect(comparison().finish, throwsA(isA<VideoSavePacketException>()));
      final input = await packet();
      final output = await packet(stream: 1, pts: 6006, duration: 6006);
      final extra = comparison();
      extra.add(input, output);
      expect(
        () => extra.add(input, output),
        throwsA(isA<VideoSavePacketException>()),
      );
      final used = comparison();
      used.add(input, output);
      used.finish();
      expect(used.finish, throwsA(isA<VideoSavePacketException>()));
    },
  );
  test(
    'revocation between packet comparisons and finalization is preserved',
    () async {
      var current = true;
      final pair = comparison(
        check: () {
          if (!current) throw StateError('revoked');
        },
      );
      pair.add(
        await packet(),
        await packet(stream: 1, pts: 6006, duration: 6006),
      );
      current = false;
      expect(pair.finish, throwsStateError);
    },
  );
}
