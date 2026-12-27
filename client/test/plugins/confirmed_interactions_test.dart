import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/host_bridge.dart';
import 'package:wowgallery/plugins/platform_bridge.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/source_store.dart';
import 'package:wowgallery/plugins/interaction_journal.dart';
import 'package:wowgallery/plugins/video_state.dart';

class DelayedJournal extends InteractionJournal {
  DelayedJournal(super.preferences);
  final clearing = Completer<void>(), resume = Completer<void>();
  @override
  Future<bool> clearIfMatches(
    String key,
    Map<String, dynamic> expected, {
    required void Function() checkCurrent,
  }) async {
    final removed = await super.clearIfMatches(
      key,
      expected,
      checkCurrent: checkCurrent,
    );
    if (!clearing.isCompleted) {
      clearing.complete();
      await resume.future;
    }
    return removed;
  }

  @override
  Future<void> clear(String key) async {
    await super.clear(key);
    if (!clearing.isCompleted) {
      clearing.complete();
      await resume.future;
    }
  }
}

class RejectingRemoval extends InMemorySharedPreferencesStore {
  RejectingRemoval({required this.throws}) : super.empty();
  final bool throws;
  @override
  Future<bool> remove(String key) async {
    if (throws) throw StateError('Synthetic removal failure');
    return false;
  }
}

class ReplacingJournalRemoval extends InMemorySharedPreferencesStore {
  ReplacingJournalRemoval(this.replacement) : super.empty();
  final String replacement;
  @override
  Future<bool> remove(String key) async {
    final removed = await super.remove(key);
    if (key.startsWith('flutter.wowgallery_pending_interaction_v1:')) {
      await super.setValue('String', key, replacement);
    }
    return removed;
  }
}

class DroppingJournalWrites extends InMemorySharedPreferencesStore {
  DroppingJournalWrites() : super.empty();
  @override
  Future<bool> setValue(String type, String key, Object value) async {
    await super.setValue(type, key, value);
    if (key.startsWith('flutter.wowgallery_pending_interaction_v1:')) {
      await super.remove(key);
    }
    return true;
  }
}

class DelayedPreferenceReplies extends InMemorySharedPreferencesStore {
  DelayedPreferenceReplies() : super.empty();
  final reading = Completer<void>(), releaseRead = Completer<void>();
  final writing = Completer<void>(), releaseWrite = Completer<void>();
  bool delayRead = false, delayWrite = false;
  @override
  Future<Map<String, Object>> getAllWithParameters(
    GetAllParameters parameters,
  ) async {
    final values = await super.getAllWithParameters(parameters);
    if (delayRead) {
      delayRead = false;
      reading.complete();
      await releaseRead.future;
    }
    return values;
  }

  @override
  Future<bool> setValue(String type, String key, Object value) async {
    final saved = await super.setValue(type, key, value);
    if (delayWrite) {
      delayWrite = false;
      writing.complete();
      await releaseWrite.future;
    }
    return saved;
  }
}

class InteractionBridge extends SourceHostBridge {
  InteractionBridge(super.store)
    : super(platformCall: (_, __, ___, ____) async => null);
  late Future<Object?> Function(String) reply;
  @override
  Future<Object?> call(
    PluginManifest manifest,
    SourceInstance instance,
    String operation,
    Map<String, dynamic> args,
    CancelToken cancel, {
    bool allowReadOnlyHttpWrite = false,
  }) => reply('${args['op']}');
}

class InteractionRegistry extends SourceRegistry {
  String likeOperation = 'like', likeStateKey = 'isLiked';
  bool verifyIdentity = false;
  bool choiceState = false;
  bool formState = false;
  bool favoriteForm = false;
  InteractionRegistry(
    SourceStore store,
    InteractionBridge bridge, {
    super.journal,
  }) : super(
         store,
         PluginPackages(
           Directory.systemTemp,
           store.preferences,
           validate: (_) async {},
         ),
         bridge,
         PlatformSourceBridge(store),
       );
  @override
  Future<SourcePackage> package(String id) async => SourcePackage(
    PluginManifest.fromJson({
      'id': 'fixture',
      'name': 'Fixture',
      'version': '1.0.0',
      'sdkMajor': 1,
      'publisher': 'test',
    }),
    '''
Future<dynamic> sourcePlugin(Map request) async {
  final op = request['operation'];
  if (op == 'describe') return {
    'operations':['$likeOperation','bookmark','follow','getWork','followInfo','accountInfo','sendComment','confirmComment','saveForm','confirmForm','readForm'],
    ${formState ? "'actions':[{'id':'form','operation':'saveForm','read':'readForm','scope':'${favoriteForm ? 'work' : 'account'}',${favoriteForm ? "'mutation':'favorite'," : ''}'confirmedWrite':true,'accountCredential':'authToken','confirmOperation':'confirmForm','confirmationParameters':['name'],'confirmationHashes':['text']}]," : ''}
    'auth':{'refreshOperation':'refreshAuth',${verifyIdentity ? "'identityOperation':'accountInfo','identityCredential':'userId'," : ''}},
    'commentEditor':{'operation':'sendComment','confirmOperation':'confirmComment','accountCredential':'authToken'},
    'interactions':[
      {'id':'like','label':'点赞','operation':'$likeOperation','read':'getWork',
        'stateKey':'$likeStateKey','accountCredential':'authToken',${choiceState ? "'choices':[{'value':1},{'value':0},{'value':-1}]," : ''}},
      {'id':'bookmark','operation':'bookmark','read':'getWork',
        'stateKey':'isBookmarked','accountCredential':'authToken'},
      {'id':'follow','scope':'creator','label':'关注','operation':'follow',
        'read':'followInfo','stateKey':'isFollowed','accountCredential':'authToken'}
    ]};
  return await hostCall('http', {'op':op});
}
''',
  );
}

