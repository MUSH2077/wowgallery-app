import 'dart:ui';
import 'dart:developer';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

class DiagnosticFrame {
  const DiagnosticFrame(
    this.buildUs,
    this.rasterUs,
    this.totalUs,
    this.offsetUs,
  );
  final int buildUs, rasterUs, totalUs, offsetUs;
}

/// User-started finite recording. Timing association is not causal attribution.
class DiagnosticFrameCapture extends ChangeNotifier {
  DiagnosticFrameCapture({
    this.capacity = 600,
    this.addListenerCallback,
    this.removeListenerCallback,
    int Function()? clock,
  }) : clock = clock ?? _clock {
    if (capacity < 1 || capacity > 3600) throw ArgumentError.value(capacity);
  }
  final int capacity;
  static int _clock() => Timeline.now;
  final int Function() clock;
  int _startedMicros = 0;
  final void Function(TimingsCallback)? addListenerCallback,
      removeListenerCallback;
  final _frames = <DiagnosticFrame>[];
  bool active = false, _closed = false;
  double refreshRate = 60;
  DateTime? startedAt;
  List<DiagnosticFrame> get frames => List.unmodifiable(_frames);
  int get budgetUs => (1000000 / refreshRate).round();
  int get slowBuild => _frames.where((f) => f.buildUs > budgetUs).length;
  int get slowRaster => _frames.where((f) => f.rasterUs > budgetUs).length;
  int get slowTotal => _frames.where((f) => f.totalUs > budgetUs).length;

  void start(double hz) {
    if (_closed) return;
    stop();
    refreshRate = hz.isFinite && hz > 0 ? hz : 60;
    _frames.clear();
    startedAt = DateTime.now().toUtc();
    _startedMicros = clock();
    active = true;
    (addListenerCallback ?? SchedulerBinding.instance.addTimingsCallback)(
      _receive,
    );
    notifyListeners();
  }

  void _receive(List<FrameTiming> timings) {
    if (!active || _closed) return;
    for (final timing in timings) {
      if (timing.timestampInMicroseconds(FramePhase.buildStart) <
          _startedMicros) {
        continue;
      }
      if (_frames.length == capacity) break;
      _frames.add(
        DiagnosticFrame(
          timing.buildDuration.inMicroseconds,
          timing.rasterDuration.inMicroseconds,
          timing.totalSpan.inMicroseconds,
          (timing.timestampInMicroseconds(FramePhase.vsyncStart) -
                  _startedMicros)
              .clamp(0, 0x7fffffffffffffff),
        ),
      );
    }
    if (_frames.length == capacity) stop();
    // Updating a live counter on every batch would generate frames of its own.
  }

  void stop() {
    if (!active) return;
    active = false;
    (removeListenerCallback ?? SchedulerBinding.instance.removeTimingsCallback)(
      _receive,
    );
    if (!_closed) notifyListeners();
  }

  void clear() {
    stop();
    _frames.clear();
    startedAt = null;
    if (!_closed) notifyListeners();
  }

  Map<String, Object?> export() => {
    'mode': kReleaseMode
        ? 'release'
        : kProfileMode
        ? 'profile'
        : 'debug',
    'refreshRate': refreshRate,
    'startedAt': startedAt?.toIso8601String(),
    'capacity': capacity,
    'frames': [
      for (final f in _frames)
        {
          'offsetUs': f.offsetUs,
          'buildUs': f.buildUs,
          'rasterUs': f.rasterUs,
          'totalUs': f.totalUs,
        },
    ],
  };
  @override
  void dispose() {
    _closed = true;
    stop();
    _frames.clear();
    super.dispose();
  }
}
