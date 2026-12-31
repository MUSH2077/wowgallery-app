import 'dart:collection';

import 'package:flutter/foundation.dart';

/// Opt-in QA timings for manga detail, chapter loading, and first-page decode.
/// Never include URLs, credentials, cookies, tokens, or work titles.
class MangaPerformanceEvent {
  const MangaPerformanceEvent({
    required this.stage,
    required this.elapsedMs,
    this.sourceId,
    this.runtime,
    this.cacheHit,
    this.count,
    this.extraMs,
  });

  final String stage;
  final int elapsedMs;
  final String? sourceId;
  final String? runtime;
  final bool? cacheHit;
  final int? count;
  final int? extraMs;

  Map<String, Object?> toJson() => {
    'stage': stage,
    'elapsed_ms': elapsedMs,
    if (sourceId != null) 'source_id': sourceId,
    if (runtime != null) 'runtime': runtime,
    if (cacheHit != null) 'cache_hit': cacheHit,
    if (count != null) 'count': count,
    if (extraMs != null) 'extra_ms': extraMs,
  };
}

class MangaPerformanceTrace {
  MangaPerformanceTrace._();

  static const _releaseSuite = String.fromEnvironment(
    'WOWGALLERY_RELEASE_QA_SUITE',
  );
  static const bool compileTimeEnabled =
      bool.fromEnvironment('WOWGALLERY_MANGA_PROFILE') &&
      (!kReleaseMode || _releaseSuite == 'manga-perf');

  static bool _testEnabled = false;
  static const int _maxEvents = 256;
  static final Queue<MangaPerformanceEvent> _events =
      Queue<MangaPerformanceEvent>();
  static final Stopwatch _clock = Stopwatch();

  static bool get enabled => compileTimeEnabled || _testEnabled;

  @visibleForTesting
  static void setEnabledForTest(bool value) {
    _testEnabled = value;
    if (value) {
      if (!_clock.isRunning) _clock.start();
    } else {
      _events.clear();
      _clock
        ..stop()
        ..reset();
    }
  }

  @visibleForTesting
  static List<MangaPerformanceEvent> snapshotAndClear() {
    final copy = List<MangaPerformanceEvent>.from(_events);
    _events.clear();
    return copy;
  }

  static void clear() => _events.clear();

  static void record(
    String stage, {
    String? sourceId,
    String? runtime,
    bool? cacheHit,
    int? count,
    int? extraMs,
  }) {
    if (!enabled) return;
    if (!_clock.isRunning) _clock.start();
    if (_events.length >= _maxEvents) {
      _events.removeFirst();
    }
    final event = MangaPerformanceEvent(
      stage: stage,
      elapsedMs: _clock.elapsedMilliseconds,
      sourceId: _safeLabel(sourceId),
      runtime: _safeLabel(runtime),
      cacheHit: cacheHit,
      count: count,
      extraMs: extraMs,
    );
    _events.addLast(event);
    if (compileTimeEnabled) {
      debugPrint('WOWGALLERY_MANGA_PERF ${event.toJson()}');
    }
  }

  static String? _safeLabel(String? value) {
    if (value == null || value.isEmpty) return null;
    if (!RegExp(r'^[a-zA-Z0-9._:-]{1,64}$').hasMatch(value)) return null;
    return value;
  }
}
