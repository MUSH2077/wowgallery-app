import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show debugPrintSynchronously;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/host_bridge.dart';
import 'package:wowgallery/plugins/platform_bridge.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_auth.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/source_store.dart';

const _prefix = 'completed-auth context: ';
const _coverKey = 'wowgallery_favorite_cover_epoch:one';
const _oldToken = 'synthetic-old';
const _newToken = 'synthetic-renewed';
const _otherToken = 'synthetic-other';
const _cancelled = PluginExecutionException('请求已取消', code: 'cancelled');
const _changed = PluginExecutionException('账号已变化，请重新加载', code: 'auth_changed');

class _Preferences extends InMemorySharedPreferencesStore {
  _Preferences(this.trace) : super.empty();
  final List<String> trace;
  final writes = <String>[];
  int started = 0, settled = 0;

  @override
  Future<bool> setValue(String type, String key, Object value) async {
    writes.add(key);
    trace.add('preference:$key');
    started++;
    try {
      return await super.setValue(type, key, value);
    } finally {
      settled++;
    }
  }
}

class _Bridge extends SourceHostBridge {
  _Bridge(
    super.store,
    PlatformSourceBridge platform,
    this.trace,
    this.violations,
  ) : super(platformCall: platform.call);
  final List<String> trace, violations;
  final operations = <String>[];
  int started = 0, settled = 0;

  @override
  Future<Object?> call(
    PluginManifest manifest,
    SourceInstance instance,
    String operation,
    Map<String, dynamic> arguments,
    CancelToken cancel, {
    bool allowReadOnlyHttpWrite = false,
  }) async {
    if (instance.id != 'one' ||
        !{'secretWrite', 'credentials'}.contains(operation)) {
      violations.add('bridge:$operation');
      throw StateError('SYNTHETIC_PROTOCOL: unexpected bridge operation');
    }
    operations.add(operation);
    trace.add('bridge:$operation');
    started++;
    try {
      return await super.call(
        manifest,
        instance,
        operation,
        arguments,
        cancel,
        allowReadOnlyHttpWrite: allowReadOnlyHttpWrite,
      );
    } finally {
      settled++;
    }
  }
}

class _Registry extends SourceRegistry {
  _Registry(
    super.store,
    super.packages,
    super.bridge,
    super.platform,
    this.trace,
  ) : super(useHostPersistence: false);
  final List<String> trace;
  bool beginActive = false, captureDuringBegin = false;
  int beginReturns = 0, returnRevision = -1, returnAccount = -1;
  int beginStarted = 0, beginSettled = 0;
  int captureRevision = -1;

  @override
  Future<Map<String, dynamic>> call(
    String id,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  }) async {
    if (id != 'one' || operation != 'beginAuth') {
      throw StateError('SYNTHETIC_PROTOCOL: unexpected source operation');
    }
    beginActive = true;
    beginStarted++;
    trace.add('begin-enter');
    try {
      final result = await super.call(
        id,
        operation,
        parameters,
        cancellation: cancellation,
      );
      beginReturns++;
      returnRevision = store.secrets.revision(id);
      returnAccount = accountVersion(id);
      trace.add('begin-return');
      return result;
    } finally {
      beginActive = false;
      beginSettled++;
    }
  }

  @override
  SourceAuthenticationContext captureCompletedAuthentication(String id) {
    captureDuringBegin = beginActive;
    captureRevision = store.secrets.revision(id);
    trace.add('capture');
    return super.captureCompletedAuthentication(id);
  }
}

class _Outcome<T> {
  _Outcome.value(this.value) : error = null, stack = null;
  _Outcome.error(this.error, this.stack) : value = null;
  final T? value;
  final Object? error;
  final StackTrace? stack;
}

class _Fixture {
  _Fixture(
    this.registry,
    this.storage,
    this.bridge,
    this.secretWrites,
    this.trace,
  );
  final _Registry registry;
  final _Preferences storage;
  final _Bridge bridge;
  final List<String> secretWrites, trace;
  final cancellation = PluginCancellation();
  final pending = <Future<void>>[];
  final originalErrors = <({Object error, StackTrace stack})>[];
  int producersStarted = 0, producersSettled = 0, verifiedErrors = 0;
  SourceStore get store => registry.store;

  Future<_Outcome<T>> observe<T>(Future<T> work) {
    producersStarted++;
    final result = work.then<_Outcome<T>>(
      _Outcome<T>.value,
      onError: (Object error, StackTrace stack) {
        originalErrors.add((error: error, stack: stack));
        return _Outcome<T>.error(error, stack);
      },
    );
    pending.add(
      result.then<void>((_) {
        producersSettled++;
      }),
    );
    return result;
  }

