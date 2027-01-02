import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wowgallery/core/host_strings.dart';
import 'package:wowgallery/features/source_host/source_local_scope.dart';
import 'package:wowgallery/plugins/source_tab_bar_policy.dart';
import 'package:wowgallery/shared/widgets/wow_containers.dart';
import 'package:wowgallery/shared/widgets/wow_hierarchy_rails.dart';

void main() {
  testWidgets(
    'SourceLocalScope tabs support long-press reorder, hide with zero-lockout, and + restore via SourceTabBarStore',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await tester.runAsync(SharedPreferences.getInstance);
      final store = SourceTabBarStore(prefs!);
      const instanceId = 'sample.one';
      final allIds = [for (final t in kSourceLocalTabs) t.id];
      var selectedIndex = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: ListenableBuilder(
            listenable: store,
            builder: (context, _) {
              HostStrings.bind(context);
              final resolved = store
                  .layoutFor(instanceId, SourceTabBarStore.localTabsScope)
                  .resolve(kSourceLocalTabs, (t) => t.id, minVisible: 1);
              final safeIdx = selectedIndex.clamp(
                0,
                resolved.visible.length - 1,
              );
              return SourceLocalScope(
                instanceId: instanceId,
                index: safeIdx,
                tabsList: resolved.visible,
                hiddenCount: resolved.hidden.length,
                onSelected: (idx) => selectedIndex = idx,
                onReorder: (o, n) => store.reorder(
                  instanceId,
                  SourceTabBarStore.localTabsScope,
                  [for (final t in resolved.visible) t.id],
                  o,
                  n,
                ),
                onRemove: (id) => store.hide(
                  instanceId,
                  SourceTabBarStore.localTabsScope,
                  id,
                  allIds: allIds,
                  minVisible: 1,
                ),
                onManage: () => showWowActionSheet<void>(
                  context: context,
                  builder: (sheetCtx) => SafeArea(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final tab in kSourceLocalTabs)
                          TextButton(
                            key: ValueKey('restore:${tab.id}'),
                            onPressed: () async {
                              await store.restore(
                                instanceId,
                                SourceTabBarStore.localTabsScope,
                                tab.id,
                              );
                              if (sheetCtx.mounted) {
                                Navigator.of(sheetCtx).pop();
                              }
                            },
                            child: Text(tab.label),
                          ),
                      ],
                    ),
                  ),
                ),
                child: Builder(
                  builder: (context) {
                    final scope = SourceLocalScope.maybeOf(context)!;
                    return Scaffold(
                      appBar: AppBar(bottom: scope.tabs()),
                      body: const SizedBox.shrink(),
                    );
                  },
                ),
              );
            },
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.byType(WowEditorialTabStrip), findsOneWidget);
      expect(find.byKey(const ValueKey('local-subtab:0')), findsOneWidget);
      expect(find.byKey(const ValueKey('local-subtab:3')), findsOneWidget);

      // Long-press enters edit mode.
      final g = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey('local-subtab:0'))),
      );
      await tester.pump(const Duration(milliseconds: 650));
      await g.up();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byKey(const ValueKey('local-subtabs-done')), findsOneWidget);

      // Hide downloads (id: 'downloads').
      await tester.tap(find.byKey(const ValueKey('rail-delete:downloads')));
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        store.layoutFor(instanceId, SourceTabBarStore.localTabsScope).hidden,
        contains('downloads'),
      );

      // Reorder creators to front.
      final from = tester.getCenter(
        find.byKey(const ValueKey('local-subtab:1')),
      );
      final to = tester.getCenter(find.byKey(const ValueKey('local-subtab:0')));
      await tester.dragFrom(from, to - from);
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        store
            .layoutFor(instanceId, SourceTabBarStore.localTabsScope)
            .order
            .first,
        'creators',
      );

      // Exit edit mode before opening restore sheet / settling animations.
      await tester.tap(find.byKey(const ValueKey('local-subtabs-done')));
      await tester.pump(const Duration(milliseconds: 100));

      // Restore downloads via '+' manage action.
      await tester.tap(find.byKey(const ValueKey('local-subtabs-add')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('restore:downloads')));
      await tester.pumpAndSettle();
      expect(
        store.layoutFor(instanceId, SourceTabBarStore.localTabsScope).hidden,
        isEmpty,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
