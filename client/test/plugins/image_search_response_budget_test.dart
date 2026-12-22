import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/host_bridge.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_store.dart';
import 'package:wowgallery/plugins/source_upload_lease.dart';

import 'image_search_role_test.dart' show manifest, searchDeclaration;
import 'source_upload_lease_test.dart' show MemoryUploadFile, UploadPeer;

class _Deadline implements Timer {
  _Deadline(this.duration, this.callback);
  final Duration duration;
  final void Function() callback;
  bool _active = true;
  int _ticks = 0;
  @override
  bool get isActive => _active;
  @override
  int get tick => _ticks;
  @override
  void cancel() => _active = false;
  void advanceTo(Duration elapsed) {
    if (_active && elapsed >= duration) {
      _active = false;
      _ticks++;
      callback();
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SourceHostBridge bridge;
  late SourceStore store;
  late UploadPeer peer;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    store = SourceStore(
      await SharedPreferences.getInstance(),
      SourceSecrets(
        read: (_) async => null,
        write: (_, _) async {},
        delete: (_) async {},
      ),
    );
    peer = UploadPeer();
    bridge = SourceHostBridge(
      store,
      http: Dio()..httpClientAdapter = peer,
      platformCall: (_, _, _, _) async => throw StateError('No platform calls'),
    );
  });
  tearDown(() {
    bridge.http.close(force: true);
    store.dispose();
  });

  Future<void> exercise({
    required bool queued,
    required Duration elapsed,
    bool cancel = false,
    String? expectedCode,
  }) async {
    final data = manifest(service: true);
    data['requiredHostCapabilities'] = [
      ...data['requiredHostCapabilities'] as List,
      if (queued) 'imageUpload.queuedResponse',
    ];
    final engine = PluginManifest.fromJson(data);
    const instance = SourceInstance(
      id: 'budget.one',
      pluginId: 'legacy',
      name: 'Synthetic budget',
      role: SourcePluginRole.imageSearch,
    );
    final started = Completer<void>();
    final body = StreamController<Uint8List>(onListen: started.complete);
    peer.respond = (_) async => ResponseBody(
      body.stream,
      200,
      headers: {
        'content-type': ['application/json'],
      },
    );
    var now = Duration.zero;
    late _Deadline deadline;
    final lease = SourceImageUploadLease(
      manifest: engine,
      instance: instance,
      description: SourceDescription.fromJson(searchDeclaration()).imageSearch!,
      file: MemoryUploadFile(),
      mimeType: 'image/png',
      bytes: 8,
      width: 1,
      height: 1,
      attemptId: 'budget-fixture',
      checkCurrent: () {},
      clock: () => now,
      scheduleDeadline: (duration, callback) =>
          deadline = _Deadline(duration, callback),
    );
    Object? failure;
    Map<String, dynamic>? result;
    final cancellation = CancelToken();
    final finished = lease
        .send(bridge, engine, instance, {
          'inputHandle': lease.inputHandle,
          'attemptId': 'budget-fixture',
          'url': 'https://search.example/search',
        }, cancellation)
        .then<void>(
          (value) {
            result = value;
          },
          onError: (Object error, StackTrace stack) {
            failure = error;
          },
        );
    try {
      await started.future.timeout(const Duration(seconds: 3));
      body.add(Uint8List.fromList(utf8.encode('{"queue":')));
      expect(deadline.duration, Duration(seconds: queued ? 90 : 45));
      now = elapsed;
      deadline.advanceTo(now);
      if (cancel) cancellation.cancel();
      body.add(Uint8List.fromList(utf8.encode('"complete"}')));
      await body.close();
      await finished.timeout(const Duration(seconds: 3));
      if (expectedCode == null) {
        expect(failure, isNull);
        expect(result!['data'], {'queue': 'complete'});
      } else {
        expect(result, isNull);
        expect(
          failure,
          isA<PluginExecutionException>().having(
            (error) => error.code,
            'code',
            expectedCode,
          ),
        );
      }
      expect(peer.requests, hasLength(1));
      expect(peer.requests.single.connectTimeout, const Duration(seconds: 8));
      expect(peer.requests.single.sendTimeout, const Duration(seconds: 30));
      expect(peer.requests.single.receiveTimeout, const Duration(seconds: 20));
    } finally {
      await lease.close().timeout(const Duration(seconds: 3));
      unawaited(body.close());
    }
  }

  test(
    'declared queued response budget retains a result after 45 seconds',
    () => exercise(queued: true, elapsed: const Duration(seconds: 55)),
  );
  test(
    'ordinary upload retains its 45-second total budget',
    () => exercise(
      queued: false,
      elapsed: const Duration(seconds: 46),
      expectedCode: 'timeout',
    ),
  );
  test(
    'queued response still stops at the host 90-second ceiling',
    () => exercise(
      queued: true,
      elapsed: const Duration(seconds: 91),
      expectedCode: 'timeout',
    ),
  );
  test(
    'queued response can be cancelled before its total budget',
    () => exercise(
      queued: true,
      elapsed: const Duration(seconds: 55),
      cancel: true,
      expectedCode: 'cancelled',
    ),
  );
}
