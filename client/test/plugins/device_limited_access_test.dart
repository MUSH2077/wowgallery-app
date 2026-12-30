import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/source_session.dart';
import 'package:wowgallery/plugins/host_bridge.dart';
import 'package:wowgallery/plugins/platform_bridge.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_auth.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/source_store.dart';

// Frozen inventory: controls run before the two permission-lifecycle targets.
const _names = [
  'limited-video: delayed permission times out and late grant permits fresh browse',
  'limited-video: limited access uses visual 3 and video 2 without broad requests',
  'limited-video: zero-count album is empty and fresh load recovers',
  'limited-video: empty native list is empty and fresh load recovers',
  'limited-video: album-name query excludes and empty-query fresh load recovers',
  'limited-video: late first-instance response preserves second-instance albums',
  'limited-video: completed permission invalidates a reusable empty snapshot',
  'limited-video: pre-grant pending empty response cannot replace fresh albums',
];
const _photoChannel = 'com.fluttercandies/photo_manager';
const _videoParameters = <String, dynamic>{'entry': 'videos', 'query': ''};
const _codec = StandardMethodCodec();

class _AlbumGate {
  final entered = Completer<void>();
  final reply = Completer<List<Map<String, Object>>>();
}

/// No delegate/fallback is called, including for an unexpected channel.
class _NativePhotos {
  _NativePhotos(this.directory);
  final Directory directory;
  final violations = <String>[];
  final calls = <({String method, Map<String, dynamic> arguments})>[];
  final gates = <_AlbumGate>[];
  final permissionEntered = Completer<void>();
  final permissionReturned = Completer<void>();
  Completer<int>? permissionReply;
  _AlbumGate? nextAlbum;
  int count = 1;
  bool emptyNativeList = false;
  int _active = 0;
  Completer<void>? _idle;

  Future<void> get idle => _idle?.future ?? Future<void>.value();

  _AlbumGate holdAlbums() {
    final gate = _AlbumGate();
    gates.add(gate);
    nextAlbum = gate;
    return gate;
  }

  void releaseAll() {
    if (permissionReply case final reply? when !reply.isCompleted) {
      reply.complete(4);
    }
    for (final gate in gates) {
      if (!gate.reply.isCompleted) gate.reply.complete([]);
    }
  }

  Never reject(String message) {
    violations.add(message);
    throw StateError('SYNTHETIC_PROTOCOL: $message');
  }

  List<Map<String, Object>> get rows => emptyNativeList
      ? []
      : [
          {
            'id': 'synthetic-video-album',
            'name': 'Synthetic Videos',
            'assetCount': count,
            'isAll': true,
          },
        ];

  Future<ByteData?> intercept(
    String channel,
    MessageHandler? ignoredHandler,
    ByteData? message,
  ) async {
    if (_active++ == 0) _idle = Completer<void>();
    try {
      if (message == null) reject('null platform message');
      final call = _codec.decodeMethodCall(message);
      if (channel == 'plugins.flutter.io/path_provider') {
        if (call.method != 'getApplicationSupportDirectory') {
          reject('unexpected path-provider method ${call.method}');
        }
        return _codec.encodeSuccessEnvelope(directory.path);
      }
      if (channel != _photoChannel) reject('unexpected channel $channel');
      final args = Map<String, dynamic>.from(call.arguments as Map);
      calls.add((method: call.method, arguments: args));
      Object? result;
      switch (call.method) {
        case 'requestPermissionExtend':
        case 'getPermissionState':
          final option = Map<String, dynamic>.from(
            args['androidPermission'] as Map,
          );
          final expected = call.method == 'requestPermissionExtend' ? 3 : 2;
          if (option['type'] != expected || option['mediaLocation'] != false) {
            reject('unexpected permission type or location scope');
          }
          if (call.method == 'requestPermissionExtend') {
            if (!permissionEntered.isCompleted) permissionEntered.complete();
            result = permissionReply == null
                ? 4
                : await permissionReply!.future;
            count = 1;
            emptyNativeList = false;
            if (!permissionReturned.isCompleted) permissionReturned.complete();
          } else {
            result = 4; // photo_manager PermissionState.limited.
          }
        case 'getAssetPathList':
          if (args['type'] != 2 ||
              args['hasAll'] != true ||
              args['onlyAll'] != false ||
              args['option'] != null) {
            reject('unexpected album type or filter');
          }
          final gate = nextAlbum;
          nextAlbum = null;
          if (gate != null) {
            gate.entered.complete();
            result = {'data': await gate.reply.future};
          } else {
            result = {'data': rows};
          }
        case 'getAssetCountFromPath':
          if (args['id'] != 'synthetic-video-album' ||
              args['type'] != 2 ||
              args['option'] != null) {
            reject('unexpected album count request');
          }
          result = count;
        default:
          reject('unexpected photo method ${call.method}');
      }
      return _codec.encodeSuccessEnvelope(result);
    } finally {
      if (--_active == 0) _idle!.complete();
    }
  }
}