  void expectOriginalError<T>(
    _Outcome<T> result,
    Object expected,
    String frame,
  ) {
    final original = originalErrors.single;
    expect(result.error, same(expected));
    expect(result.error, same(original.error));
    expect(result.stack, same(original.stack));
    expect(result.stack.toString(), contains(frame));
    verifiedErrors++;
  }

  Future<_Outcome<Map<String, dynamic>>> begin() => observe(
    SourceAuthentication(registry).begin('one', cancellation: cancellation),
  );

  Future<void> expectState({
    int account = 0,
    bool callback = false,
    bool renewed = false,
  }) async {
    expect(registry.accountVersion('one'), account);
    expect(registry.accountVersion('other'), 0);
    expect(registry.favoriteCoverEpoch('one'), account);
    expect(registry.favoriteCoverEpoch('other'), 0);
    expect(store.secrets.revision('one'), renewed ? 1 : 0);
    expect(store.secrets.revision('other'), 0);
    expect(
      await store.secrets.read('one', 'authToken'),
      renewed ? _newToken : _oldToken,
    );
    expect(await store.secrets.read('other', 'authToken'), _otherToken);
    expect(
      secretWrites,
      renewed ? ['wowgallery_source:one:authToken'] : isEmpty,
    );
    expect(storage.writes, [
      if (callback) 'flutter.${SourceAuthentication.pendingKey}',
      if (account == 1) 'flutter.$_coverKey',
    ]);
  }

  void report(String scenario, {Object? error}) {
    debugPrintSynchronously(
      'CONTEXT_SAFETY_OBS: ${jsonEncode({'scenario': scenario, 'errorCode': error is PluginExecutionException ? error.code : null, 'account': registry.accountVersion('one'), 'otherAccount': registry.accountVersion('other'), 'cover': registry.favoriteCoverEpoch('one'), 'otherCover': registry.favoriteCoverEpoch('other'), 'preferenceWrites': storage.writes.length, 'secretWrites': secretWrites.length, 'revision': store.secrets.revision('one'), 'otherRevision': store.secrets.revision('other'), 'beginReturns': registry.beginReturns, 'returnRevision': registry.returnRevision, 'returnAccount': registry.returnAccount, 'captureRevision': registry.captureRevision, 'captureDuringBegin': registry.captureDuringBegin, 'bridgeOperations': bridge.operations})}',
    );
  }
}

