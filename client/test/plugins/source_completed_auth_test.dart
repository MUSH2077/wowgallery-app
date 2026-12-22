import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrintSynchronously;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/core/network/system_proxy.dart';
import 'package:wowgallery/plugins/host_bridge.dart';
import 'package:wowgallery/plugins/platform_bridge.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_auth.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/source_store.dart';

const _coverKey = 'wowgallery_favorite_cover_epoch:one';
const _prefix = 'completed-auth: ';
const _packageGapPrefix = 'R3 completed package gap: ';

class _Barrier {
  final entered = Completer<void>();
  final release = Completer<void>();
  Future<void> wait() async {
    if (!entered.isCompleted) entered.complete();
    await release.future;
  }

  void finish() {
    if (!release.isCompleted) release.complete();
  }
}

/// Like the existing ControlledPreferences fixture, with a gate after the
/// synthetic backend has applied the write, before its completion is returned.
class _CompletionPreferences extends InMemorySharedPreferencesStore {
  _CompletionPreferences() : super.empty();
  _Barrier? nextCoverReply;
  Object? failure;
  bool reject = false;
  int coverWrites = 0;

  @override
  Future<bool> setValue(String type, String key, Object value) async {
    if (key != 'flutter.$_coverKey') return super.setValue(type, key, value);
    coverWrites++;
    if (failure case final error?) throw error;
    if (reject) return false;
    final result = await super.setValue(type, key, value);
    final barrier = nextCoverReply;
    nextCoverReply = null;
    if (barrier != null) await barrier.wait();
    return result;
  }
}

class _CompletionRegistry extends SourceRegistry {
  _CompletionRegistry(super.store, super.packages, super.bridge, super.platform)
    : super(useHostPersistence: false);
  _Barrier? nextClose;
  _Barrier? nextCompletion;
  _Barrier? nextPostBeginPackage;
  bool _postBeginPackageArmed = false;
  int completedAcceptCalls = 0;
  int postBeginPackageCalls = 0;
  String? postBeginKind;
  Object? closeFailure;
  int closeCalls = 0;

  @override
  Future<Map<String, dynamic>> call(
    String instanceId,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  }) async {
    final result = await super.call(
      instanceId,
      operation,
      parameters,
      cancellation: cancellation,
    );
    if (instanceId == 'one' &&
        operation == 'beginAuth' &&
        nextPostBeginPackage != null) {
      _postBeginPackageArmed = true;
      postBeginKind = result['kind'] as String?;
    }
    return result;
  }

  @override
  Future<SourcePackage> package(String id) async {
    if (_postBeginPackageArmed && id == 'handoff') {
      _postBeginPackageArmed = false;
      final barrier = nextPostBeginPackage;
      nextPostBeginPackage = null;
      postBeginPackageCalls++;
      if (barrier != null) await barrier.wait();
    }
    return super.package(id);
  }

  @override
  Future<void> closePlayback([String? instanceId]) async {
    closeCalls++;
    final failure = closeFailure;
    closeFailure = null;
    if (failure != null) throw failure;
    if (instanceId == 'one') {
      final barrier = nextClose;
      nextClose = null;
      if (barrier != null) await barrier.wait();
    }
    await super.closePlayback(instanceId);
  }

  @override
  Future<SourceAuthenticationCompletion> acceptCompletedAuthentication(
    String instanceId, {
    required String expectedContext,
    required int expectedCredentialRevision,
    PluginCancellation? cancellation,
  }) async {
    completedAcceptCalls++;
    final completion = await super.acceptCompletedAuthentication(
      instanceId,
      expectedContext: expectedContext,
      expectedCredentialRevision: expectedCredentialRevision,
      cancellation: cancellation,
    );
    final barrier = nextCompletion;
    nextCompletion = null;
    if (barrier != null) await barrier.wait();
    return completion;
  }
}

class _Outcome<T> {
  _Outcome.value(this.value) : error = null, stack = null;
  _Outcome.error(this.error, this.stack) : value = null;
  final T? value;
  final Object? error;
  final StackTrace? stack;
}

enum _Window { playbackClose, preferenceReply, completionReturn }

enum _Change {
  cancellation,
  registryDisposal,
  providerDisposal,
  logout,
  removal,
  instanceDisabled,
  configuration,
  pluginDisabled,
  pluginActivation,
  credentials,
  proxy,
}