class _Fixture {
  _Fixture(this.registry, this.native);
  final SourceRegistry registry;
  final _NativePhotos native;
  final sessions = <SourceSessionController>[];
  final observed = <Future<Object>>[];
  final authenticationCancellations = <PluginCancellation>[];

  Future<Map<String, dynamic>> authorize() {
    final cancellation = PluginCancellation();
    authenticationCancellations.add(cancellation);
    return SourceAuthentication(
      registry,
    ).begin('limited-one', cancellation: cancellation);
  }

  SourceSessionController session([String id = 'limited-one']) {
    final value = SourceSessionController(registry, id);
    sessions.add(value);
    return value;
  }

  Future<SourceBrowseSnapshot> load(
    SourceSessionController session, {
    String query = '',
  }) => session.load(
    'videos',
    'browse',
    {..._videoParameters, 'query': query},
    refreshOn: {},
    primary: true,
  );

  // Attach an error listener before releasing a deliberately late native call.
  // Each test checks its observed result; cleanup also waits for every terminal.
  Future<Object> observe<T extends Object>(Future<T> pending) {
    final result = pending.then<Object>(
      (value) => value,
      onError: (Object error, StackTrace stack) => error,
    );
    observed.add(result);
    return result;
  }
}

Future<_Fixture> _fixture({Duration? deadline}) async {
  final directory = await Directory.systemTemp.createTemp(
    'wowgallery-limited-video-',
  );
  final native = _NativePhotos(directory);
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final previous = messenger.allMessagesHandler;
  messenger.allMessagesHandler = native.intercept;
  _Fixture? fixture;
  SourceStore? store;
  addTearDown(() async {
    final failures = <String>[];
    Future<void> clean(String stage, FutureOr<void> Function() action) async {
      try {
        await Future<void>.sync(action).timeout(const Duration(seconds: 10));
      } on Object catch (error) {
        failures.add('$stage:${error.runtimeType}');
      }
    }

    final value = fixture;
    if (value != null) {
      for (final cancellation in value.authenticationCancellations) {
        await clean('cancel authentication', () => cancellation.cancel());
      }
      for (final session in value.sessions) {
        await clean('dispose session', session.dispose);
      }
    }
    await clean('release synthetic native gates', native.releaseAll);
    if (value != null) {
      await clean('settle observed requests', () async {
        await Future.wait(value.observed);
      });
      await clean('close playback', value.registry.closePlayback);
      await clean('dispose registry', value.registry.disposeCache);
    }
    await clean('drain synthetic platform', () => native.idle);
    if (failures.isNotEmpty) {
      // This sole-file probe must stop with its deny-all interceptor installed.
      // Never delegate or delete fixture files while a worker may still run.
      try {
        stderr.writeln('PROTECTION_STOP: ${failures.join(', ')}');
        await stderr.flush().timeout(const Duration(seconds: 2));
      } finally {
        exit(70);
      }
    }
    try {
      store?.dispose();
      expect(native.violations, isEmpty, reason: 'SYNTHETIC_PROTOCOL');
    } finally {
      messenger.allMessagesHandler = previous;
      // The sole writable folder is the fresh empty fixture created above.
      if (directory.parent.absolute.path !=
              Directory.systemTemp.absolute.path ||
          !directory.path
              .split(Platform.pathSeparator)
              .last
              .startsWith('wowgallery-limited-video-')) {
        throw StateError('Refusing cleanup outside the owned fixture');
      }
      await directory.delete(recursive: true);
    }
  });
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final sourceStore = SourceStore(
    prefs,
    SourceSecrets(
      read: (_) async => native.reject('credential read'),
      write: (_, __) async => native.reject('credential write'),
      delete: (_) async => native.reject('credential delete'),
    ),
  );
  store = sourceStore;
  for (final id in ['limited-one', 'limited-two']) {
    await sourceStore.save(
      SourceInstance(id: id, pluginId: 'device', name: 'Synthetic device'),
    );
  }
  final package = SourcePackage(
    PluginManifest.fromJson(
      jsonMap(
        jsonDecode(
          await File('../plugins/device/manifest.json').readAsString(),
        ),
      ),
    ),
    await File('../plugins/device/main.dart').readAsString(),
  );
  if (deadline != null) {
    // The short deadline exercises a pending platform permission, not cold
    // parsing of the device plugin. Load its declaration without any host I/O.
    await const PluginRuntime().execute(
      source: package.source,
      request: const {'operation': 'describe'},
      host: (method, _) async => native.reject('unexpected setup call $method'),
    );
  }
  final platform = PlatformSourceBridge(sourceStore);
  final created = _Fixture(
    SourceRegistry(
      sourceStore,
      PluginPackages(
        directory,
        prefs,
        bundled: {'device': package},
        validate: (_) async {},
      ),
      SourceHostBridge(sourceStore, platformCall: platform.call),
      platform,
      runtime: PluginRuntime(deadline: deadline ?? const Duration(seconds: 30)),
      useHostPersistence: false,
    ),
    native,
  );
  fixture = created;
  return created;
}

