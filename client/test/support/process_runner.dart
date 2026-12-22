import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Owns child lifetime so a timed out test cannot leave a fixture in use.
class TestProcessRunner {
  final _pending = <Future<_TestChild>>{};
  bool _closed = false;

  Future<ProcessResult> run(
    String executable,
    List<String> arguments, {
    required String workingDirectory,
    Duration timeout = const Duration(seconds: 45),
  }) async {
    if (_closed) throw StateError('Test process runner is closed');
    final started = Process.start(
      executable,
      arguments,
      workingDirectory: workingDirectory,
    ).then(_TestChild.new);
    _pending.add(started);
    try {
      final child = await started;
      return await child.result.timeout(
        timeout,
        onTimeout: () async {
          await child.stop();
          throw TimeoutException(
            'Test subprocess exceeded its deadline',
            timeout,
          );
        },
      );
    } finally {
      _pending.remove(started);
    }
  }

  Future<void> close() async {
    _closed = true;
    await Future.wait([
      for (final started in _pending.toList())
        () async {
          try {
            await (await started).stop();
          } on ProcessException {
            // The run caller observes launch failures; there is no child to stop.
          }
        }(),
    ]);
  }
}

class _TestChild {
  _TestChild(this.process) {
    result = _collect();
  }
  final Process process;
  late final Future<ProcessResult> result;
  Future<void>? _stopping;

  Future<ProcessResult> _collect() async {
    const decoder = Utf8Decoder(allowMalformed: true);
    final stdout = process.stdout.transform(decoder).join();
    final stderr = process.stderr.transform(decoder).join();
    final code = await process.exitCode;
    return ProcessResult(process.pid, code, await stdout, await stderr);
  }

  Future<void> stop() => _stopping ??= () async {
    process.kill();
    await result;
  }();
}

String testDartExecutable() {
  var directory = File(Platform.resolvedExecutable).parent;
  while (true) {
    final candidate = File(
      '${directory.path}/bin/cache/dart-sdk/bin/dart${Platform.isWindows ? '.exe' : ''}',
    );
    if (candidate.existsSync()) return candidate.path;
    if (directory.parent.path == directory.path) {
      throw StateError('Unable to locate the Flutter test runtime Dart SDK');
    }
    directory = directory.parent;
  }
}
