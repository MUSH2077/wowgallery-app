import 'package:flutter/services.dart';
import 'package:wowgallery/core/host_release.dart';

const _video = MethodChannel('io.wowgallery.wowgallery/video');

/// Exercises the same offline channels as the host. Never exports an update
/// or opens media. Run only inside the isolated QA application.
Future<Map<String, Object>> checkAndroidPlatform() async {
  final client = HostUpdateClient();
  final HostBuild build;
  try {
    build = await client.installed();
  } finally {
    client.close();
  }
  if (build.official || build.version.isEmpty || build.code <= 0) {
    throw StateError('Unexpected QA build identity');
  }

  final state = await _video.invokeMapMethod<String, dynamic>(
    'hdrDisplayState',
  );
  if (state == null || state['available'] != true) {
    throw StateError('Missing QA display');
  }
  final sdk = state['sdk'] as int;
  if (sdk < 29 && build.canExport) {
    throw StateError('Downloads export requires Android 10');
  }
  final types = (state['hdrTypes'] as List).cast<int>();
  // Display.HdrCapabilities constants. A decoder need not support the sample.
  const formats = {'dolbyVision': 1, 'hdr10': 2, 'hlg': 3};
  for (final entry in formats.entries) {
    final support = await _video
        .invokeMapMethod<String, dynamic>('formatSupport', {
          'codecs': 'hvc1.2.4.L153.B0',
          'width': 1920,
          'height': 1080,
          'hdrType': entry.key,
        });
    if (support?['display'] != types.contains(entry.value)) {
      throw StateError('Inconsistent HDR display capability for ${entry.key}');
    }
  }

  // Both states construct real notification actions with no content attached.
  try {
    for (final playing in [true, false]) {
      if (await _video.invokeMethod<bool>('session', {
            'id': 1,
            'playing': playing,
          }) !=
          true) {
        throw StateError('Listening notification unavailable');
      }
      final watch = Stopwatch()..start();
      while (await _video.invokeMethod<bool>('sessionActive') != true) {
        if (watch.elapsed > const Duration(seconds: 8)) {
          throw StateError('Listening session did not start');
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }
  } finally {
    await _video.invokeMethod<bool>('session');
  }
  if (await _video.invokeMethod<bool>('sessionActive') != false) {
    throw StateError('Listening session did not stop');
  }
  return {
    'sdk': sdk,
    'baseCode': build.code,
    'hdrTypes': types,
    'notificationCycle': true,
  };
}