List<Map<String, dynamic>> _albums(SourceBrowseSnapshot snapshot) =>
    jsonMaps(snapshot.data['collections']);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(_names[0], () async {
    final f = await _fixture(deadline: const Duration(seconds: 2));
    f.native.permissionReply = Completer<int>();
    final before = f.registry.browseSessionContext('limited-one');
    final authentication = f.observe(f.authorize());
    await f.native.permissionEntered.future.timeout(const Duration(seconds: 5));
    final outcome = await authentication;
    expect(
      outcome,
      isA<PluginExecutionException>().having((e) => e.code, 'code', 'timeout'),
    );
    f.native.permissionReply!.complete(4);
    await f.native.permissionReturned.future;
    final fresh = await f.load(f.session());
    expect(_albums(fresh), hasLength(1));
    expect(f.registry.browseSessionContext('limited-one'), before);
  });

  test(_names[1], () async {
    final f = await _fixture();
    final result = await f.authorize();
    expect(result['kind'], 'completed');
    expect(result['status'], 'limited');
    expect(_albums(await f.load(f.session())), hasLength(1));
    expect(f.native.calls.map((call) => call.method), [
      'requestPermissionExtend',
      'getPermissionState',
      'getAssetPathList',
      'getAssetCountFromPath',
    ]);
  });

  for (final emptyNative in [false, true]) {
    test(_names[emptyNative ? 3 : 2], () async {
      final f = await _fixture();
      final session = f.session();
      f.native.count = 0;
      f.native.emptyNativeList = emptyNative;
      expect(_albums(await f.load(session)), isEmpty);
      f.native.count = 1;
      f.native.emptyNativeList = false;
      expect(_albums(await f.load(session)), hasLength(1));
    });
  }

  test(_names[4], () async {
    final f = await _fixture();
    final session = f.session();
    expect(_albums(await f.load(session, query: 'not-an-album-name')), isEmpty);
    expect(_albums(await f.load(session)), hasLength(1));
  });

  test(_names[5], () async {
    final f = await _fixture();
    final first = f.session();
    final second = f.session('limited-two');
    final observer = SourceSessionRouteObserver()
      ..sessions.addAll([first, second])
      ..selectInstance('limited-one');
    final old = f.native.holdAlbums();
    final pending = f.observe(f.load(first));
    await old.entered.future.timeout(const Duration(seconds: 5));
    observer.selectInstance('limited-two');
    expect(_albums(await f.load(second)), hasLength(1));
    old.reply.complete([]);
    expect(
      await pending,
      isA<PluginExecutionException>().having(
        (e) => e.code,
        'code',
        isIn(['cancelled', 'auth_changed']),
      ),
    );
    final page = second.page(
      'videos',
      SourceSessionController.queryKey('browse', _videoParameters),
    );
    expect(page, isNotNull);
    expect(_albums(page!), hasLength(1));
  });

  test(_names[6], () async {
    final f = await _fixture();
    final session = f.session();
    f.native.count = 0;
    expect(_albums(await f.load(session)), isEmpty);
    expect((await f.authorize())['kind'], 'completed');
    final cached = session.page(
      'videos',
      SourceSessionController.queryKey('browse', _videoParameters),
    );
    // This is the public loaded/stale state consumed by SourceBrowser._restore.
    // Capture it before the fresh-load control mutates the snapshot in place.
    final reusableEmpty =
        cached != null &&
        cached.loaded &&
        !cached.stale &&
        _albums(cached).isEmpty;
    expect(_albums(await f.load(session)), hasLength(1));
    expect(
      reusableEmpty,
      isFalse,
      reason:
          'CACHE_TARGET: completed permission left the old empty page reusable',
    );
  });

  test(_names[7], () async {
    final f = await _fixture();
    final session = f.session();
    final old = f.native.holdAlbums();
    final pending = f.observe(f.load(session));
    await old.entered.future.timeout(const Duration(seconds: 5));
    expect((await f.authorize())['kind'], 'completed');
    final fresh = f.observe(f.load(session));
    old.reply.complete([]);
    final previous = await pending;
    if (previous is! SourceBrowseSnapshot) {
      expect(
        previous,
        isA<PluginExecutionException>().having(
          (e) => e.code,
          'code',
          isIn(['cancelled', 'auth_changed']),
        ),
      );
    }
    final result = await fresh;
    expect(result, isA<SourceBrowseSnapshot>());
    expect(
      _albums(result as SourceBrowseSnapshot),
      hasLength(1),
      reason:
          'PENDING_TARGET: pre-grant empty request replaced post-grant albums',
    );
  });
}
