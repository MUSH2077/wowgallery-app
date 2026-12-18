import 'dart:developer';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'video_playback_trace.dart';

/// Advertised support is a selection aid, never proof of actual HDR output.
class DeviceMediaFormatSupport {
  const DeviceMediaFormatSupport({this.decoder, this.display});
  final bool? decoder, display;
  bool? get advertisedSupported => decoder == false || display == false
      ? false
      : decoder == true && display == true
      ? true
      : null;
  bool get outputVerified => false;
}

class DeviceMediaFormats {
  static const _channel = MethodChannel('io.wowgallery.wowgallery/video');
  static ({int offsetUs, int errorUs})? _timingClock;

  /// Match the Android clock to the Dart timeline. The smallest channel
  /// round trip gives the tightest bound on clock offset for this run.
  @visibleForTesting
  static Future<int?> calibratePlaybackTiming() async {
    if (!VideoPlaybackTrace.enabled) return null;
    for (var index = 0; index < 4; index++) {
      final before = Timeline.now;
      final native = await _channel.invokeMethod<int>('formatSupportClock');
      final after = Timeline.now;
      if (native == null) continue;
      final error = (after - before + 1) ~/ 2;
      if (_timingClock == null || error < _timingClock!.errorUs) {
        _timingClock = (
          offsetUs: native - (before + after) ~/ 2,
          errorUs: error,
        );
      }
    }
    return _timingClock?.errorUs;
  }

  static Future<DeviceMediaFormatSupport> query(SourceDashTrack track) =>
      _query(
        {
          'codecs': track.codecs,
          if (track.width != null) 'width': track.width,
          if (track.height != null) 'height': track.height,
          if (track.frameRate != null) 'frameRate': track.frameRate,
          if (track.sampleRate != null) 'sampleRate': track.sampleRate,
          if (track.channels != null) 'channels': track.channels,
          'hdrType': track.hdrType,
        },
        unknownDisplay:
            track.resource.mimeType.startsWith('video/') &&
            track.hdrType == null,
      );

  static Future<DeviceMediaFormatSupport> queryFormat(
    SourceMediaFormat format,
  ) async {
    if (format.codecs == null) return const DeviceMediaFormatSupport();
    final audio = format.kind == SourceMediaKind.audio;
    return _query(
      {
        'codecs': format.codecs,
        if (format.width != null) 'width': format.width,
        if (format.height != null) 'height': format.height,
        if (format.frameRate != null) 'frameRate': format.frameRate,
        if (format.sampleRate != null) 'sampleRate': format.sampleRate,
        if (format.channels != null) 'channels': format.channels,
        // The native audio query uses SDR as a display-independent sentinel.
        if (audio || format.hdrType != null)
          'hdrType': audio ? 'sdr' : format.hdrType,
      },
      unknownDisplay: !audio && format.hdrType == null,
      expectedVideo: !audio,
    );
  }

  static Future<DeviceMediaFormatSupport> _query(
    Map<String, dynamic> parameters, {
    bool unknownDisplay = false,
    bool? expectedVideo,
  }) async {
    try {
      final clock = VideoPlaybackTrace.enabled ? _timingClock : null;
      final timing = clock == null ? null : VideoPlaybackTrace('device_format');
      final sent = timing == null ? null : Timeline.now;
      final result = await _channel.invokeMapMethod<String, dynamic>(
        'formatSupport',
        timing == null ? parameters : {...parameters, '_qaFormatTiming': true},
      );
      if (timing != null && sent != null && clock != null) {
        final resumed = Timeline.now;
        final nativeBegin = result?['_queryBeginUs'];
        final nativeEnd = result?['_queryEndUs'];
        timing.mark(
          'dart_roundtrip_us',
          count: resumed - sent,
          kind: switch (expectedVideo) {
            true => 'video',
            false => 'audio',
            null => 'track',
          },
        );
        if (nativeBegin is int && nativeEnd is int) {
          timing.mark('android_query_us', count: nativeEnd - nativeBegin);
          timing.mark('android_cpu_us', count: result?['_queryCpuUs'] as int?);
          timing.mark(
            'to_android_us',
            count: nativeBegin - clock.offsetUs - sent,
          );
          timing.mark(
            'dart_resume_us',
            count: resumed - (nativeEnd - clock.offsetUs),
          );
          timing.mark('clock_error_us', count: clock.errorUs);
        }
      }
      if (expectedVideo != null) {
        final nativeVideo = result?['video'];
        if (nativeVideo is! bool) return const DeviceMediaFormatSupport();
        if (nativeVideo != expectedVideo) {
          throw const FormatException('Codec and media format roles differ');
        }
      }
      return DeviceMediaFormatSupport(
        decoder: result?['decoder'] is bool ? result!['decoder'] as bool : null,
        display: !unknownDisplay && result?['display'] is bool
            ? result!['display'] as bool
            : null,
      );
    } on MissingPluginException {
      return const DeviceMediaFormatSupport();
    } on PlatformException {
      return const DeviceMediaFormatSupport();
    }
  }
}
