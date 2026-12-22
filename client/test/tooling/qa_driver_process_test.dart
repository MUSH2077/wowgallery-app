import 'dart:async';
import 'dart:io';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import '../../../scripts/android/run_qa_driver.dart';
import '../../../scripts/android/qa_device.dart';
import '../support/process_runner.dart';

void main() {
  test(
    'Release diagnostic deadline includes inherited pipes after process exit',
    () async {
      final child = _ExitedProcessWithOpenPipes();
      var quarantined = false;
      final closePipes = Timer(
        const Duration(milliseconds: 200),
        child.closePipes,
      );
      try {
        await expectLater(
          collectBoundedQaDiagnostic(
            child,
            timeout: const Duration(milliseconds: 20),
            quarantine: () async => quarantined = true,
          ),
          throwsA(isA<TimeoutException>()),
        );
        expect(quarantined, isFalse);
      } finally {
        closePipes.cancel();
        await child.closePipes();
      }
    },
  );
  test(
    'Release diagnostic retains reservation when an inherited pipe never closes',
    () async {
      final child = _ExitedProcessWithOpenPipes();
      unawaited(child.closeStdout());
      var quarantined = false;
      try {
        await expectLater(
          collectBoundedQaDiagnostic(
            child,
            timeout: const Duration(milliseconds: 20),
            quarantine: () async => quarantined = true,
          ),
          throwsA(
            isA<StateError>().having(
              (error) => error.message,
              'message',
              contains('Pixel reservation retained'),
            ),
          ),
        );
        expect(quarantined, isTrue);
      } finally {
        await child.closePipes();
      }
    },
  );
  for (final mode in ['diagnostic', 'flood', 'wait']) {
    test(
      'Release diagnostic process is bounded and settles both pipes: $mode',
      () async {
        final child = await Process.start(testDartExecutable(), [
          File('test/support/qa_driver_probe.dart').absolute.path,
          mode,
        ]);
        var quarantined = false;
        final result = collectBoundedQaDiagnostic(
          child,
          timeout: mode == 'wait'
              ? const Duration(milliseconds: 50)
              : const Duration(seconds: 5),
          quarantine: () async => quarantined = true,
        );
        if (mode == 'wait') {
          await expectLater(result, throwsA(isA<TimeoutException>()));
        } else {
          final output = await result;
          expect(
            output.exitCode,
            mode == 'flood' ? qaDiagnosticOutputLimitExitCode : 0,
          );
          expect(
            utf8.encode('${output.stdout}').length +
                utf8.encode('${output.stderr}').length,
            lessThanOrEqualTo(qaReleaseFailureLogMaxBytes),
          );
          if (mode == 'diagnostic') {
            expect('${output.stderr}', contains('diagnostic stderr'));
          }
        }
        expect(quarantined, isFalse);
        expect(await child.exitCode, mode == 'diagnostic' ? 0 : isNot(0));
      },
    );
  }
  test(
    'driver timeout confirms process exit and drained output before return',
    () async {
      final process = await Process.start(testDartExecutable(), [
        File('test/support/qa_driver_probe.dart').absolute.path,
        'wait',
      ]);
      var drained = false;
      final output = Future.wait([
        process.stdout.drain<void>(),
        process.stderr.drain<void>(),
      ]).then((_) => drained = true);
      var quarantined = false;
      try {
        await expectLater(
          waitForQaDriverExit(
            process,
            output,
            timeout: const Duration(milliseconds: 100),
            quarantine: () async => quarantined = true,
          ),
          throwsA(isA<TimeoutException>()),
        );
        expect(drained, isTrue);
        expect(quarantined, isFalse);
        expect(await process.exitCode, isNot(0));
      } finally {
        process.kill();
        await process.exitCode;
        await output;
      }
    },
  );
}

// A parent may exit while a descendant still owns its inherited pipe handles.
class _ExitedProcessWithOpenPipes implements Process {
  final _stdout = StreamController<List<int>>();
  final _stderr = StreamController<List<int>>();

  Future<void> closeStdout() => _stdout.close();

  Future<void> closePipes() async {
    await Future.wait([_stdout.close(), _stderr.close()]);
  }

  @override
  Future<int> get exitCode => Future.value(0);
  @override
  int get pid => 123;
  @override
  Stream<List<int>> get stdout => _stdout.stream;
  @override
  Stream<List<int>> get stderr => _stderr.stream;
  @override
  IOSink get stdin => throw UnsupportedError('No input expected');
  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) => false;
}