class _Fixture {
  _Fixture(this.registry, this.storage);
  final _CompletionRegistry registry;
  final _CompletionPreferences storage;
  SourceStore get store => registry.store;
  SharedPreferences get preferences => store.preferences;
  final cancellation = PluginCancellation();
  final barriers = <_Barrier>[];
  final pending = <Future<void>>[];
  final cleanupFailures = <String>[];
  ProviderContainer? provider;
  bool providerDisposed = false;

  Future<_Outcome<T>> observe<T>(Future<T> work) {
    final result = work.then<_Outcome<T>>(
      _Outcome<T>.value,
      onError: (Object error, StackTrace stack) =>
          _Outcome<T>.error(error, stack),
    );
    pending.add(result.then<void>((_) {}));
    return result;
  }

  Future<_Outcome<Map<String, dynamic>>> begin() => observe(
    SourceAuthentication(registry).begin('one', cancellation: cancellation),
  );

  Future<_Outcome<Object>> handoff({String? context, int? revision}) =>
      observe<Object>(
        registry.acceptCompletedAuthentication(
          'one',
          expectedContext: context ?? registry.browseSessionContext('one'),
          expectedCredentialRevision: revision ?? store.secrets.revision('one'),
          cancellation: cancellation,
        ),
      );

  _Barrier pause(_Window window) {
    final barrier = _Barrier();
    barriers.add(barrier);
    switch (window) {
      case _Window.playbackClose:
        registry.nextClose = barrier;
      case _Window.preferenceReply:
        storage.nextCoverReply = barrier;
      case _Window.completionReturn:
        registry.nextCompletion = barrier;
    }
    return barrier;
  }

  _Barrier pausePostBeginPackage() {
    final barrier = _Barrier();
    barriers.add(barrier);
    registry.nextPostBeginPackage = barrier;
    return barrier;
  }

  void disposeProvider() {
    if (!providerDisposed) {
      providerDisposed = true;
      provider?.dispose();
    }
  }

  Future<void> change(_Change change) async {
    switch (change) {
      case _Change.cancellation:
        cancellation.cancel();
      case _Change.registryDisposal:
        await registry.disposeCache();
      case _Change.providerDisposal:
        disposeProvider();
        await registry.disposeCache();
      case _Change.logout:
        // The existing host logout invalidates this instance after clearing
        // its credential fields; these callbacks only touch a synthetic map.
        await store.secrets.delete('one', 'syntheticCredential');
        await registry.invalidateAccount('one');
      case _Change.removal:
        await preferences.setString(
          SourceStore.instancesKey,
          jsonEncode([store.find('other').toJson()]),
        );
      case _Change.instanceDisabled:
        await store.save(store.find('one').copyWith(enabled: false));
      case _Change.configuration:
        await store.save(
          store
              .find('one')
              .copyWith(config: {'kind': 'completed', 'changed': true}),
        );
      case _Change.pluginDisabled:
        await registry.packages.setEnabled('handoff', false);
      case _Change.pluginActivation:
        await registry.packages.setEnabled('handoff', false);
        await registry.packages.setEnabled('handoff', true);
      case _Change.credentials:
        await store.secrets.write(
          'one',
          'syntheticCredential',
          'synthetic-value',
        );
      case _Change.proxy:
        // Host-only in-memory configuration; Android/platform calls are denied.
        await SystemProxyManager.instance.configure(
          const ProxyConfiguration(mode: ProxyMode.direct),
        );
    }
  }
}

