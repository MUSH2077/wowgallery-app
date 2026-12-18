import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';

/// Opt-in QA timings. Never include media URLs, credentials or source content.
/// Initialization is not a rendered-first-frame measurement.
class VideoPlaybackTrace {
  VideoPlaybackTrace(String scope) {
    if (enabled) {
      _id = ++_nextId;
      _scope = scope;
      _clock = Stopwatch()..start();
      mark('begin');
    }
  }
  static const _releaseSuite = String.fromEnvironment(
    'WOWGALLERY_RELEASE_QA_SUITE',
  );
  static const enabled =
      bool.fromEnvironment('WOWGALLERY_VIDEO_PROFILE') &&
      (!kReleaseMode ||
          _releaseSuite == 'bilibili-content' ||
          _releaseSuite == 'bilibili-live-overlays' ||
          _releaseSuite == 'bilibili-startup');

  /// Allows a paired baseline in the same isolated Release build.
  @visibleForTesting
  static set skipPreparedPlaybackForTest(bool value) {
    if (enabled) _skipPreparedPlayback = value;
  }

  static bool _skipPreparedPlayback = false;
  static bool get skipPreparedPlayback => enabled && _skipPreparedPlayback;
  static bool _skipRedirectMirror = false;
  static bool get skipRedirectMirror => enabled && _skipRedirectMirror;

  @visibleForTesting
  static set skipRedirectMirrorForTest(bool value) {
    if (enabled) _skipRedirectMirror = value;
  }

  static bool _keepOriginalDashCdnOrder = false;
  static bool get keepOriginalDashCdnOrder =>
      enabled && _keepOriginalDashCdnOrder;

  @visibleForTesting
  static set keepOriginalDashCdnOrderForTest(bool value) {
    if (enabled) _keepOriginalDashCdnOrder = value;
  }

  static bool _skipTransportPackageReuse = false;
  static bool get skipTransportPackageReuse =>
      enabled && _skipTransportPackageReuse;
  @visibleForTesting
  static set skipTransportPackageReuseForTest(bool value) {
    if (enabled) _skipTransportPackageReuse = value;
  }

  static bool _skipCatalogPackageReuse = false;
  static bool get skipCatalogPackageReuse =>
      enabled && _skipCatalogPackageReuse;
  @visibleForTesting
  static set skipCatalogPackageReuseForTest(bool value) {
    if (enabled) _skipCatalogPackageReuse = value;
  }

  static final _packageReadKey = Object();
  static final _transportDescriptionKey = Object();
  static final _cdnKey = Object();
  static ({VideoPlaybackTrace trace, int request, int upstream})?
  get currentCdn => enabled
      ? Zone.current[_cdnKey]
            as ({VideoPlaybackTrace trace, int request, int upstream})?
      : null;

  Future<T> observeCdn<T>(
    int request,
    int upstream,
    Future<T> Function() fetch,
  ) => runZoned(
    fetch,
    zoneValues: {_cdnKey: (trace: this, request: request, upstream: upstream)},
  );
  static VideoPlaybackTrace? get currentPackageRead =>
      enabled ? Zone.current[_packageReadKey] as VideoPlaybackTrace? : null;
  static VideoPlaybackTrace? get currentTransportDescription => enabled
      ? Zone.current[_transportDescriptionKey] as VideoPlaybackTrace?
      : null;

  Future<T> transportDescription<T>(Future<T> Function() read) => enabled
      ? runZoned(read, zoneValues: {_transportDescriptionKey: this})
      : read();

  Future<T> packageRead<T>(Future<T> Function() load) async {
    if (!enabled) return load();
    final clock = Stopwatch()..start();
    const interval = Duration(milliseconds: 20);
    var lastTick = Duration.zero;
    var worstGap = Duration.zero;
    final timer = Timer.periodic(interval, (_) {
      final now = clock.elapsed;
      final gap = now - lastTick;
      if (gap > worstGap) worstGap = gap;
      lastTick = now;
    });
    try {
      return await runZoned(load, zoneValues: {_packageReadKey: this});
    } finally {
      timer.cancel();
      final lastGap = clock.elapsed - lastTick;
      if (lastGap > worstGap) worstGap = lastGap;
      // This measures main-isolate dispatch lag. File futures also include
      // dispatch time, so their wall durations cannot be treated as disk time.
      mark(
        'dispatch_lag',
        count: (worstGap - interval).inMilliseconds.clamp(0, 120000),
      );
    }
  }

  static bool _skipLoadedPlaybackDetail = false;
  static bool get skipLoadedPlaybackDetail =>
      enabled && _skipLoadedPlaybackDetail;
  @visibleForTesting
  static set skipLoadedPlaybackDetailForTest(bool value) {
    if (enabled) _skipLoadedPlaybackDetail = value;
  }

  static bool _skipPlaybackWbiReuse = false;
  static bool get skipPlaybackWbiReuse => enabled && _skipPlaybackWbiReuse;

  static bool _skipPlaybackDescriptionReuse = false;
  static bool get skipPlaybackDescriptionReuse =>
      enabled && _skipPlaybackDescriptionReuse;

  @visibleForTesting
  static set skipPlaybackDescriptionReuseForTest(bool value) {
    if (enabled) _skipPlaybackDescriptionReuse = value;
  }

  @visibleForTesting
  static set skipPlaybackWbiReuseForTest(bool value) {
    if (enabled) _skipPlaybackWbiReuse = value;
  }

  static final _timeline = Stopwatch()..start();
  static final _events = ListQueue<String>();
  static List<String> snapshot() => List.unmodifiable(_events);
  static int _nextId = 0;
  int? _id;
  String? _scope;
  Stopwatch? _clock;
  int? get id => _id;

  void mark(
    String phase, {
    int? count,
    int? request,
    int? status,
    int? connectMs,
    int? receiveMs,
    int? osCode,
    int? rangeTo,
    String? kind,
    String? cause,
    String? stage,
    int? decoderDurationMs,
    int? decoderToRenderMs,
    String? videoCodec,
    String? audioCodec,
  }) {
    if (!enabled) return;
    final event =
        '[VideoProfile] $_scope=$_id phase=$phase ms=${_clock!.elapsedMilliseconds}'
        ' t=${_timeline.elapsedMilliseconds}'
        '${count == null ? '' : ' count=$count'}'
        '${request == null ? '' : ' request=$request'}'
        '${status == null ? '' : ' status=$status'}'
        '${connectMs == null ? '' : ' connectMs=$connectMs'}'
        '${receiveMs == null ? '' : ' receiveMs=$receiveMs'}'
        '${osCode == null ? '' : ' osCode=$osCode'}'
        '${rangeTo == null ? '' : ' rangeTo=$rangeTo'}'
        '${kind == null ? '' : ' kind=$kind'}'
        '${cause == null ? '' : ' cause=$cause'}'
        '${stage == null ? '' : ' stage=$stage'}'
        '${decoderDurationMs == null ? '' : ' decoder_ms=$decoderDurationMs'}'
        '${decoderToRenderMs == null ? '' : ' decoder_to_render_ms=$decoderToRenderMs'}'
        '${videoCodec == null ? '' : ' video_codec=$videoCodec'}'
        '${audioCodec == null ? '' : ' audio_codec=$audioCodec'}';
    if (_events.length == 2048) _events.removeFirst();
    _events.addLast(event);
    debugPrint(event);
  }
}
