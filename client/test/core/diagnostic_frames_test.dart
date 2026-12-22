import 'dart:ui';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/core/diagnostic_frames.dart';
import 'package:wowgallery/core/diagnostic_summary.dart';
import 'package:wowgallery/core/host_diagnostics.dart';

FrameTiming timing(int start, int build, int raster) => FrameTiming(
  vsyncStart: start,
  buildStart: start,
  buildFinish: start + build,
  rasterStart: start + build,
  rasterFinish: start + build + raster,
  rasterFinishWallTime: start + build + raster,
);

void main() {
  test(
    'frame recording is finite, ignores old batches and uses refresh budget',
    () {
      TimingsCallback? callback;
      var removals = 0, updates = 0;
      final capture = DiagnosticFrameCapture(
        capacity: 2,
        clock: () => 100,
        addListenerCallback: (v) => callback = v,
        removeListenerCallback: (v) {
          expect(v, callback);
          removals++;
        },
      );
      capture.addListener(() => updates++);
      expect(callback, isNull);
      capture.start(120);
      callback!([timing(50, 10000, 20000), timing(100, 9000, 1000)]);
      expect(capture.frames, hasLength(1));
      expect(
        updates,
        1,
        reason: 'Recording must not schedule its own frame per sample',
      );
      callback!([timing(200, 1000, 9000), timing(300, 100, 100)]);
      expect(capture.frames, hasLength(2));
      expect(capture.slowBuild, 1);
      expect(capture.slowRaster, 1);
      expect(capture.active, false);
      expect(removals, 1);
      capture.start(60);
      capture.dispose();
      expect(removals, 2);
    },
  );
  test(
    'interaction groups, filters and summaries retain only safe metadata',
    () async {
      final log = HostDiagnostics(enabled: true);
      addTearDown(log.dispose);
      await log.runInteraction(() async {
        log.end(
          log.begin('one', 'getWork', DiagnosticPhase.operation),
          DiagnosticOutcome.success,
          cacheHit: true,
        );
        await Future<void>.value();
        log.end(
          log.begin('one', 'media', DiagnosticPhase.media),
          DiagnosticOutcome.network,
        );
      });
      expect(log.events.map((e) => e.interaction).toSet(), hasLength(1));
      final selected = log.events.where(
        const DiagnosticFilter(outcome: DiagnosticOutcome.network).accepts,
      );
      final summary = DiagnosticSummary(selected);
      expect(summary.samples, 1);
      expect(summary.failed, 1);
      expect(summary.cacheHits, 0);
      expect(log.export(), isNot(contains('"instance": "one"')));
    },
  );
  test(
    'cleared account and session reject operations resumed in an old group',
    () async {
      final log = HostDiagnostics(enabled: true);
      addTearDown(log.dispose);
      await log.runInteraction(() async {
        log.begin('one', 'browse', DiagnosticPhase.operation);
        await Future<void>.value();
        log.clearInstance('one');
        expect(log.begin('one', 'media', DiagnosticPhase.media), isNull);
        log.clear();
        expect(log.begin('two', 'browse', DiagnosticPhase.operation), isNull);
      });
      expect(log.begin('one', 'browse', DiagnosticPhase.operation), isNotNull);
    },
  );
}
