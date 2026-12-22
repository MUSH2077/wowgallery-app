import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/plugins/video_save_packet_report.dart';
import 'package:wowgallery/plugins/video_save_native_inspection.dart';
import 'package:wowgallery/plugins/video_save_native_coordinator.dart';

const hash = '9f64a747e1b97f131fabb6b447296c9b6f0201e79fb3c5356e6c77e89b6a806a';
const flatPacket =
    '''packets.packet.0.stream_index=0
packets.packet.0.pts=-1024
packets.packet.0.dts=-1024
packets.packet.0.duration=1024
packets.packet.0.size="4"
packets.packet.0.pos="128"
packets.packet.0.flags="KD_"
packets.packet.0.data_hash="SHA256:$hash"
''';

void main() {
  lifecycleTests();
  test(
    'fixed flat report retains packets without child wrapper ambiguity',
    () async {
      final rows = await VideoSavePacketReport.readFlat(
        Stream.value(utf8.encode(flatPacket)),
        checkCurrent: () {},
        maxPackets: 2,
        maxBytes: 1024,
      ).toList();
      expect(rows.single.ptsTicks, -1024);
      expect(rows.single.positionBytes, 128);
      expect(rows.single.reportedPayloadSha256, hash);
      expect(rows.single.isDiscarded, isTrue);
    },
  );
  test(
    'native inspection reserves bounded output before executing local reports',
    () async {
      final root = await testRoot();
      addTearDown(() => root.delete(recursive: true));
      final input = await File('${root.path}/owned.mp4').writeAsBytes([1]);
      final executor = ImmediateProbe();
      final job = VideoSaveNativeInspection.start(
        staging: root,
        file: input,
        role: VideoSaveStreamRole.video,
        expectedPackets: 1,
        maxReportBytes: 5120,
        checkCurrent: () {},
        executor: executor,
      );
      final report = await job.result;
      expect(report.metadata.codecName, 'h264');
      expect(report.metadata.timeBaseNumerator, 1);
      expect(report.metadata.timeBaseDenominator, 16384);
      expect(report.packetSideDataObserved, isFalse);
      expect(
        (await report.packets().toList()).single.reportedPayloadSha256,
        hash,
      );
      expect(report.packetsVerified, isTrue);
      expect(report.producerMaxBytes, 5120);
      expect(job.requiredStagingBytes, 7168);
      for (final args in executor.arguments) {
        // Broad show switches recursively enable variable child sections in
        // the pinned wrapper; a later show_entries does not clear children.
        expect(args, isNot(contains('-show_streams')));
        expect(args, isNot(contains('-show_format')));
        expect(args, isNot(contains('-show_packets')));
        expect(
          args.where((arg) => arg.startsWith('-show_')),
          orderedEquals([
            '-show_data_hash',
            '-show_entries',
            '-show_optional_fields',
          ]),
        );
        expect(args, containsAllInOrder(['-v', 'quiet']));
        expect(args, containsAllInOrder(['-protocol_whitelist', 'file']));
        expect(args, containsAllInOrder(['-of', 'flat=hierarchical=1']));
        expect(args.last, 'file:${await input.resolveSymbolicLinks()}');
      }
      expect(
        executor.arguments.first,
        containsAllInOrder([
          '-show_data_hash',
          'sha256',
          '-show_entries',
          'stream=index,codec_name,codec_type,codec_tag,time_base,start_pts,duration_ts,'
              'width,height,sample_rate,channels,extradata_size,extradata_hash,'
              'profile,level,pix_fmt,bits_per_raw_sample,bits_per_sample,'
              'color_range,color_space,color_primaries,color_transfer,'
              'sample_aspect_ratio,field_order,chroma_location:format=nb_streams,format_name',
        ]),
      );
      expect(
        executor.arguments.last,
        containsAllInOrder(['-read_intervals', '%+#2']),
      );
      expect(
        executor.arguments.last,
        containsAllInOrder([
          '-show_entries',
          'packet=stream_index,pts,dts,duration,size,pos,flags,data_hash',
        ]),
      );
      final owned = job.recoveryDirectory!;
      await job.close();
      expect(await owned.exists(), isFalse);
      expect(await input.exists(), isTrue);
    },
  );
}

class ImmediateProbe implements VideoSaveProbeExecutor {
  ImmediateProbe({this.packetReport = flatPacket});
  final String packetReport;
  final arguments = <List<String>>[];
  @override
  Future<VideoSaveProbeExecution> start(List<String> args) async {
    arguments.add(args);
    final output = File(args[args.indexOf('-o') + 1]);
    await output.writeAsString(
      args[args.indexOf('-show_entries') + 1].startsWith('packet=')
          ? packetReport
          : '''streams.stream.0.index=0
streams.stream.0.codec_name="h264"
streams.stream.0.codec_type="video"
streams.stream.0.codec_tag="0x31637661"
streams.stream.0.width=160
streams.stream.0.height=90
streams.stream.0.time_base="1/16384"
streams.stream.0.start_pts=0
streams.stream.0.duration_ts=524288
streams.stream.0.extradata_size=39
streams.stream.0.extradata_hash="SHA256:$hash"
''',
    );
    return CompletedProbe();
  }
}

