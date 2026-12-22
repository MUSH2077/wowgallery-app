import 'dart:async';
import 'dart:convert';
import 'dart:io';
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

class UploadPeer implements HttpClientAdapter {
  final requests = <RequestOptions>[];
  final bodies = <List<int>>[];
  Future<ResponseBody> Function(RequestOptions)? respond;
  Future<ResponseBody> Function(
    RequestOptions,
    Stream<Uint8List>,
    Future<void>?,
  )?
  onFetch;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    if (onFetch != null) return onFetch!(options, requestStream!, cancelFuture);
    bodies.add(await requestStream!.expand((v) => v).toList());
    return respond?.call(options) ??
        ResponseBody.fromString(
          '{"items":[]}',
          200,
          headers: {
            'content-type': ['application/json'],
            'retry-after': ['2'],
          },
        );
  }

  @override
  void close({bool force = false}) {}
}

class ResultRedirectPeer extends UploadPeer {
  int status = 303;
  String location = 'https://result.example/results?id=opaque';
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    if (options.method == 'POST') {
      bodies.add(await requestStream!.expand((v) => v).toList());
      return ResponseBody.fromString(
        '',
        status,
        headers: {
          'location': [location],
        },
      );
    }
    expect(requestStream, isNull);
    return ResponseBody.fromString(
      '<html>No hits found</html>',
      200,
      headers: {
        'content-type': ['text/html'],
      },
    );
  }
}

class GatedUploadFile implements File {
  GatedUploadFile(this.path) {
    stream = StreamController<List<int>>(
      onListen: () {
        opened.complete();
        stream.add([1, 2, 3, 4]);
      },
      onCancel: () async {
        cancelling.complete();
        await release.future;
        closed = true;
      },
    );
  }
  @override
  final String path;
  late final StreamController<List<int>> stream;
  final opened = Completer<void>(),
      cancelling = Completer<void>(),
      release = Completer<void>();
  bool closed = false;
  @override
  Future<int> length() async => 8;
  @override
  Stream<List<int>> openRead([int? start, int? end]) => stream.stream;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class MemoryUploadFile implements File {
  @override
  final String path = 'synthetic-memory-upload';
  @override
  Future<int> length() async => 8;
  @override
  Stream<List<int>> openRead([int? start, int? end]) =>
      Stream.value(List.filled(8, 0));
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Matcher uploadError(String code) => throwsA(
  isA<PluginExecutionException>().having((e) => e.code, 'code', code),
);

void main() {
  late Directory directory;
  late File input;
  late SourceHostBridge bridge;
  late UploadPeer peer;
  late PluginManifest engine;
  late SourceInstance instance;
  late SourceImageSearchDescription description;
  late bool current;
  late Duration now;
  final leases = <SourceImageUploadLease>[];

  SourceImageUploadLease lease({int responseLimit = 1024, File? uploadFile}) {
    final value = SourceImageUploadLease(
      manifest: engine,
      instance: instance,
      description: description,
      file: uploadFile ?? input,
      mimeType: 'image/png',
      bytes: 8,
      width: 1,
      height: 1,
      attemptId: 'synthetic-attempt',
      maxResponseBytes: responseLimit,
      clock: () => now,
      checkCurrent: () {
        if (!current) {
          throw const PluginExecutionException(
            'Synthetic stale context',
            code: 'auth_changed',
          );
        }
      },
    );
    leases.add(value);
    return value;
  }

  Map<String, dynamic> arguments(SourceImageUploadLease value) => {
    'inputHandle': value.inputHandle,
    'attemptId': 'synthetic-attempt',
    'url': 'https://search.example/search',
  };

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final store = SourceStore(
      await SharedPreferences.getInstance(),
      SourceSecrets(
        read: (_) async => null,
        write: (_, _) async {},
        delete: (_) async {},
      ),
    );
    directory = await Directory.systemTemp.createTemp('image-upload-lease-');
    input = await File(
      '${directory.path}/private-account-picture.png',
    ).writeAsBytes([137, 80, 78, 71, 13, 10, 26, 10]);
    peer = UploadPeer();
    bridge = SourceHostBridge(
      store,
      http: Dio()..httpClientAdapter = peer,
      platformCall: (_, _, _, _) async => null,
    );
    engine = PluginManifest.fromJson(manifest(service: true));
    instance = const SourceInstance(
      id: 'engine.one',
      pluginId: 'legacy',
      name: 'Synthetic engine',
      role: SourcePluginRole.imageSearch,
    );
    description = SourceDescription.fromJson(searchDeclaration()).imageSearch!;
    current = true;
    now = Duration.zero;
  });
  tearDown(() async {
    for (final value in leases) {
      await value.close();
    }
    leases.clear();
    bridge.http.close(force: true);
    await directory.delete(recursive: true);
  });