Future<_Fixture> _fixture({bool callback = false, bool renew = false}) async {
  if (Platform.isAndroid || Platform.isIOS) {
    throw StateError('Synthetic context tests run on the computer only');
  }
  final directory = await Directory.systemTemp.createTemp(
    'auth-context-safety-',
  );
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final previousHandler = messenger.allMessagesHandler;
  final previousPreferences = SharedPreferencesStorePlatform.instance;
  final trace = <String>[], violations = <String>[], secretWrites = <String>[];
  _Fixture? fixture;
  _Registry? registry;
  SourceStore? ownedStore;
  messenger.allMessagesHandler = (channel, handler, message) async {
    violations.add('platform:$channel');
    throw StateError('SYNTHETIC_PROTOCOL: unexpected platform channel');
  };
  addTearDown(() async {
    final failures = <({String stage, Object error, StackTrace stack})>[];
    Future<void> clean(String stage, FutureOr<void> Function() action) async {
      try {
        await Future<void>.sync(action).timeout(const Duration(seconds: 10));
      } on Object catch (error, stack) {
        failures.add((stage: stage, error: error, stack: stack));
      }
    }

    final value = fixture;
    if (value != null) {
      value.cancellation.cancel();
      await clean('settle producers', () async {
        await Future.wait(value.pending);
      });
    }
    final source = registry;
    if (source != null) {
      await clean('close playback', source.closePlayback);
      await clean('dispose registry', source.disposeCache);
    }
    if (value != null) {
      await clean('verify real producer settlement', () {
        expect(value.producersSettled, value.producersStarted);
        expect(value.registry.beginActive, isFalse);
        expect(value.registry.beginSettled, value.registry.beginStarted);
        expect(value.bridge.settled, value.bridge.started);
        expect(value.storage.settled, value.storage.started);
      });
    }
    if (failures.isNotEmpty) {
      try {
        stderr.writeln(
          'PROTECTION_STOP: ${jsonEncode([
            for (final failure in failures) {'stage': failure.stage, 'type': failure.error.runtimeType.toString(), 'error': failure.error.toString(), 'stack': failure.stack.toString()},
          ])}',
        );
        await stderr.flush().timeout(const Duration(seconds: 2));
      } finally {
        exit(70);
      }
    }
    try {
      ownedStore?.dispose();
      expect(violations, isEmpty, reason: 'SYNTHETIC_PROTOCOL');
    } finally {
      messenger.allMessagesHandler = previousHandler;
      SharedPreferences.setMockInitialValues({});
      SharedPreferencesStorePlatform.instance = previousPreferences;
      if (directory.parent.absolute.path !=
              Directory.systemTemp.absolute.path ||
          !directory.path
              .split(Platform.pathSeparator)
              .last
              .startsWith('auth-context-safety-')) {
        throw StateError('Refusing cleanup outside the allocated fixture');
      }
      await directory.delete(recursive: true);
    }
    if (value != null) {
      debugPrintSynchronously(
        'CONTEXT_SAFETY_CLEANUP: ${jsonEncode({
          'started': value.producersStarted,
          'settled': value.producersSettled,
          'beginStarted': value.registry.beginStarted,
          'beginSettled': value.registry.beginSettled,
          'bridgeStarted': value.bridge.started,
          'bridgeSettled': value.bridge.settled,
          'preferenceStarted': value.storage.started,
          'preferenceSettled': value.storage.settled,
          'errors': value.originalErrors.length,
          'verifiedErrors': value.verifiedErrors,
          'originalErrors': [
            for (final error in value.originalErrors) {'type': error.error.runtimeType.toString(), 'code': error.error is PluginExecutionException ? (error.error as PluginExecutionException).code : null, 'stack': error.stack.toString()},
          ],
          'protocolViolations': violations.length,
          'directoryRemoved': !await directory.exists(),
          'handlerRestored': identical(messenger.allMessagesHandler, previousHandler),
          'preferencesRestored': identical(SharedPreferencesStorePlatform.instance, previousPreferences),
        })}',
      );
    }
  });
  SharedPreferences.setMockInitialValues({});
  final storage = _Preferences(trace);
  SharedPreferencesStorePlatform.instance = storage;
  final preferences = await SharedPreferences.getInstance();
  await preferences.setString(
    PluginPackages.installedKey,
    jsonEncode({
      'context-safety': {
        'enabled': true,
        'authorization': {
          'publisher': 'test',
          'permissions': ['auth', 'secrets'],
          'domains': <String>[],
        },
      },
    }),
  );
  final values = <String, String>{
    'wowgallery_source:one:authToken': _oldToken,
    'wowgallery_source:other:authToken': _otherToken,
  };
  void checkKey(String key) {
    if (!key.startsWith('wowgallery_source:one:') &&
        !key.startsWith('wowgallery_source:other:')) {
      violations.add('credential namespace');
      throw StateError('SYNTHETIC_PROTOCOL: unexpected credential namespace');
    }
  }

  final store = SourceStore(
    preferences,
    SourceSecrets(
      read: (key) async {
        checkKey(key);
        return values[key];
      },
      write: (key, value) async {
        checkKey(key);
        if (key != 'wowgallery_source:one:authToken' ||
            value != _newToken ||
            registry?.beginActive != true) {
          violations.add('credential producer');
          throw StateError(
            'SYNTHETIC_PROTOCOL: write outside actual beginAuth',
          );
        }
        secretWrites.add(key);
        trace.add('secret-write');
        values[key] = value;
      },
      delete: (key) async {
        violations.add('credential delete');
        throw StateError('SYNTHETIC_PROTOCOL: unexpected credential delete');
      },
    ),
  );
  ownedStore = store;
  for (final id in ['one', 'other']) {
    await store.save(
      SourceInstance(
        id: id,
        pluginId: 'context-safety',
        name: 'Synthetic source',
        config: {'callback': callback, 'renew': renew},
      ),
    );
  }
  final package = SourcePackage(
    PluginManifest.fromJson({
      'id': 'context-safety',
      'name': 'Synthetic context',
      'version': '1.0.0',
      'sdkMajor': 1,
      'publisher': 'test',
      'permissions': ['auth', 'secrets'],
    }),
    '''
Future<dynamic> sourcePlugin(Map request) async {
  if (request['operation'] == 'describe') return {'operations':['beginAuth']};
  if (request['config']['renew'] == true) {
    await hostCall('secretWrite', {'field':'authToken','value':'synthetic-renewed'});
    final credentials = await hostCall('credentials', {});
    if (credentials['authToken'] != 'synthetic-renewed') return {'_error':'synthetic write missing','code':'fixture'};
  }
  return {'kind':'completed', if(request['config']['callback'] == true)
    'callbackScheme':'synthetic-auth', if(request['config']['callback'] == true)
    'callbackHost':'account', if(request['config']['callback'] == true)
    'codeParameter':'ticket'};
}
''',
  );
  final platform = PlatformSourceBridge(store);
  final bridge = _Bridge(store, platform, trace, violations);
  final createdRegistry = _Registry(
    store,
    PluginPackages(
      directory,
      preferences,
      bundled: {'context-safety': package},
      validate: (_) async {},
    ),
    bridge,
    platform,
    trace,
  );
  registry = createdRegistry;
  final created = _Fixture(
    createdRegistry,
    storage,
    bridge,
    secretWrites,
    trace,
  );
  fixture = created;
  storage.writes.clear();
  storage.started = 0;
  storage.settled = 0;
  trace.clear();
  return created;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('${_prefix}disposed registry capture is cancelled', () async {
    final f = await _fixture();
    await f.registry.disposeCache();
    final result = await f.observe(
      Future<SourceAuthenticationContext>.sync(
        () => f.registry.captureCompletedAuthentication('one'),
      ),
    );
    f.expectOriginalError(
      result,
      _cancelled,
      'SourceRegistry.captureCompletedAuthentication',
    );
    expect(result.value, isNull);
    await f.expectState();
    f.report('disposed capture', error: result.error);
  });
  test('${_prefix}missing instance capture rejects auth_changed', () async {
    final f = await _fixture();
    final result = await f.observe(
      Future<SourceAuthenticationContext>.sync(
        () => f.registry.captureCompletedAuthentication('missing'),
      ),
    );
    f.expectOriginalError(
      result,
      _changed,
      'SourceRegistry.captureCompletedAuthentication',
    );
    expect(result.value, isNull);
    await f.expectState();
    f.report('missing capture', error: result.error);
  });
  test('${_prefix}disposed proof rejects before persistence', () async {
    final f = await _fixture();
    final proof = f.registry.captureCompletedAuthentication('one');
    proof.checkCurrent();
    await f.registry.disposeCache();
    final result = await f.observe(Future<void>.sync(proof.checkCurrent));
    f.expectOriginalError(
      result,
      _cancelled,
      'SourceAuthenticationContext.checkCurrent',
    );
    await f.expectState();
    f.report('disposed proof', error: result.error);
  });
  test(
    '${_prefix}completed callback saves only pending metadata and own epoch',
    () async {
      final f = await _fixture(callback: true);
      final result = await f.begin();
      expect(result.error, isNull);
      final flow = result.value!;
      expect(flow['kind'], 'completed');
      expect(flow['_hostLoginContext'], f.registry.browseSessionContext('one'));
      expect(flow['_hostCredentialRevision'], 0);
      final raw = f.store.preferences.getString(
        SourceAuthentication.pendingKey,
      )!;
      final pending = jsonDecode(raw) as Map;
      expect(pending.keys.toSet(), {
        'instanceId',
        'scheme',
        'host',
        'codeParameter',
        'startedAt',
      });
      expect(pending['instanceId'], 'one');
      expect(pending['scheme'], 'synthetic-auth');
      expect(
        Uri.parse('${pending['scheme']}://${pending['host']}').scheme,
        'synthetic-auth',
      );
      expect(pending['host'], 'account');
      expect(pending['codeParameter'], 'ticket');
      expect(DateTime.tryParse('${pending['startedAt']}'), isNotNull);
      for (final token in [_oldToken, _newToken, _otherToken]) {
        expect(raw, isNot(contains(token)));
        expect(jsonEncode(flow), isNot(contains(token)));
      }
      expect(f.bridge.operations, isEmpty);
      expect(f.registry.returnAccount, 0);
      expect(f.registry.captureDuringBegin, isFalse);
      await f.expectState(account: 1, callback: true);
      f.report('completed callback');
    },
  );
  test(
    '${_prefix}beginAuth bridge credential write remains valid through completion',
    () async {
      final f = await _fixture(renew: true);
      final result = await f.begin();
      expect(result.error, isNull);
      final flow = result.value!;
      expect(flow['kind'], 'completed');
      expect(flow['_hostLoginContext'], f.registry.browseSessionContext('one'));
      expect(flow['_hostCredentialRevision'], 1);
      expect(f.bridge.operations, ['secretWrite', 'credentials']);
      expect(f.registry.beginReturns, 1);
      expect(f.registry.returnRevision, 1);
      expect(f.registry.returnAccount, 0);
      expect(f.registry.captureRevision, 1);
      expect(f.registry.captureDuringBegin, isFalse);
      expect(
        f.trace.indexOf('secret-write'),
        lessThan(f.trace.indexOf('begin-return')),
      );
      expect(
        f.trace.indexOf('begin-return'),
        lessThan(f.trace.indexOf('capture')),
      );
      expect(
        f.store.preferences.getString(SourceAuthentication.pendingKey),
        isNull,
      );
      for (final token in [_oldToken, _newToken, _otherToken]) {
        expect(jsonEncode(flow), isNot(contains(token)));
      }
      await f.expectState(account: 1, renewed: true);
      f.report('internal beginAuth write');
    },
  );
}