class CompletedProbe implements VideoSaveProbeExecution {
  @override
  int get sessionId => 1;
  @override
  Future<int> get exitCode async => 0;
  @override
  Future<void> cancel() async {}
}

Future<Directory> testRoot() => Directory(
  '${Directory.current.path}/.dart_tool',
).createTemp('native-inspection-');

Matcher nativeError(String code) =>
    isA<VideoSaveNativeException>().having((e) => e.code, 'code', code);

void lifecycleTests() {
  late Directory root;
  late File input;
  setUp(() async {
    root = await testRoot();
    input = await File('${root.path}/owned.mp4').writeAsBytes([1]);
  });
  tearDown(() => root.delete(recursive: true));
  VideoSaveNativeInspection start(
    VideoSaveProbeExecutor executor, {
    int count = 1,
    int budget = 8192,
    void Function()? current,
    File? file,
  }) => VideoSaveNativeInspection.start(
    staging: root,
    file: file ?? input,
    role: VideoSaveStreamRole.video,
    expectedPackets: count,
    maxReportBytes: budget,
    checkCurrent: current ?? () {},
    executor: executor,
  );

  for (final values in [(0, 5120), (1048576, 1073741824), (1, 5119)]) {
    test(
      'unsupported packet or report budget $values never starts native work',
      () async {
        final executor = ImmediateProbe();
        await expectLater(
          start(executor, count: values.$1, budget: values.$2).result,
          throwsA(nativeError('unsupported_budget')),
        );
        expect(executor.arguments, isEmpty);
      },
    );
  }
  test('rejects files outside the staging owner before native work', () async {
    final outside = await testRoot();
    addTearDown(() => outside.delete(recursive: true));
    final other = await File('${outside.path}/other.mp4').writeAsBytes([1]);
    final executor = ImmediateProbe();
    await expectLater(
      start(executor, file: other).result,
      throwsA(nativeError('invalid_input')),
    );
    expect(executor.arguments, isEmpty);
    expect(await other.exists(), isTrue);
  });
  for (final report in [
    flatPacket + flatPacket.replaceAll('packet.0.', 'packet.1.'),
    '',
  ]) {
    test(
      'complete coverage rejects ${report.isEmpty ? 'missing' : 'extra'} native packets',
      () async {
        final job = start(ImmediateProbe(packetReport: report));
        if (report.isEmpty) {
          await expectLater(job.result, throwsA(nativeError('output_bounds')));
        } else {
          final result = await job.result;
          await expectLater(
            result.packets().toList(),
            throwsA(nativeError('packet_count_or_stream')),
          );
          expect(result.packetsVerified, isFalse);
        }
        await job.close();
      },
    );
  }
  test(
    'too few nonempty packet rows cannot establish complete coverage',
    () async {
      final job = start(ImmediateProbe(), count: 2);
      final result = await job.result;
      await expectLater(
        result.packets().toList(),
        throwsA(nativeError('packet_count_or_stream')),
      );
      expect(result.packetsVerified, isFalse);
      await job.close();
    },
  );
  test('unknown native start retains its private recovery evidence', () async {
    final job = start(FailingStart());
    await expectLater(job.result, throwsStateError);
    expect(job.nativeOutcomeUnknown, isTrue);
    final owned = job.recoveryDirectory!;
    final json =
        jsonDecode(await File('${owned.path}/state.json').readAsString())
            as Map;
    expect(json['phase'], 'native_outcome_unknown');
    await expectLater(
      job.close(),
      throwsA(nativeError('native_outcome_unknown')),
    );
    expect(await owned.exists(), isTrue);
    expect(await input.exists(), isTrue);
  });
  test(
    'failed native completion retains reports even after cancellation acknowledgement',
    () async {
      final executor = PendingProbe();
      final job = start(executor);
      final failed = expectLater(job.result, throwsStateError);
      await executor.entered.future;
      executor.started.complete(executor.execution);
      executor.execution.exit.completeError(StateError('native reply lost'));
      executor.execution.ack.complete();
      await failed;
      expect(job.nativeOutcomeUnknown, isTrue);
      expect(await job.recoveryDirectory!.exists(), isTrue);
      await expectLater(
        job.close(),
        throwsA(nativeError('native_outcome_unknown')),
      );
    },
  );
  test(
    'cancellation during creation waits for both acknowledgement and native completion',
    () async {
      final executor = PendingProbe();
      final job = start(executor);
      final failed = expectLater(job.result, throwsA(nativeError('cancelled')));
      await executor.entered.future;
      var cancelled = false;
      final stopping = job.cancel().then((_) => cancelled = true);
      executor.started.complete(executor.execution);
      await executor.execution.cancelRequested.future;
      executor.execution.ack.complete();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(cancelled, isFalse);
      expect(await job.recoveryDirectory!.exists(), isTrue);
      executor.execution.exit.complete(255);
      await failed;
      await stopping;
      expect(cancelled, isTrue);
      expect(await job.recoveryDirectory!.exists(), isFalse);
    },
  );
  test(
    'revoked result is cancelled and never accepted after native completion',
    () async {
      var current = true;
      final executor = PendingProbe();
      final job = start(
        executor,
        current: () {
          if (!current) throw StateError('account changed');
        },
      );
      final failed = expectLater(job.result, throwsStateError);
      await executor.entered.future;
      current = false;
      executor.started.complete(executor.execution);
      await executor.execution.cancelRequested.future;
      executor.execution.exit.complete(255);
      executor.execution.ack.complete();
      await failed;
      expect(await job.recoveryDirectory!.exists(), isFalse);
    },
  );
  test(
    'native exit alone does not delete output before the cancel request settles',
    () async {
      final executor = PendingProbe();
      final job = start(executor);
      final failed = expectLater(job.result, throwsA(nativeError('cancelled')));
      await executor.entered.future;
      executor.started.complete(executor.execution);
      final stopping = job.cancel();
      await executor.execution.cancelRequested.future;
      executor.execution.exit.complete(255);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(await job.recoveryDirectory!.exists(), isTrue);
      executor.execution.ack.complete();
      await failed;
      await stopping;
      expect(await job.recoveryDirectory!.exists(), isFalse);
    },
  );
  test('closing while a packet is suspended retains its open reader', () async {
    final job = start(ImmediateProbe());
    final report = await job.result;
    final reader = StreamIterator(report.packets());
    expect(await reader.moveNext(), isTrue);
    await expectLater(job.close(), throwsA(nativeError('reader_active')));
    expect(await job.recoveryDirectory!.exists(), isTrue);
    await reader.cancel();
    await expectLater(
      Future<bool>.sync(() => report.packetsVerified),
      throwsA(nativeError('cancelled')),
    );
    await job.close();
    expect(await job.recoveryDirectory!.exists(), isFalse);
  });
  test(
    'shared coordinator retains a live lease and rejects a revoked queued owner',
    () async {
      final first = await VideoSaveNativeCoordinator.acquire(
        checkCurrent: () {},
      );
      var current = true, entered = false;
      final waiting =
          VideoSaveNativeCoordinator.acquire(
            checkCurrent: () {
              if (!current) throw StateError('account changed');
            },
          ).then((lease) {
            entered = true;
            return lease;
          });
      final rejected = expectLater(waiting, throwsStateError);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(entered, isFalse);
      current = false;
      first.nativeSettled();
      await rejected;
      final next = await VideoSaveNativeCoordinator.acquire(
        checkCurrent: () {},
      );
      next.nativeSettled();
    },
  );
  for (final malformed in {
    'noncontiguous ordinal': flatPacket.replaceFirst(
      'packet.0.dts',
      'packet.1.dts',
    ),
    'duplicate field': flatPacket.replaceFirst('packet.0.dts', 'packet.0.pts'),
    'unknown child': flatPacket.replaceFirst(
      'packet.0.dts',
      'packet.0.side_data_list.0.type',
    ),
    'truncated line': flatPacket.substring(0, flatPacket.length - 1),
  }.entries) {
    test('fixed flat reader refuses ${malformed.key}', () async {
      await expectLater(
        VideoSavePacketReport.readFlat(
          Stream.value(utf8.encode(malformed.value)),
          checkCurrent: () {},
          maxPackets: 2,
          maxBytes: 2048,
        ).toList(),
        throwsA(isA<VideoSavePacketException>()),
      );
    });
  }
  for (final malformed in [
    List.filled(65537, 65),
    List.filled(257, 65),
    <int>[],
  ]) {
    test(
      'flat report rejects oversized or empty chunks ${malformed.length}',
      () async {
        await expectLater(
          VideoSavePacketReport.readFlat(
            Stream.value(malformed),
            checkCurrent: () {},
            maxPackets: 2,
            maxBytes: 100000,
          ).toList(),
          throwsA(
            isA<VideoSavePacketException>().having(
              (e) => e.code,
              'code',
              'limit',
            ),
          ),
        );
      },
    );
  }
}

class FailingStart implements VideoSaveProbeExecutor {
  @override
  Future<VideoSaveProbeExecution> start(List<String> arguments) async =>
      throw StateError('start acknowledgement lost');
}

class PendingProbe implements VideoSaveProbeExecutor {
  final entered = Completer<void>();
  final started = Completer<VideoSaveProbeExecution>();
  final execution = PendingExecution();
  @override
  Future<VideoSaveProbeExecution> start(List<String> arguments) {
    entered.complete();
    return started.future;
  }
}

class PendingExecution implements VideoSaveProbeExecution {
  final exit = Completer<int>();
  final ack = Completer<void>();
  final cancelRequested = Completer<void>();
  @override
  int get sessionId => 2;
  @override
  Future<int> get exitCode => exit.future;
  @override
  Future<void> cancel() {
    if (!cancelRequested.isCompleted) cancelRequested.complete();
    return ack.future;
  }
}