  for (final scenario in ['allowed', 'replay', 'outside']) {
    test(
      'result redirect $scenario never replays the image or credentials',
      () async {
        final resultPeer = ResultRedirectPeer();
        if (scenario == 'replay') resultPeer.status = 307;
        if (scenario == 'outside') {
          resultPeer.location = 'https://ungranted.example/results';
        }
        bridge.http.httpClientAdapter = resultPeer;
        engine = PluginManifest.fromJson({
          ...engine.toJson(),
          'domains': ['search.example', 'result.example'],
          'requiredHostCapabilities': [
            'imageSearch.service',
            'imageUpload.scoped',
            'imageUpload.resultRedirect',
          ],
        });
        description = SourceImageSearchDescription.fromJson({
          ...searchDeclaration()['imageSearch'] as Map,
          'resultTargets': [
            {'origin': 'https://result.example', 'path': '/results'},
          ],
        });
        final value = lease();
        final send = value.send(bridge, engine, instance, {
          ...arguments(value),
          'responseType': 'text',
          'headers': {'Authorization': 'Bearer receiver-secret'},
        }, CancelToken());
        if (scenario != 'allowed') {
          await expectLater(send, uploadError('redirect'));
          expect(resultPeer.requests, hasLength(1));
        } else {
          final response = await send;
          expect(response['data'], '<html>No hits found</html>');
          expect(resultPeer.requests.map((r) => r.method), ['POST', 'GET']);
          final result = resultPeer.requests.last;
          expect(result.data, isNull);
          expect(
            result.headers.keys.map((k) => k.toLowerCase()),
            isNot(contains('authorization')),
          );
          expect(
            result.headers.keys.map((k) => k.toLowerCase()),
            isNot(contains('cookie')),
          );
        }
        expect(resultPeer.bodies, hasLength(1));
      },
    );
  }

  test(
    'slow small chunks remain live for longer than the receive idle timeout',
    () async {
      late StreamController<Uint8List> body;
      Timer? timer;
      body = StreamController<Uint8List>(
        onListen: () {
          body.add(Uint8List.fromList(utf8.encode('{"padding":"')));
          timer = Timer.periodic(const Duration(seconds: 5), (tick) {
            body.add(Uint8List.fromList(utf8.encode('x')));
            if (tick.tick == 5) {
              tick.cancel();
              body.add(Uint8List.fromList(utf8.encode('"}')));
              unawaited(body.close());
            }
          });
        },
      );
      peer.respond = (_) async => ResponseBody(
        body.stream,
        200,
        headers: {
          'content-type': ['application/json'],
        },
      );
      final value = lease(uploadFile: MemoryUploadFile());
      try {
        final result = await value.send(
          bridge,
          engine,
          instance,
          arguments(value),
          CancelToken(),
        );
        expect(result['data'], {'padding': 'xxxxx'});
      } finally {
        timer?.cancel();
        await value.close();
        unawaited(body.close());
      }
    },
  );

  for (final connectionFailure in [false, true]) {
    test(
      'close waits for the input reader during ${connectionFailure ? 'early connection failure' : 'send cancellation'}',
      () async {
        final file = GatedUploadFile(input.path);
        late StreamSubscription<Uint8List> body;
        final errors = <Object>[];
        peer.onFetch = (options, stream, cancel) async {
          body = stream.listen((_) {}, onError: errors.add);
          await file.opened.future;
          if (!connectionFailure) await cancel;
          throw DioException.connectionError(
            requestOptions: options,
            reason: 'Synthetic early failure',
          );
        };
        final value = lease(uploadFile: file);
        final rejected = expectLater(
          value.send(bridge, engine, instance, arguments(value), CancelToken()),
          uploadError(connectionFailure ? 'network' : 'cancelled'),
        );
        await file.opened.future;
        if (connectionFailure) await file.cancelling.future;
        var finished = false;
        final closing = value.close().then((_) {
          finished = true;
        });
        await file.cancelling.future;
        try {
          await Future<void>.delayed(Duration.zero);
          expect(finished, isFalse);
          expect(file.closed, isFalse);
        } finally {
          file.release.complete();
          await closing;
          await rejected;
          await body.cancel();
          await file.stream.close();
        }
        expect(file.closed, isTrue);
      },
    );
  }

  test(
    'a bounded response split into tiny chunks finishes and cleans up',
    () async {
      final bytes = utf8.encode(jsonEncode({'padding': 'x' * 8192}));
      peer.respond = (_) async => ResponseBody(
        Stream.fromIterable(bytes.map((byte) => Uint8List.fromList([byte]))),
        200,
        headers: {
          'content-type': ['application/json'],
        },
      );
      final value = lease(responseLimit: 16384);
      final result = await value.send(
        bridge,
        engine,
        instance,
        arguments(value),
        CancelToken(),
      );
      expect((result['data'] as Map)['padding'], hasLength(8192));
      await value.close();
    },
  );

