import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/external_entity_actions.dart';
import 'package:wowgallery/library/external_entity.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'source_host_test.dart' show fixture, FixtureRegistry;

class MenuFixture extends FixtureRegistry {
  MenuFixture(super.store)
    : super(
        bundled: {
          'sample': SourcePackage(
            PluginManifest.fromJson({
              'id': 'sample',
              'name': 'Example',
              'entry': 'main.dart',
              'version': '1.0.0',
              'sdkMajor': 1,
              'publisher': 'fixture',
              'permissions': [],
              'domains': [],
              'requiredHostCapabilities': ['entity.externalActions'],
            }),
            '',
          ),
        },
      );
  final describedIds = <String>[];
  bool available = true, failed = false;
  int described = 0, prepared = 0, submitted = 0;
  @override
  Future<SourceDescription> descriptionFor(
    String id, {
    PluginCancellation? cancellation,
  }) async {
    describedIds.add(id);
    described++;
    if (failed) throw const PluginExecutionException('网络失败', code: 'network');
    return SourceDescription.fromJson({
      'operations': ['prepare', 'submit'],
      'externalActions': [
        if (available)
          {
            'id': 'capture',
            'label': '提交服务器抓取',
            'target': 'work',
            'prepare': 'prepare',
            'submit': 'submit',
          },
      ],
    });
  }

  @override
  Future<Map<String, dynamic>> call(
    String id,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  }) async {
    if (operation == 'prepare') prepared++;
    if (operation == 'submit') submitted++;
    return {'fields': [], 'message': '已准备'};
  }
}

void main() {
  Future<void> open(WidgetTester tester, MenuFixture registry) async {
    final work = SourceWork.fromJson('sample.one', {
      'id': '1',
      'title': 'Work',
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sourceRegistryProvider.overrideWith((ref) async => registry),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => IconButton(
                tooltip: '作品菜单',
                icon: const Icon(Icons.more_horiz),
                onPressed: () => showGalleryEntityMenu(
                  context,
                  registry,
                  ExternalEntity.work(registry.store.find('sample.one'), work),
                  items: const [
                    PopupMenuItem(value: 'copy', child: Text('复制链接')),
                  ],
                  onSelected: (_) {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(registry.described, 0);
    expect(registry.prepared, 0);
    await tester.tap(find.byTooltip('作品菜单'));
    await tester.pumpAndSettle();
    expect(registry.described, 0);
    expect(registry.prepared, 0);
    await tester.tap(find.text('账号二'));
    await tester.pumpAndSettle();
    expect(registry.describedIds, ['sample.two']);
  }

  testWidgets(
    'named target operation only prepares on selection; cancellation never writes',
    (tester) async {
      final registry = MenuFixture((await fixture()).store);
      await open(tester, registry);
      expect(find.text('远端来源操作'), findsNothing);
      expect(find.text('提交服务器抓取'), findsOneWidget);
      expect(find.text('账号二'), findsOneWidget);
      expect(registry.prepared, 0);
      await tester.tap(find.text('提交服务器抓取'));
      await tester.pumpAndSettle();
      expect(registry.prepared, 1);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      expect(registry.submitted, 0);
    },
  );
  testWidgets(
    'unsupported actions are absent; capability failures have retry',
    (tester) async {
      final registry = MenuFixture((await fixture()).store)..available = false;
      await open(tester, registry);
      expect(find.text('提交服务器抓取'), findsNothing);
      expect(find.text('当前没有可用的外部操作'), findsNothing);
      Navigator.of(tester.element(find.text('复制链接'))).pop();
      await tester.pumpAndSettle();
      registry.failed = true;
      await tester.tap(find.byTooltip('作品菜单'));
      await tester.pumpAndSettle();
      expect(registry.described, 1);
      await tester.tap(find.text('账号二'));
      await tester.pumpAndSettle();
      expect(find.textContaining('可用操作读取失败'), findsOneWidget);
      registry.failed = false;
      registry.available = true;
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(find.text('提交服务器抓取'), findsOneWidget);
      expect(find.textContaining('可用操作读取失败'), findsNothing);
      expect(registry.submitted, 0);
    },
  );
}