Future<_Fixture> _fixture() async {
  if (Platform.isAndroid || Platform.isIOS) {
    throw StateError('This is an isolated computer-only synthetic fixture');
  }
  final directory = await Directory.systemTemp.createTemp('completed-auth-');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final previousHandler = messenger.allMessagesHandler;
  final previousPreferences = SharedPreferencesStorePlatform.instance;
  final violations = <String>[];
  messenger.allMessagesHandler = (channel, handler, message) async {
    violations.add(channel);
    throw StateError('SYNTHETIC_PROTOCOL: unexpected platform channel');
  };
  _Fixture? fixture;
  SourceStore? ownedStore;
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
      value.cancellation.cancel();
      for (final barrier in value.barriers) {
        barrier.finish();
      }
      await clean('dispose provider', value.disposeProvider);
      await clean('settle work', () async {
        await Future.wait(value.pending);
      });
      await clean('close playback', value.registry.closePlayback);
      await clean('dispose registry', value.registry.disposeCache);
      failures.addAll(value.cleanupFailures);
    }
    await clean(
      'restore synthetic proxy',
      () => SystemProxyManager.instance.configure(const ProxyConfiguration()),
    );
    if (failures.isNotEmpty) {
      try {
        stderr.writeln('PROTECTION_STOP: ${failures.join(', ')}');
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
              .startsWith('completed-auth-')) {
        throw StateError('Refusing cleanup outside the owned fixture');
      }
      await directory.delete(recursive: true);
    }
  });
  await SystemProxyManager.instance.configure(const ProxyConfiguration());
  SharedPreferences.setMockInitialValues({});
  final storage = _CompletionPreferences();
  SharedPreferencesStorePlatform.instance = storage;
  final preferences = await SharedPreferences.getInstance();
  // A test-local, previously authorized bundled package. Toggle ABA starts
  // from enabled:true rather than changing a missing record into a new one.
  await preferences.setString(
    PluginPackages.installedKey,
    jsonEncode({
      'handoff': {
        'enabled': true,
        'authorization': {
          'publisher': 'test',
          'permissions': ['auth'],
          'domains': ['login.example.test'],
        },
      },
    }),
  );
  final values = <String, String>{};
  void checkKey(String key) {
    if (!key.startsWith('wowgallery_source:one:') &&
        !key.startsWith('wowgallery_source:other:')) {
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
        if (value != 'synthetic-value') {
          throw StateError('Unexpected synthetic credential');
        }
        values[key] = value;
      },
      delete: (key) async {
        checkKey(key);
        values.remove(key);
      },
    ),
  );
  ownedStore = store;
  for (final id in ['one', 'other']) {
    await store.save(
      SourceInstance(
        id: id,
        pluginId: 'handoff',
        name: 'Synthetic source',
        config: {'kind': 'completed'},
      ),
    );
  }
  final source = SourcePackage(
    PluginManifest.fromJson({
      'id': 'handoff',
      'name': 'Synthetic handoff',
      'version': '1.0.0',
      'sdkMajor': 1,
      'publisher': 'test',
      'permissions': ['auth'],
      'domains': ['login.example.test'],
    }),
    '''
Future<dynamic> sourcePlugin(Map request) async {
  final kind = request['config']['kind'];
  if (request['operation'] == 'describe') return {'operations':['beginAuth','completeAuth']};
  return {'kind':kind,'_hostLoginContext':'untrusted','_hostCredentialRevision':-1,
    if(kind=='webview'||kind=='qr') 'url':'https://login.example.test/login'};
}
''',
  );
  final platform = PlatformSourceBridge(store);
  final registry = _CompletionRegistry(
    store,
    PluginPackages(
      directory,
      preferences,
      bundled: {'handoff': source},
      validate: (_) async {},
    ),
    SourceHostBridge(store, platformCall: platform.call),
    platform,
  );
  final created = _Fixture(registry, storage);
  fixture = created;
  final provider = ProviderContainer(
    overrides: [
      sourceRegistryProvider.overrideWith((ref) async {
        ref.onDispose(() {
          final closing =
              Future.wait<void>([
                registry.disposeCache(),
                registry.closePlayback(),
              ]).then<void>(
                (_) {},
                onError: (Object error, StackTrace stack) {
                  created.cleanupFailures.add('provider:${error.runtimeType}');
                },
              );
          created.pending.add(closing);
        });
        return registry;
      }),
    ],
  );
  created.provider = provider;
  await provider.read(sourceRegistryProvider.future);
  return created;
}

String _rejection(_Change change) =>
    {
      _Change.cancellation,
      _Change.registryDisposal,
      _Change.providerDisposal,
    }.contains(change)
    ? 'cancelled'
    : 'auth_changed';