  test(
    'multipart sends only the owned file with a fixed filename and bounded fields',
    () async {
      final value = lease();
      final result = await value.send(bridge, engine, instance, {
        ...arguments(value),
        'fileField': 'image',
        'fields': {'mode': 'color'},
        'headers': {'X-Api-Key': 'synthetic-engine-key'},
      }, CancelToken());
      expect(result['data'], {'items': []});
      expect(result['headers'], {'retry-after': '2'});
      final request = peer.requests.single;
      expect(request.method, 'POST');
      expect(request.responseType, ResponseType.stream);
      expect(request.followRedirects, isFalse);
      expect(request.headers['X-Api-Key'], 'synthetic-engine-key');
      final body = utf8.decode(peer.bodies.single, allowMalformed: true);
      expect(body, contains('filename="image.png"'));
      expect(body, contains('name="image"'));
      expect(body, contains('name="mode"'));
      expect(body, isNot(contains('private-account-picture')));
      expect(body, isNot(contains(directory.path)));
      await expectLater(
        value.send(bridge, engine, instance, arguments(value), CancelToken()),
        uploadError('upload_grant'),
      );
      expect(peer.requests, hasLength(1));
    },
  );

  test(
    'wrong handle, attempt, instance, path and script file arguments send no bytes',
    () async {
      final value = lease();
      for (final change in <Map<String, dynamic>>[
        {'inputHandle': 'unknown'},
        {'attemptId': 'another'},
        {'url': 'https://search.example/other'},
        {'url': 'https://other.example/search'},
        {'url': 'https://search.example/%73earch'},
        {'url': 'http://search.example/search'},
        {'file': input.path},
        {
          'headers': {'Content-Length': '1'},
        },
        {
          'headers': {'Cookie': 'synthetic'},
        },
        {
          'fields': {'file': 'ambiguous'},
        },
      ]) {
        await expectLater(
          value.send(bridge, engine, instance, {
            ...arguments(value),
            ...change,
          }, CancelToken()),
          uploadError('upload_grant'),
        );
      }
      await expectLater(
        value.send(
          bridge,
          engine,
          instance.copyWith(config: {'different': true}),
          arguments(value),
          CancelToken(),
        ),
        uploadError('upload_grant'),
      );
      expect(peer.requests, isEmpty);
    },
  );

  test(
    'manifest domains, stale context and expired grants are checked before file or network use',
    () async {
      final value = lease();
      final otherDomains = PluginManifest.fromJson({
        ...manifest(service: true),
        'domains': ['elsewhere.example'],
      });
      await expectLater(
        value.send(
          bridge,
          otherDomains,
          instance,
          arguments(value),
          CancelToken(),
        ),
        uploadError('upload_grant'),
      );
      current = false;
      await expectLater(
        value.send(bridge, engine, instance, arguments(value), CancelToken()),
        uploadError('auth_changed'),
      );
      current = true;
      now = const Duration(minutes: 3);
      await expectLater(
        value.send(bridge, engine, instance, arguments(value), CancelToken()),
        uploadError('upload_grant'),
      );
      expect(peer.requests, isEmpty);
    },
  );

  test('redirect never resends a multipart body', () async {
    peer.respond = (_) async => ResponseBody.fromString(
      '',
      307,
      headers: {
        'location': ['https://search.example/search'],
      },
    );
    final value = lease();
    await expectLater(
      value.send(bridge, engine, instance, arguments(value), CancelToken()),
      uploadError('redirect'),
    );
    expect(peer.requests, hasLength(1));
  });

  test(
    'stream bytes are bounded before JSON decoding regardless of content-length',
    () async {
      var cancelled = false;
      final body = StreamController<Uint8List>(
        onCancel: () {
          cancelled = true;
        },
      );
      peer.respond = (_) async => ResponseBody(
        body.stream,
        200,
        headers: {
          'content-type': ['application/json'],
          'content-length': ['1'],
        },
      );
      final value = lease(responseLimit: 16);
      final rejected = expectLater(
        value.send(bridge, engine, instance, arguments(value), CancelToken()),
        uploadError('content'),
      );
      body.add(Uint8List.fromList(utf8.encode('{"secret":"')));
      body.add(Uint8List(32));
      await rejected;
      expect(cancelled, isTrue);
      await body.close();
    },
  );

  test(
    'cancel during a stalled response closes its subscription and close waits for the send',
    () async {
      final started = Completer<void>();
      var subscriptionClosed = false;
      final body = StreamController<Uint8List>(
        onListen: () => started.complete(),
        onCancel: () {
          subscriptionClosed = true;
        },
      );
      peer.respond = (_) async => ResponseBody(
        body.stream,
        200,
        headers: {
          'content-type': ['application/json'],
        },
      );
      final value = lease();
      final rejected = expectLater(
        value.send(bridge, engine, instance, arguments(value), CancelToken()),
        uploadError('cancelled'),
      );
      await started.future;
      await value.close();
      await rejected;
      expect(subscriptionClosed, isTrue);
      expect(await input.exists(), isTrue);
      await body.close();
    },
  );

  test(
    'late response after revocation is rejected rather than published',
    () async {
      peer.respond = (_) async {
        current = false;
        return ResponseBody.fromString(
          '{"items":[]}',
          200,
          headers: {
            'content-type': ['application/json'],
          },
        );
      };
      final value = lease();
      await expectLater(
        value.send(bridge, engine, instance, arguments(value), CancelToken()),
        uploadError('auth_changed'),
      );
    },
  );
}