class DelayedPackageRegistry extends InteractionRegistry {
  DelayedPackageRegistry(super.store, super.bridge);
  final started = Completer<void>(), resume = Completer<void>();
  bool delayNext = false;
  @override
  Future<SourcePackage> package(String id) async {
    final source = await super.package(id);
    if (delayNext) {
      delayNext = false;
      started.complete();
      await resume.future;
    }
    return source;
  }
}

class DelayedAccountRegistry extends InteractionRegistry {
  DelayedAccountRegistry(super.store, super.bridge);
  final started = Completer<void>(), resume = Completer<void>();
  bool delayNext = false;

  @override
  Future<String> interactionAccount(String id, String credential) async {
    final account = await super.interactionAccount(id, credential);
    if (delayNext) {
      delayNext = false;
      started.complete();
      await resume.future;
    }
    return account;
  }
}

void main() {
  late InteractionRegistry registry;
  late InteractionBridge bridge;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final store = SourceStore(
      await SharedPreferences.getInstance(),
      SourceSecrets(
        read: (key) async =>
            key.endsWith(':sessionBundleV1') ? null : 'synthetic-session',
        write: (_, __) async {},
        delete: (_) async {},
      ),
    );
    await store.save(
      const SourceInstance(id: 'one', pluginId: 'fixture', name: 'One'),
    );
    bridge = InteractionBridge(store);
    registry = InteractionRegistry(store, bridge);
  });
  test(
    'stale preference reload cannot erase a committed pending journal',
    () async {
      final previous = SharedPreferencesStorePlatform.instance;
      final backend = DelayedPreferenceReplies();
      SharedPreferencesStorePlatform.instance = backend;
      addTearDown(() => SharedPreferencesStorePlatform.instance = previous);
      final prefs = registry.store.preferences;
      final journal = InteractionJournal(prefs);
      final key = journal.key('one', 'synthetic-account', 'saveForm', 'reload');
      backend.delayRead = true;
      final reloading = prefs.reload();
      await backend.reading.future;
      backend.delayWrite = true;
      final saving = journal.save(key, {'status': 'unknown'});
      await backend.writing.future;
      backend.releaseRead.complete();
      await reloading;
      backend.releaseWrite.complete();
      await saving;
      expect(InteractionJournal(prefs).read(key), {'status': 'unknown'});
    },
  );
  test(
    'settled form alias publishes only a confirmed boolean to this work',
    () async {
      registry
        ..formState = true
        ..favoriteForm = true;
      bool favorite(String id) => registry.gallery
          .present(SourceWork.fromJson('one', {'id': id}))
          .isFavorite;
      bridge.reply = (_) async => {'confirmed': true, 'isFavorite': true};
      await registry.call('one', 'saveForm', {'id': '7'});
      expect(favorite('7'), isTrue);
      expect(favorite('8'), isFalse);
      bridge.reply = (_) async => {'confirmed': false, 'isFavorite': true};
      await registry.call('one', 'saveForm', {'id': '8'});
      expect(favorite('8'), isFalse);
    },
  );

  test('a form write freezes its parameters before package lookup', () async {
    final delayed = DelayedPackageRegistry(registry.store, bridge)
      ..formState = true;
    registry = delayed;
    bridge.reply = (_) async => {'confirmed': false};
    final form = SourceDescription.fromJson(
      await registry.call('one', 'describe', {}),
    ).actions.single;
    final parameters = <String, dynamic>{'id': 'current', 'name': 'original'};
    delayed.delayNext = true;
    final writing = registry.call('one', 'saveForm', parameters);
    await delayed.started.future;
    parameters['name'] = 'changed while waiting';
    delayed.resume.complete();
    await writing;
    final pending = (await registry.pendingForm('one', 'current', form))!;
    expect(jsonMap(pending['confirmation'])['name'], 'original');
  });
  test(
    'configuration change during form account lookup prevents dispatch',
    () async {
      final delayed = DelayedAccountRegistry(registry.store, bridge)
        ..formState = true;
      registry = delayed;
      var writes = 0;
      bridge.reply = (op) async {
        if (op == 'saveForm') writes++;
        return {'confirmed': false};
      };
      await registry.call('one', 'describe', {});
      delayed.delayNext = true;
      final rejected = expectLater(
        registry.call('one', 'saveForm', {'id': 'current', 'name': 'original'}),
        throwsA(
          isA<PluginExecutionException>().having(
            (e) => e.code,
            'code',
            'auth_changed',
          ),
        ),
      );
      await delayed.started.future;
      await registry.store.save(
        registry.store.find('one').copyWith(config: {'flag': 'changed'}),
      );
      delayed.resume.complete();
      await rejected;
      expect(writes, 0);
    },
  );
  test(
    'form confirmation freezes the caller contract before account lookup',
    () async {
      final delayed = DelayedAccountRegistry(registry.store, bridge)
        ..formState = true;
      registry = delayed;
      var expectedReads = 0, otherReads = 0;
      bridge.reply = (op) async {
        if (op == 'confirmForm') expectedReads++;
        if (op == 'getWork') otherReads++;
        return {'confirmed': op != 'saveForm', 'text': 'private rule'};
      };
      final form = {
        ...SourceDescription.fromJson(
          await registry.call('one', 'describe', {}),
        ).actions.single,
      };
      await registry.call('one', 'saveForm', {
        'id': 'current',
        'text': 'private rule',
      });
      delayed.delayNext = true;
      final confirming = registry.confirmPendingForm('one', 'current', form);
      await delayed.started.future;
      form['confirmOperation'] = 'getWork';
      delayed.resume.complete();
      expect((await confirming)['confirmed'], isTrue);
      expect(expectedReads, 1);
      expect(otherReads, 0);
    },
  );
  test(
    'a missing native acknowledgement read retains pending and blocks resend',
    () async {
      final previous = SharedPreferencesStorePlatform.instance;
      SharedPreferencesStorePlatform.instance = DroppingJournalWrites();
      addTearDown(() => SharedPreferencesStorePlatform.instance = previous);
      registry.formState = true;
      final journal = registry.interactionJournal;
      final key = journal.key(
        'one',
        await registry.interactionAccount('one', 'authToken'),
        'saveForm',
        'current',
      );
      final pending = {
        'status': 'unknown',
        'confirmation': {'name': 'original'},
      };
      await expectLater(journal.save(key, pending), throwsStateError);
      expect(InteractionJournal(registry.store.preferences).read(key), pending);
      var writes = 0;
      bridge.reply = (op) async {
        if (op == 'saveForm') writes++;
        return {};
      };
      await expectLater(
        registry.call('one', 'saveForm', {'id': 'current'}),
        throwsA(
          isA<PluginExecutionException>().having(
            (e) => e.code,
            'code',
            'pending_write',
          ),
        ),
      );
      expect(writes, 0);
    },
  );
  for (final replacement in [false, true]) {
    test(
      'a settled form rejected by changed context preserves only a newer record ($replacement)',
      () async {
        final journal = DelayedJournal(registry.store.preferences);
        registry = InteractionRegistry(registry.store, bridge, journal: journal)
          ..formState = true;
        var writes = 0;
        bridge.reply = (op) async {
          if (op == 'saveForm') writes++;
          return {'confirmed': true, 'createdId': 'group:123'};
        };
        final key = journal.key(
          'one',
          await registry.interactionAccount('one', 'authToken'),
          'saveForm',
          'current',
        );
        final version = registry.gallery.mutation('one')['version'];
        final rejected = expectLater(
          registry.call('one', 'saveForm', {
            'id': 'current',
            'name': 'original',
            'text': 'private rule',
            'value': true,
          }),
          throwsA(
            isA<PluginExecutionException>().having(
              (e) => e.code,
              'code',
              'auth_changed',
            ),
          ),
        );
        await journal.clearing.future;
        await registry.store.save(
          registry.store.find('one').copyWith(config: {'flag': 'changed'}),
        );
        final newer = {
          'status': 'unknown',
          'requested': false,
          'confirmation': {'name': 'replacement'},
          '_hostAttempt': 'replacement',
        };
        if (replacement) await journal.save(key, newer);
        journal.resume.complete();
        await rejected;
        expect(journal.read(key), replacement ? newer : isNull);
        expect(writes, 1);
        expect(registry.gallery.mutation('one')['version'], version);
      },
    );
  }
  for (final invalidate in [false, true]) {
    test(
      'conditional journal mutation checks after the prior writer commits ($invalidate)',
      () async {
        final previous = SharedPreferencesStorePlatform.instance;
        final backend = DelayedPreferenceReplies();
        SharedPreferencesStorePlatform.instance = backend;
        addTearDown(() => SharedPreferencesStorePlatform.instance = previous);
        final first = InteractionJournal(registry.store.preferences);
        final second = InteractionJournal(registry.store.preferences);
        final key = first.key('one', 'synthetic-account', 'saveForm', 'queued');
        final replacement = {
          'status': 'unknown',
          'confirmation': {'name': 'replacement'},
        };
        backend.delayWrite = true;
        final writing = first.save(key, replacement);
        await backend.writing.future;
        var current = true;
        final conditional = second.replaceIfMatches(
          key,
          null,
          {'status': 'sending'},
          checkCurrent: () {
            if (!current) throw StateError('Synthetic context changed');
          },
        );
        final rejected = invalidate
            ? expectLater(conditional, throwsStateError)
            : null;
        current = !invalidate;
        backend.releaseWrite.complete();
        await writing;
        if (rejected != null) {
          await rejected;
        } else {
          expect(await conditional, isFalse);
        }
        expect(first.read(key), replacement);
        expect(second.read(key), replacement);
      },
    );
  }
  test(
    'a native replacement during failed form cleanup is never rewritten',
    () async {
      final previous = SharedPreferencesStorePlatform.instance;
      final replacement = <String, dynamic>{
        'status': 'unknown',
        'requested': false,
        'confirmation': {'name': 'replacement'},
        '_hostAttempt': 'replacement',
      };
      SharedPreferencesStorePlatform.instance = ReplacingJournalRemoval(
        jsonEncode(replacement),
      );
      addTearDown(() => SharedPreferencesStorePlatform.instance = previous);
      registry.formState = true;
      var writes = 0;
      bridge.reply = (op) async {
        if (op == 'saveForm') writes++;
        return {'confirmed': true, 'createdId': 'group:123'};
      };
      await expectLater(
        registry.call('one', 'saveForm', {
          'id': 'current',
          'name': 'original',
          'text': 'private rule',
          'value': true,
        }),
        throwsStateError,
      );
      final key = registry.interactionJournal.key(
        'one',
        await registry.interactionAccount('one', 'authToken'),
        'saveForm',
        'current',
      );
      expect(registry.interactionJournal.read(key), replacement);
      expect(writes, 1);
    },
  );
  for (final outcome in ['confirmed', 'unknown', 'rejected']) {
    test(
      'a $outcome form response cannot mutate a replacement pending record',
      () async {
        registry.formState = true;
        final started = Completer<void>(), release = Completer<void>();
        var writes = 0;
        bridge.reply = (op) async {
          if (op == 'saveForm') {
            writes++;
            started.complete();
            await release.future;
            if (outcome == 'rejected') {
              return {
                '_error': 'Synthetic rejection',
                'code': 'write_rejected',
              };
            }
            return {
              'confirmed': outcome == 'confirmed',
              'createdId': 'group:123',
            };
          }
          return {};
        };
        final rejected = expectLater(
          registry.call('one', 'saveForm', {
            'id': 'current',
            'name': 'original',
            'text': 'private rule',
            'value': true,
          }),
          throwsA(
            isA<PluginExecutionException>().having(
              (e) => e.code,
              'code',
              outcome == 'rejected' ? 'write_rejected' : 'pending_write',
            ),
          ),
        );
        await started.future;
        final key = registry.interactionJournal.key(
          'one',
          await registry.interactionAccount('one', 'authToken'),
          'saveForm',
          'current',
        );
        final replacement = <String, dynamic>{
          'status': 'unknown',
          'requested': false,
          'confirmation': {'name': 'replacement'},
          '_hostAttempt': 'replacement',
        };
        await registry.interactionJournal.save(key, replacement);
        release.complete();
        await rejected;
        expect(registry.interactionJournal.read(key), replacement);
        expect(writes, 1);
      },
    );
  }
  test('a replacement during clear completion prevents form success', () async {
    final journal = DelayedJournal(registry.store.preferences);
    registry = InteractionRegistry(registry.store, bridge, journal: journal)
      ..formState = true;
    bridge.reply = (op) async => op == 'confirmForm'
        ? {'confirmed': true, 'text': 'private rule'}
        : {'confirmed': false};
    final form = SourceDescription.fromJson(
      await registry.call('one', 'describe', {}),
    ).actions.single;
    await registry.call('one', 'saveForm', {
      'id': 'current',
      'name': 'original',
      'text': 'private rule',
    });
    final original = (await registry.pendingForm('one', 'current', form))!;
    final key = journal.key(
      'one',
      await registry.interactionAccount('one', 'authToken'),
      'saveForm',
      'current',
    );
    final confirming = registry.confirmPendingForm(
      'one',
      'current',
      form,
      expectedFingerprint: original['_hostFingerprint'] as String,
    );
    await journal.clearing.future;
    await journal.save(key, {
      ...original,
      'confirmation': {'name': 'replacement'},
    });
    journal.resume.complete();
    final result = await confirming;
    expect(result['confirmed'], isFalse);
    expect(result['readPerformed'], isTrue);
    expect(
      jsonMap(
        (await registry.pendingForm('one', 'current', form))!['confirmation'],
      )['name'],
      'replacement',
    );
  });
  test(
    'each new form write carries a distinct host attempt identity',
    () async {
      registry.formState = true;
      bridge.reply = (op) async => {
        'confirmed': op == 'confirmForm',
        'text': '',
      };
      final form = SourceDescription.fromJson(
        await registry.call('one', 'describe', {}),
      ).actions.single;
      final attempts = <String>[];
      for (var attempt = 0; attempt < 2; attempt++) {
        await registry.call('one', 'saveForm', {
          'id': 'current',
          'name': 'same',
        });
        final pending = (await registry.pendingForm('one', 'current', form))!;
        expect(pending['_hostAttempt'], isA<String>());
        attempts.add(pending['_hostAttempt'] as String);
        expect(
          (await registry.confirmPendingForm(
            'one',
            'current',
            form,
          ))['confirmed'],
          isTrue,
        );
      }
      expect(attempts.toSet(), hasLength(2));
    },
  );
  test('form confirmation refuses a caller-supplied stale contract', () async {
    registry.formState = true;
    var reads = 0;
    bridge.reply = (op) async {
      if (op == 'getWork') reads++;
      return {'confirmed': op == 'getWork', 'text': 'private rule'};
    };
    final form = SourceDescription.fromJson(
      await registry.call('one', 'describe', {}),
    ).actions.single;
    await registry.call('one', 'saveForm', {
      'id': 'current',
      'text': 'private rule',
    });
    await expectLater(
      registry.confirmPendingForm('one', 'current', {
        ...form,
        'confirmOperation': 'getWork',
      }),
      throwsA(
        isA<PluginExecutionException>().having(
          (e) => e.code,
          'code',
          'unsupported',
        ),
      ),
    );
    expect(reads, 0);
    expect(await registry.pendingForm('one', 'current', form), isNotNull);
  });
  for (final throws in [false, true]) {
    test(
      'failed journal removal ($throws) retains pending and blocks resend',
      () async {
        final previous = SharedPreferencesStorePlatform.instance;
        SharedPreferencesStorePlatform.instance = RejectingRemoval(
          throws: throws,
        );
        addTearDown(() => SharedPreferencesStorePlatform.instance = previous);
        registry.formState = true;
        var writes = 0;
        bridge.reply = (op) async {
          if (op == 'saveForm') writes++;
          return {'confirmed': op == 'confirmForm', 'text': 'private rule'};
        };
        final form = SourceDescription.fromJson(
          await registry.call('one', 'describe', {}),
        ).actions.single;
        await registry.call('one', 'saveForm', {
          'id': 'current',
          'text': 'private rule',
        });
        await expectLater(
          registry.confirmPendingForm('one', 'current', form),
          throwsA(isA<StateError>()),
        );
        final reopened = InteractionRegistry(registry.store, bridge)
          ..formState = true;
        expect(await reopened.pendingForm('one', 'current', form), isNotNull);
        await expectLater(
          reopened.call('one', 'saveForm', {'id': 'current'}),
          throwsA(
            isA<PluginExecutionException>().having(
              (e) => e.code,
              'code',
              'pending_write',
            ),
          ),
        );
        expect(writes, 1);
      },
    );
  }
  for (final throws in [false, true]) {
    test(
      'confirmed form receipt survives failed journal cleanup ($throws)',
      () async {
        final previous = SharedPreferencesStorePlatform.instance;
        SharedPreferencesStorePlatform.instance = RejectingRemoval(
          throws: throws,
        );
        addTearDown(() => SharedPreferencesStorePlatform.instance = previous);
        registry.formState = true;
        var writes = 0;
        bridge.reply = (op) async {
          if (op == 'saveForm') writes++;
          return {
            'confirmed': true,
            'writeStatus': 'acknowledged',
            'createdId': 'group:123',
          };
        };
        final form = SourceDescription.fromJson(
          await registry.call('one', 'describe', {}),
        ).actions.single;
        await expectLater(
          registry.call('one', 'saveForm', {
            'id': 'current',
            'name': 'original',
            'text': 'private rule',
          }),
          throwsStateError,
        );
        final pending = (await registry.pendingForm('one', 'current', form))!;
        expect(pending['status'], 'unknown');
        expect(pending['writeStatus'], 'acknowledged');
        expect(pending['createdId'], 'group:123');
        expect(jsonMap(pending['confirmation'])['name'], 'original');
        expect(pending['_hostAttempt'], isA<String>());
        expect(writes, 1);
      },
    );
  }
  for (final status in ['acknowledged', 'unconfirmed', 'unexpected']) {
    test(
      'unknown form retains a typed write receipt without inferring it ($status)',
      () async {
        registry.formState = true;
        bridge.reply = (_) async => {
          'confirmed': false,
          'writeStatus': status,
          'createdId': 'group:123',
        };
        final form = SourceDescription.fromJson(
          await registry.call('one', 'describe', {}),
        ).actions.single;
        final result = await registry.call('one', 'saveForm', {
          'id': 'current',
          'name': 'original',
        });
        expect(result['confirmed'], isFalse);
        final pending = (await registry.pendingForm('one', 'current', form))!;
        expect(pending['createdId'], 'group:123');
        expect(
          pending['writeStatus'],
          status == 'unexpected' ? isNull : status,
        );
        expect(result['_hostPendingFingerprint'], pending['_hostFingerprint']);
      },
    );
  }
  test(
    'a form result identifies its stable attempt across registry restart',
    () async {
      registry.formState = true;
      bridge.reply = (_) async => {
        'confirmed': false,
        'writeStatus': 'acknowledged',
      };
      await registry.invalidateAccount('one');
      final form = SourceDescription.fromJson(
        await registry.call('one', 'describe', {}),
      ).actions.single;
      final result = await registry.call('one', 'saveForm', {
        'id': 'current',
        'name': 'original',
      });
      final reopened = InteractionRegistry(registry.store, bridge)
        ..formState = true;
      final pending = (await reopened.pendingForm('one', 'current', form))!;
      expect(result['_hostAttempt'], pending['_hostAttempt']);
      expect(
        result['_hostPendingFingerprint'],
        isNot(pending['_hostFingerprint']),
      );
    },
  );
  test(
    'form confirmation distinguishes a settled journal from a real read',
    () async {
      registry.formState = true;
      var reads = 0;
      bridge.reply = (op) async {
        if (op == 'confirmForm') {
          reads++;
          return {'confirmed': true, 'text': 'private rule'};
        }
        return {'confirmed': false};
      };
      final form = SourceDescription.fromJson(
        await registry.call('one', 'describe', {}),
      ).actions.single;
      final settled = await registry.confirmPendingForm('one', 'current', form);
      expect(settled['confirmed'], isTrue);
      expect(settled['readPerformed'], isFalse);
      expect(reads, 0);
      await registry.call('one', 'saveForm', {
        'id': 'current',
        'name': 'my group',
        'text': 'private rule',
      });
      final verified = await registry.confirmPendingForm(
        'one',
        'current',
        form,
      );
      expect(verified['confirmed'], isTrue);
      expect(verified['readPerformed'], isTrue);
      expect(reads, 1);
      expect(await registry.pendingForm('one', 'current', form), isNull);
    },
  );
  test(
    'an independent read cannot confirm a replacement pending form',
    () async {
      registry.formState = true;
      final started = Completer<void>(), release = Completer<void>();
      var writes = 0, reads = 0;
      bridge.reply = (op) async {
        if (op == 'saveForm') {
          writes++;
          return {'confirmed': false};
        }
        if (op == 'confirmForm') {
          reads++;
          started.complete();
          await release.future;
          return {'confirmed': true, 'text': 'private rule'};
        }
        return {};
      };
      final form = SourceDescription.fromJson(
        await registry.call('one', 'describe', {}),
      ).actions.single;
      await registry.call('one', 'saveForm', {
        'id': 'current',
        'name': 'my group',
        'text': 'private rule',
      });
      final original = (await registry.pendingForm('one', 'current', form))!;
      final key = registry.interactionJournal.key(
        'one',
        await registry.interactionAccount('one', 'authToken'),
        'saveForm',
        'current',
      );
      final confirmation = registry.confirmPendingForm('one', 'current', form);
      await started.future;
      await registry.interactionJournal.save(key, {
        ...original,
        'confirmation': {'name': 'replacement group'},
      });
      release.complete();
      final result = await confirmation;
      expect(result['confirmed'], isFalse);
      expect(result['readPerformed'], isTrue);
      expect(writes, 1);
      expect(reads, 1);
      expect(
        jsonMap(
          (await registry.pendingForm('one', 'current', form))!['confirmation'],
        )['name'],
        'replacement group',
      );
    },
  );
  test(
    'an account change during key lookup prevents the confirmation read',
    () async {
      final delayed = DelayedAccountRegistry(registry.store, bridge)
        ..formState = true;
      registry = delayed;
      var reads = 0;
      bridge.reply = (op) async {
        if (op == 'confirmForm') {
          reads++;
          return {'confirmed': true, 'text': 'private rule'};
        }
        return {'confirmed': false};
      };
      final form = SourceDescription.fromJson(
        await registry.call('one', 'describe', {}),
      ).actions.single;
      await registry.call('one', 'saveForm', {
        'id': 'current',
        'name': 'my group',
        'text': 'private rule',
      });
      delayed.delayNext = true;
      final rejection = expectLater(
        registry.confirmPendingForm('one', 'current', form),
        throwsA(
          isA<PluginExecutionException>().having(
            (error) => error.code,
            'code',
            'auth_changed',
          ),
        ),
      );
      await delayed.started.future;
      await registry.invalidateAccount('one');
      delayed.resume.complete();
      await rejection;
      expect(reads, 0);
      expect(await registry.pendingForm('one', 'current', form), isNotNull);
    },
  );
  test(
    'a pending receipt rejects replacement during account lookup before reading',
    () async {
      final delayed = DelayedAccountRegistry(registry.store, bridge)
        ..formState = true;
      registry = delayed;
      var reads = 0;
      bridge.reply = (op) async {
        if (op == 'confirmForm') {
          reads++;
          return {'confirmed': true, 'text': 'private rule'};
        }
        return {'confirmed': false};
      };
      final form = SourceDescription.fromJson(
        await registry.call('one', 'describe', {}),
      ).actions.single;
      await registry.call('one', 'saveForm', {
        'id': 'current',
        'name': 'my group',
        'text': 'private rule',
      });
      final original = (await registry.pendingForm('one', 'current', form))!;
      final key = registry.interactionJournal.key(
        'one',
        await registry.interactionAccount('one', 'authToken'),
        'saveForm',
        'current',
      );
      delayed.delayNext = true;
      final confirmation = registry.confirmPendingForm(
        'one',
        'current',
        form,
        expectedFingerprint: original['_hostFingerprint'] as String,
      );
      await delayed.started.future;
      await registry.interactionJournal.save(key, {
        ...original,
        'confirmation': {'name': 'replacement group'},
      });
      delayed.resume.complete();
      final result = await confirmation;
      expect(result['confirmed'], isFalse);
      expect(result['readPerformed'], isFalse);
      expect(reads, 0);
      expect(
        jsonMap(
          (await registry.pendingForm('one', 'current', form))!['confirmation'],
        )['name'],
        'replacement group',
      );
    },
  );
  test(
    'interaction queues isolate instances and reject old queued work',
    () async {
      await registry.store.save(
        const SourceInstance(id: 'two', pluginId: 'fixture', name: 'Two'),
      );
      final events = <String>[];
      final started = Completer<void>(), release = Completer<void>();
      final first = registry.queueInteraction('one', 'work', '9', () async {
        events.add('first');
        started.complete();
        await release.future;
      });
      await started.future;
      final stale = expectLater(
        registry.queueInteraction(
          'one',
          'work',
          '9',
          () async => events.add('stale'),
        ),
        throwsA(
          isA<PluginExecutionException>().having(
            (e) => e.code,
            'code',
            'auth_changed',
          ),
        ),
      );
      await registry.queueInteraction(
        'two',
        'work',
        '9',
        () async => events.add('other'),
      );
      await registry.invalidateAccount('one');
      release.complete();
      await first;
      await stale;
      await registry.queueInteraction(
        'one',
        'work',
        '9',
        () async => events.add('new'),
      );
      expect(events, ['first', 'other', 'new']);
    },
  );

  test(
    'verified web identity restores progress without persisting credentials',
    () async {
      var writes = 0, requests = 0;
      final store = SourceStore(
        await SharedPreferences.getInstance(),
        SourceSecrets(
          read: (_) async => null,
          write: (_, __) async {
            writes++;
          },
          delete: (_) async {},
        ),
      );
      bridge = InteractionBridge(store);
      registry = InteractionRegistry(store, bridge)..verifyIdentity = true;
      var owner = 'A';
      bridge.reply = (_) async {
        requests++;
        return {'id': owner};
      };
      expect(await registry.knownInteractionAccount('one', 'userId'), isNull);
      await registry.call('one', 'accountInfo', {});
      final account = await registry.knownInteractionAccount('one', 'userId');
      expect(account, await registry.interactionAccount('one', 'userId'));
      final state = VideoState(store.preferences);
      await state.saveProgress(
        'one',
        account,
        'work',
        'video',
        const Duration(milliseconds: 5500),
      );
      final readCount = requests;
      expect(
        state.progress(
          'one',
          await registry.knownInteractionAccount('one', 'userId'),
          'work',
          'video',
        ),
        const Duration(milliseconds: 5500),
      );
      expect(requests, readCount);
      expect(writes, 0);
      await registry.invalidateAccount('one');
      expect(await registry.knownInteractionAccount('one', 'userId'), isNull);
      owner = 'B';
      await registry.call('one', 'accountInfo', {});
      expect(
        state.progress(
          'one',
          await registry.knownInteractionAccount('one', 'userId'),
          'work',
          'video',
        ),
        isNull,
      );
      await registry.invalidateAccount('one');
      owner = 'A';
      await registry.call('one', 'accountInfo', {});
      expect(
        state.progress(
          'one',
          await registry.knownInteractionAccount('one', 'userId'),
          'work',
          'video',
        ),
        const Duration(milliseconds: 5500),
      );
    },
  );
  test(
    'confirmed form keeps unknown across restart and independently verifies hash',
    () async {
      registry.formState = true;
      final form = SourceDescription.fromJson(
        await registry.call('one', 'describe', {}),
      ).actions.single;
      bridge.reply = (op) async => {'confirmed': false};
      await registry.call('one', 'saveForm', {
        'id': 'current',
        'name': 'my group',
        'text': 'private rule',
      });
      final pending = await registry.pendingForm('one', 'current', form);
      expect(jsonMap(pending!['confirmation']).containsKey('text'), false);
      registry = InteractionRegistry(registry.store, bridge)..formState = true;
      bridge.reply = (op) async => {
        'confirmed': true,
        'text': 'different rule',
      };
      expect(
        (await registry.confirmPendingForm(
          'one',
          'current',
          form,
        ))['confirmed'],
        false,
      );
      expect(await registry.pendingForm('one', 'current', form), isNotNull);
      bridge.reply = (op) async => {'confirmed': true, 'text': 'private rule'};
      expect(
        (await registry.confirmPendingForm(
          'one',
          'current',
          form,
        ))['confirmed'],
        true,
      );
      expect(await registry.pendingForm('one', 'current', form), isNull);
    },
  );
  test('definitive no-write rejection permits corrected form retry', () async {
    registry.formState = true;
    bridge.reply = (op) async => {
      '_error': 'invalid input',
      'code': 'write_rejected',
    };
    await expectLater(
      registry.call('one', 'saveForm', {'id': 'current'}),
      throwsA(isA<PluginExecutionException>()),
    );
    final form = SourceDescription.fromJson(
      await registry.call('one', 'describe', {}),
    ).actions.single;
    expect(await registry.pendingForm('one', 'current', form), isNull);
    bridge.reply = (op) async => {'confirmed': true};
    expect(
      (await registry.call('one', 'saveForm', {'id': 'current'}))['confirmed'],
      true,
    );
  });
  test(
    'confirmed multi-state write patches linked confirmed state, not unknown',
    () async {
      registry.choiceState = true;
      registry.likeStateKey = 'vote';
      bridge.reply = (op) async => {
        'confirmed': true,
        'vote': -1,
        'isBookmarked': true,
        'stats': {'score': -2},
      };
      await registry.call('one', 'like', {'id': '42', 'value': -1});
      final current = registry.gallery.present(
        SourceWork.fromJson('one', {'id': '42'}),
      );
      expect(current.data['vote'], -1);
      expect(current.data['isBookmarked'], true);
      bridge.reply = (op) async => {'confirmed': true, 'vote': null};
      final result = await registry.call('one', 'like', {
        'id': '42',
        'value': 0,
      });
      expect(result['confirmed'], false);
      expect(
        registry.gallery
            .present(SourceWork.fromJson('one', {'id': '42'}))
            .data['vote'],
        -1,
      );
    },
  );
  test(
    'late identity cannot replace the new account and same ID survives re-login',
    () async {
      registry.verifyIdentity = true;
      final started = Completer<void>(), late = Completer<Object?>();
      bridge.reply = (_) {
        started.complete();
        return late.future;
      };
      final old = registry.call('one', 'accountInfo', {});
      await started.future;
      await registry.invalidateAccount('one');
      bridge.reply = (_) async => {'id': 'B'};
      await registry.call('one', 'accountInfo', {});
      final accountB = await registry.interactionAccount('one', 'userId');
      late.complete({'id': 'A'});
      await expectLater(
        old,
        throwsA(
          isA<PluginExecutionException>().having(
            (e) => e.code,
            'code',
            'auth_changed',
          ),
        ),
      );
      expect(await registry.interactionAccount('one', 'userId'), accountB);
      await registry.invalidateAccount('one');
      await registry.call('one', 'accountInfo', {});
      expect(await registry.interactionAccount('one', 'userId'), accountB);
    },
  );
  test(
    'late authentication failure cannot invalidate the new account',
    () async {
      final started = Completer<void>(), late = Completer<Object?>();
      bridge.reply = (_) {
        started.complete();
        return late.future;
      };
      final old = registry.call('one', 'getWork', {'id': '9'});
      await started.future;
      await registry.invalidateAccount('one');
      late.complete({'_error': 'expired', 'code': 'auth'});
      await expectLater(
        old,
        throwsA(
          isA<PluginExecutionException>().having(
            (e) => e.code,
            'code',
            'auth_changed',
          ),
        ),
      );
      expect(registry.accountVersion('one'), 1);
      expect(registry.accountNeedsLogin('one'), false);
    },
  );
  test(
    'reply confirmation locks writes and cannot clear a newer pending reply',
    () async {
      bridge.reply = (_) async => {'confirmed': false, 'createdId': 'old'};
      await registry.call('one', 'sendComment', {'id': '9', 'text': 'draft'});
      final started = Completer<void>(), response = Completer<Object?>();
      bridge.reply = (_) {
        started.complete();
        return response.future;
      };
      final confirming = registry.confirmPendingReply('one', '9', null, 'old');
      await started.future;
      await expectLater(
        registry.call('one', 'sendComment', {'id': '9', 'text': 'new'}),
        throwsA(
          isA<PluginExecutionException>().having(
            (e) => e.code,
            'code',
            'write_busy',
          ),
        ),
      );
      response.complete({'confirmed': true, 'createdId': 'old'});
      expect((await confirming)['draftHash'], isNotNull);
      bridge.reply = (_) async => {'confirmed': false, 'createdId': 'new'};
      await registry.call('one', 'sendComment', {'id': '9', 'text': 'new'});
      expect(
        (await registry.confirmPendingReply(
          'one',
          '9',
          null,
          'old',
        ))['confirmed'],
        false,
      );
      expect(
        (await registry.pendingInteraction(
          'one',
          'authToken',
          'sendComment',
          '9:',
        ))!['createdId'],
        'new',
      );
    },
  );
  test(
    'successful authentication accepts its own account invalidation',
    () async {
      bridge.reply = (_) async => {'ok': true};
      expect(await registry.call('one', 'completeAuth', {}), {'ok': true});
      expect(registry.accountVersion('one'), 1);
    },
  );
  test(
    'multi-state read cannot clear a new pending write during journal await',
    () async {
      final journal = DelayedJournal(registry.store.preferences);
      registry = InteractionRegistry(registry.store, bridge, journal: journal);
      bridge.reply = (op) async => op == 'getWork'
          ? {'id': '9', 'isLiked': true, 'isBookmarked': false}
          : {'confirmed': false};
      await registry.call('one', 'like', {'id': '9', 'value': true});
      final reading = registry.call('one', 'getWork', {'id': '9'});
      await journal.clearing.future;
      await registry.call('one', 'bookmark', {'id': '9', 'value': true});
      journal.resume.complete();
      await reading;
      expect(
        await registry.pendingInteraction('one', 'authToken', 'bookmark', '9'),
        isNotNull,
      );
    },
  );
  test(
    'account switch while clearing confirmed write rejects old result',
    () async {
      final journal = DelayedJournal(registry.store.preferences);
      registry = InteractionRegistry(registry.store, bridge, journal: journal);
      bridge.reply = (_) async => {'confirmed': true, 'isLiked': true};
      final writing = registry.call('one', 'like', {'id': '9', 'value': true});
      await journal.clearing.future;
      registry.invalidateAccount('one');
      journal.resume.complete();
      await expectLater(
        writing,
        throwsA(
          isA<PluginExecutionException>().having(
            (e) => e.code,
            'code',
            'auth_changed',
          ),
        ),
      );
    },
  );
  test(
    'new confirmation protocol also protects a legacy operation name',
    () async {
      registry
        ..likeOperation = 'favorite'
        ..likeStateKey = 'isFavorite';
      bridge.reply = (_) async => {'confirmed': false};
      await registry.call('one', 'favorite', {'id': '9', 'value': true});
      expect(
        registry.gallery
            .present(SourceWork.fromJson('one', {'id': '9'}))
            .isFavorite,
        false,
      );
    },
  );
  test('an older read cannot resolve a later unknown write', () async {
    final started = Completer<void>(), oldRead = Completer<Object?>();
    bridge.reply = (op) {
      if (op == 'getWork') {
        started.complete();
        return oldRead.future;
      }
      return Future.value({'confirmed': false});
    };
    final reading = registry.call('one', 'getWork', {'id': '9'});
    await started.future;
    await registry.call('one', 'like', {'id': '9', 'value': true});
    oldRead.complete({'id': '9', 'isLiked': false});
    await reading;
    await expectLater(
      registry.call('one', 'like', {'id': '9', 'value': true}),
      throwsA(
        isA<PluginExecutionException>().having(
          (e) => e.code,
          'code',
          'pending_write',
        ),
      ),
    );
  });
  for (final failure in ['plugin', 'redirect', 'permission']) {
    test('write followed by $failure retains unknown state', () async {
      bridge.reply = (_) async => {'_error': 'after dispatch', 'code': failure};
      await expectLater(
        registry.call('one', 'like', {'id': '9', 'value': true}),
        throwsA(isA<PluginExecutionException>()),
      );
      await expectLater(
        registry.call('one', 'like', {'id': '9', 'value': true}),
        throwsA(
          isA<PluginExecutionException>().having(
            (e) => e.code,
            'code',
            'pending_write',
          ),
        ),
      );
    });
  }
  test(
    'confirmed follow uses independently returned state, not requested value',
    () async {
      bridge.reply = (_) async => {
        'confirmed': true,
        'isFollowed': false,
        'followState': 'pending',
      };
      await registry.call('one', 'follow', {'id': '3', 'value': true});
      final state = registry.gallery.entity('one', 'creator', {'id': '3'});
      expect(state['isFollowed'], false);
      expect(state['followState'], 'pending');
    },
  );
  test(
    'unconfirmed writes survive restart and require readback before another write',
    () async {
      var writes = 0;
      bridge.reply = (op) async {
        if (op == 'getWork') return {'id': '9', 'isLiked': true};
        writes++;
        return {'confirmed': false, 'message': '结果待核对'};
      };
      await registry.call('one', 'like', {'id': '9', 'value': true});
      expect(
        registry.gallery
            .present(SourceWork.fromJson('one', {'id': '9'}))
            .data['isLiked'],
        isNull,
      );
      final restarted = InteractionRegistry(registry.store, bridge);
      await expectLater(
        restarted.call('one', 'like', {'id': '9', 'value': true}),
        throwsA(
          isA<PluginExecutionException>().having(
            (e) => e.code,
            'code',
            'pending_write',
          ),
        ),
      );
      expect(writes, 1);
      await restarted.call('one', 'getWork', {'id': '9'});
      expect(
        restarted.gallery
            .present(SourceWork.fromJson('one', {'id': '9'}))
            .data['isLiked'],
        true,
      );
      bridge.reply = (_) async => {'confirmed': true, 'isLiked': false};
      await restarted.call('one', 'like', {'id': '9', 'value': false});
    },
  );
  test('a new mutation never replays after authentication failure', () async {
    var writes = 0;
    bridge.reply = (op) async {
      if (op == 'like') writes++;
      return {'_error': 'expired', 'code': 'auth'};
    };
    await expectLater(
      registry.call('one', 'like', {'id': '9', 'value': true}),
      throwsA(isA<PluginExecutionException>()),
    );
    expect(writes, 1);
  });
  test(
    'duplicate actions are blocked while the first entity write is in flight',
    () async {
      final started = Completer<void>(), response = Completer<Object?>();
      bridge.reply = (_) {
        started.complete();
        return response.future;
      };
      final first = registry.call('one', 'like', {'id': '9', 'value': true});
      await started.future;
      await expectLater(
        registry.call('one', 'like', {'id': '9', 'value': true}),
        throwsA(
          isA<PluginExecutionException>().having(
            (e) => e.code,
            'code',
            'write_busy',
          ),
        ),
      );
      response.complete({'confirmed': true, 'isLiked': true});
      await first;
    },
  );
}
