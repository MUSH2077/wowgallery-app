import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/source_settings.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/source_store.dart';
import 'source_host_test.dart' show FixtureRegistry;

class AuthRegistry extends FixtureRegistry {
  AuthRegistry(super.store);
  @override
  Future<SourceDescription> specification(
    String id, {
    PluginCancellation? cancellation,
  }) async => SourceDescription.fromJson(await descriptor(id, status: false));
  Future<Map<String, dynamic>> descriptor(
    String id, {
    bool status = true,
  }) async {
    final official = store.find(id).config['authMode'] == 'official';
    final bearer = await store.secrets.read(id, 'bearerToken');
    final cookie = await store.secrets.read(id, 'authToken');
    final csrf = await store.secrets.read(id, 'csrfToken');
    return {
      'operations': ['beginAuth'],
      'auth': {
        'kind': official ? 'form' : 'webview',
        'label': official ? '配置官方 API' : '登录 X 网页',
        'credentialKeys': official
            ? ['bearerToken', 'costAcknowledged']
            : ['authToken', 'csrfToken'],
        if (status)
          'statusLabel': official
              ? bearer == null
                    ? '未配置官方 Bearer'
                    : '已保存官方 Bearer · 尚未允许使用额度'
              : cookie != null && csrf != null
              ? '已保存 X 网页会话'
              : '未登录 X 网页会话',
      },
      'settings': [
        {
          'key': 'downloadAfterBookmark',
          'label': '收藏后下载',
          'group': 'download',
          'type': 'boolean',
        },
        {
          'key': 'authMode',
          'label': '接入方式',
          'group': 'account',
          'type': 'select',
          'options': [
            {'value': 'web', 'label': '网页登录会话'},
            {'value': 'official', 'label': '官方 API（使用自己的额度）'},
          ],
        },
        {
          'key': 'bearerToken',
          'label': '官方 Bearer Token',
          'group': 'account',
          'secret': true,
        },
        {
          'key': 'costAcknowledged',
          'label': '允许使用额度',
          'group': 'account',
          'type': 'boolean',
          'secret': true,
        },
      ],
    };
  }

  @override
  Future<Map<String, dynamic>> call(
    String id,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  }) async {
    calls.add(operation);
    if (operation == 'describe') return descriptor(id);
    throw StateError('Unexpected site request: $operation');
  }
}

void main() {
  late AuthRegistry registry;
  late Map<String, String> secrets;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    secrets = {};
    registry = AuthRegistry(
      SourceStore(
        await SharedPreferences.getInstance(),
        SourceSecrets(
          read: (key) async => secrets[key],
          write: (key, value) async {
            secrets[key] = value;
          },
          delete: (key) async {
            secrets.remove(key);
          },
        ),
      ),
    );
    await registry.store.save(
      const SourceInstance(
        id: 'sample.one',
        pluginId: 'sample',
        name: 'X',
        config: {'authMode': 'web'},
      ),
    );
  });
  Future<void> open(WidgetTester tester, {String section = 'account'}) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sourceRegistryProvider.overrideWith((ref) async => registry),
        ],
        child: MaterialApp(
          home: SourceSettings('sample.one', section: section),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'signed out account puts sign-in before version and hides logout',
    (tester) async {
      await open(tester);
      expect(find.text('退出当前账号'), findsNothing);
      expect(
        tester.getTopLeft(find.text('登录 X 网页')).dy,
        lessThan(tester.getTopLeft(find.text('插件版本')).dy),
      );
    },
  );
  testWidgets(
    'initial status uses actual descriptor and a partial cookie is not a session',
    (tester) async {
      await registry.store.secrets.write(
        'sample.one',
        'authToken',
        'synthetic-cookie',
      );
      await open(tester);
      expect(find.text('未登录 X 网页会话'), findsOneWidget);
      expect(find.text('已保存授权'), findsNothing);
      expect(registry.calls.toSet(), {'describe'});
    },
  );
  testWidgets(
    'mode save refreshes status and login kind without requesting the site',
    (tester) async {
      await registry.store.secrets.write(
        'sample.one',
        'bearerToken',
        'synthetic-bearer',
      );
      await open(tester);
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('官方 API（使用自己的额度）').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存配置'));
      await tester.pumpAndSettle();
      expect(find.text('已保存官方 Bearer · 尚未允许使用额度'), findsOneWidget);
      expect(find.text('配置官方 API'), findsNothing);
      expect(find.text('保存配置'), findsOneWidget);
      expect(registry.calls.toSet(), {'describe'});
      expect(registry.store.find('sample.one').config['authMode'], 'official');
      await tester.pumpWidget(const SizedBox.shrink());
      await open(tester);
      expect(find.text('已保存官方 Bearer · 尚未允许使用额度'), findsOneWidget);
    },
  );
  testWidgets(
    'ordinary content settings preserve the favorite cover authorization',
    (tester) async {
      final epoch = registry.favoriteCoverEpoch('sample.one');
      await open(tester, section: 'download');
      await tester.tap(find.text('收藏后下载'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存配置'));
      await tester.pumpAndSettle();
      expect(
        registry.store.find('sample.one').config['downloadAfterBookmark'],
        true,
      );
      expect(registry.favoriteCoverEpoch('sample.one'), epoch);
    },
  );
  for (final mode in ['web', 'official']) {
    testWidgets('logout of $mode preserves the other mode credentials', (
      tester,
    ) async {
      await registry.store.save(
        registry.store.find('sample.one').copyWith(config: {'authMode': mode}),
      );
      for (final field in [
        'bearerToken',
        'costAcknowledged',
        'authToken',
        'csrfToken',
      ]) {
        await registry.store.secrets.write(
          'sample.one',
          field,
          'synthetic-$field',
        );
      }
      await open(tester);
      await tester.ensureVisible(find.text('退出当前账号'));
      await tester.tap(find.text('退出当前账号'));
      await tester.pumpAndSettle();
      final cleared = mode == 'web'
          ? ['authToken', 'csrfToken']
          : ['bearerToken', 'costAcknowledged'];
      final retained = mode == 'web'
          ? ['bearerToken', 'costAcknowledged']
          : ['authToken', 'csrfToken'];
      for (final field in cleared) {
        expect(await registry.store.secrets.read('sample.one', field), isNull);
      }
      for (final field in retained) {
        expect(
          await registry.store.secrets.read('sample.one', field),
          'synthetic-$field',
        );
      }
      expect(registry.calls.toSet(), {'describe'});
    });
  }
}