Matcher _code(String code) =>
    isA<PluginExecutionException>().having((error) => error.code, 'code', code);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final scenario in [
    'proxy target',
    'activation ABA target',
    'unchanged control',
    'other instance control',
  ]) {
    test('$_packageGapPrefix$scenario', () async {
      final f = await _fixture();
      await f.registry.packages.setEnabled('handoff', true);
      final context = f.registry.browseSessionContext('one');
      final otherContext = f.registry.browseSessionContext('other');
      final revision = f.store.secrets.revision('one');
      final activation = f.registry.packages.activationContext('handoff');
      final activationEpoch = f.registry.packages.activationEpoch('handoff');
      final proxy = SystemProxyManager.instance.contextKey;
      final beforeAccount = f.registry.accountVersion('one');
      final beforeCover = f.registry.favoriteCoverEpoch('one');
      final beforeWrites = f.storage.coverWrites;
      final barrier = f.pausePostBeginPackage();
      final pending = f.begin();
      await barrier.entered.future.timeout(const Duration(seconds: 5));
      expect(f.registry.postBeginKind, 'completed', reason: 'R3_SETUP_KIND');
      expect(f.registry.postBeginPackageCalls, 1, reason: 'R3_SETUP_WINDOW');
      expect(
        f.registry.completedAcceptCalls,
        0,
        reason: 'R3_SETUP_BEFORE_ACCEPT',
      );
      expect(
        f.registry.accountVersion('one'),
        beforeAccount,
        reason: 'R3_SETUP_BEFORE_COMMIT',
      );
      if (scenario == 'proxy target') {
        await f.change(_Change.proxy);
      } else if (scenario == 'activation ABA target') {
        await f.change(_Change.pluginActivation);
      } else if (scenario == 'other instance control') {
        await f.store.save(
          f.store
              .find('other')
              .copyWith(config: {'kind': 'completed', 'changed': true}),
        );
      }
      final coarseSame = f.registry.browseSessionContext('one') == context;
      final credentialsSame = f.store.secrets.revision('one') == revision;
      final activationSame =
          f.registry.packages.activationContext('handoff') == activation;
      final epochAdvanced =
          f.registry.packages.activationEpoch('handoff') > activationEpoch;
      final proxyChanged = SystemProxyManager.instance.contextKey != proxy;
      expect(coarseSame, isTrue, reason: 'R3_SETUP_COARSE');
      expect(credentialsSame, isTrue, reason: 'R3_SETUP_CREDENTIALS');
      expect(activationSame, isTrue, reason: 'R3_SETUP_ACTIVATION_CONTEXT');
      expect(
        epochAdvanced,
        scenario == 'activation ABA target',
        reason: 'R3_SETUP_EPOCH',
      );
      expect(
        proxyChanged,
        scenario == 'proxy target',
        reason: 'R3_SETUP_PROXY',
      );
      expect(
        f.registry.browseSessionContext('other') != otherContext,
        scenario == 'other instance control',
        reason: 'R3_SETUP_OTHER',
      );
      barrier.finish();
      final result = await pending;
      final error = result.error;
      final observed = <String, Object?>{
        'scenario': scenario,
        'coarseSame': coarseSame,
        'credentialsSame': credentialsSame,
        'activationSame': activationSame,
        'epochAdvanced': epochAdvanced,
        'proxyChanged': proxyChanged,
        'resultKind': result.value?['kind'],
        'errorCode': error is PluginExecutionException
            ? error.code
            : error?.runtimeType.toString(),
        'hasFlow': result.value != null,
        'accountDelta': f.registry.accountVersion('one') - beforeAccount,
        'coverDelta': f.registry.favoriteCoverEpoch('one') - beforeCover,
        'coverWriteDelta': f.storage.coverWrites - beforeWrites,
        'otherAccount': f.registry.accountVersion('other'),
        'postBeginPackageCalls': f.registry.postBeginPackageCalls,
        'completedAcceptCalls': f.registry.completedAcceptCalls,
      };
      debugPrintSynchronously('R3_PACKAGE_GAP_OBS: ${jsonEncode(observed)}');
      final safety = {
        'errorCode': observed['errorCode'],
        'hasFlow': observed['hasFlow'],
        'accountDelta': observed['accountDelta'],
        'coverDelta': observed['coverDelta'],
        'coverWriteDelta': observed['coverWriteDelta'],
        'otherAccount': observed['otherAccount'],
      };
      if (scenario.endsWith('target')) {
        expect(
          safety,
          {
            'errorCode': 'auth_changed',
            'hasFlow': false,
            'accountDelta': 0,
            'coverDelta': 0,
            'coverWriteDelta': 0,
            'otherAccount': 0,
          },
          reason: scenario == 'proxy target'
              ? 'R3_PACKAGE_GAP_PROXY_TARGET: stale completed proxy context must not commit'
              : 'R3_PACKAGE_GAP_ABA_TARGET: stale completed activation epoch must not commit',
        );
      } else {
        expect(safety, {
          'errorCode': null,
          'hasFlow': true,
          'accountDelta': 1,
          'coverDelta': 1,
          'coverWriteDelta': 1,
          'otherAccount': 0,
        }, reason: 'R3_PACKAGE_GAP_CONTROL');
        expect(result.value!['kind'], 'completed');
        expect(
          result.value!['_hostLoginContext'],
          f.registry.browseSessionContext('one'),
        );
      }
    });
  }
  for (final change in ['own', 'none', 'other']) {
    test('${_prefix}form package-await credential oracle $change', () async {
      final f = await _fixture();
      await f.store.save(
        f.store.find('one').copyWith(config: {'kind': 'form'}),
      );
      final context = f.registry.browseSessionContext('one');
      final otherContext = f.registry.browseSessionContext('other');
      final revision = f.store.secrets.revision('one');
      final otherRevision = f.store.secrets.revision('other');
      final barrier = f.pausePostBeginPackage();
      final pending = f.begin();
      await barrier.entered.future.timeout(const Duration(seconds: 5));
      expect(f.registry.postBeginPackageCalls, 1);
      expect(f.registry.postBeginKind, 'form');
      expect(f.registry.completedAcceptCalls, 0);
      expect(f.registry.accountVersion('one'), 0);
      if (change != 'none') {
        await f.store.secrets.write(
          change == 'own' ? 'one' : 'other',
          'syntheticCredential',
          'synthetic-value',
        );
      }
      expect(
        f.store.secrets.revision('one'),
        revision + (change == 'own' ? 1 : 0),
      );
      expect(
        f.store.secrets.revision('other'),
        otherRevision + (change == 'other' ? 1 : 0),
      );
      expect(f.registry.browseSessionContext('one'), context);
      expect(f.registry.browseSessionContext('other'), otherContext);
      barrier.finish();
      final result = await pending;
      if (change == 'own') {
        expect(result.value, isNull);
        expect(result.error, _code('auth_changed'));
      } else {
        expect(result.error, isNull);
        expect(result.value!['kind'], 'form');
        expect(result.value!['_hostLoginContext'], context);
        expect(result.value!['_hostCredentialRevision'], revision);
      }
      expect(f.registry.completedAcceptCalls, 0);
      expect(f.registry.postBeginPackageCalls, 1);
      expect(f.registry.accountVersion('one'), 0);
      expect(f.registry.accountVersion('other'), 0);
      expect(f.storage.coverWrites, 0);
    });
  }
  test(
    '${_prefix}completion advances only its instance and accepts its own success',
    () async {
      final f = await _fixture();
      final previous = f.registry.browseSessionContext('one');
      final other = f.registry.browseSessionContext('other');
      final result = await f.begin();
      expect(result.error, isNull);
      expect(result.value!['kind'], 'completed');
      expect(f.registry.accountVersion('one'), 1);
      expect(f.registry.browseSessionContext('one'), isNot(previous));
      expect(
        result.value!['_hostLoginContext'],
        f.registry.browseSessionContext('one'),
      );
      expect(result.value!['_hostCredentialRevision'], 0);
      expect(f.registry.browseSessionContext('other'), other);
      expect(f.registry.favoriteCoverEpoch('other'), 0);
      expect(f.storage.coverWrites, 1);
    },
  );

  for (final window in _Window.values) {
    for (final change in _Change.values) {
      test(
        '$_prefix${window.name} rejects ${change.name} without stale writes',
        () async {
          final f = await _fixture();
          if (change == _Change.pluginActivation) {
            await f.registry.packages.setEnabled('handoff', true);
          }
          final activation = f.registry.packages.activationContext('handoff');
          final activationEpoch = f.registry.packages.activationEpoch(
            'handoff',
          );
          final barrier = f.pause(window);
          final pending = f.begin();
          await barrier.entered.future.timeout(const Duration(seconds: 5));
          expect(
            f.registry.accountVersion('one'),
            window == _Window.playbackClose ? 0 : 1,
          );
          await f.change(change);
          if (change == _Change.pluginActivation) {
            expect(
              f.registry.packages.activationContext('handoff'),
              activation,
            );
            expect(
              f.registry.packages.activationEpoch('handoff'),
              greaterThan(activationEpoch),
            );
          }
          final epoch = f.registry.accountVersion('one');
          final cover = f.registry.favoriteCoverEpoch('one');
          final persistedCover = f.preferences.getInt(_coverKey);
          final writes = f.storage.coverWrites;
          barrier.finish();
          final result = await pending;
          expect(result.value, isNull);
          expect(result.error, _code(_rejection(change)));
          expect(f.registry.accountVersion('one'), epoch);
          expect(f.registry.favoriteCoverEpoch('one'), cover);
          expect(f.storage.coverWrites, writes);
          await f.preferences.reload();
          expect(f.preferences.getInt(_coverKey), persistedCover);
          expect(f.registry.accountVersion('other'), 0);
        },
      );
    }
    test(
      '$_prefix${window.name} permits an unrelated instance transition',
      () async {
        final f = await _fixture();
        final barrier = f.pause(window);
        final pending = f.begin();
        await barrier.entered.future.timeout(const Duration(seconds: 5));
        await f.registry.invalidateAccount('other');
        barrier.finish();
        final result = await pending;
        expect(result.error, isNull);
        expect(result.value!['kind'], 'completed');
        expect(f.registry.accountVersion('one'), 1);
        expect(f.registry.accountVersion('other'), 1);
      },
    );
  }

  for (final kind in ['form', 'webview', 'qr']) {
    test(
      '$_prefix$kind remains a nonterminal flow without an epoch advance',
      () async {
        final f = await _fixture();
        await f.store.save(
          f.store.find('one').copyWith(config: {'kind': kind}),
        );
        final context = f.registry.browseSessionContext('one');
        final result = await f.begin();
        expect(result.error, isNull);
        expect(result.value!['kind'], kind);
        expect(result.value!['_hostLoginContext'], context);
        expect(result.value!['_hostCredentialRevision'], 0);
        expect(f.registry.accountVersion('one'), 0);
        expect(f.storage.coverWrites, 0);
      },
    );
  }

  test(
    '${_prefix}a storage exception remains the original failure after commit',
    () async {
      final f = await _fixture();
      final failure = StateError('Synthetic completion preference failure');
      f.storage.failure = failure;
      final result = await f.begin();
      expect(result.error, same(failure));
      expect(result.value, isNull);
      expect(f.registry.accountVersion('one'), 1);
      expect(
        result.stack.toString(),
        contains('source_completed_auth_test.dart'),
      );
    },
  );
  test(
    '${_prefix}a rejected persistence write cannot report completion',
    () async {
      final f = await _fixture();
      f.storage.reject = true;
      final result = await f.begin();
      expect(result.error, isA<StateError>());
      expect(result.value, isNull);
      expect(f.registry.accountVersion('one'), 1);
    },
  );
  test(
    '${_prefix}a playback-close failure does not commit and keeps its identity',
    () async {
      final f = await _fixture();
      final failure = StateError('Synthetic playback-close failure');
      f.registry.closeFailure = failure;
      final result = await f.begin();
      expect(result.error, same(failure));
      expect(f.registry.accountVersion('one'), 0);
      expect(f.storage.coverWrites, 0);
    },
  );
  for (final stale in [
    'context',
    'credentials',
    'cancelled',
    'disposed',
    'missing',
    'disabled',
  ]) {
    test('$_prefix$stale input is rejected before playback close', () async {
      final f = await _fixture();
      final before = f.registry.closeCalls;
      if (stale == 'cancelled') f.cancellation.cancel();
      if (stale == 'disposed') await f.registry.disposeCache();
      if (stale == 'disabled') {
        await f.store.save(f.store.find('one').copyWith(enabled: false));
      }
      final result = stale == 'missing'
          ? await f.observe(
              f.registry.acceptCompletedAuthentication(
                'missing',
                expectedContext: f.registry.browseSessionContext('missing'),
                expectedCredentialRevision: 0,
              ),
            )
          : await f.handoff(
              context: stale == 'context' ? 'stale-context' : null,
              revision: stale == 'credentials' ? 1 : null,
            );
      expect(
        result.value == null,
        isTrue,
        reason: 'The rejected handoff has no host proof',
      );
      expect(
        result.error,
        _code(
          {'cancelled', 'disposed'}.contains(stale)
              ? 'cancelled'
              : 'auth_changed',
        ),
      );
      expect(f.registry.accountVersion('one'), 0);
      expect(f.registry.closeCalls, before);
      expect(f.storage.coverWrites, 0);
    });
  }
}
