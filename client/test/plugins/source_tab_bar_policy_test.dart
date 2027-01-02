import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wowgallery/plugins/source_tab_bar_policy.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('SourceTabBarLayout', () {
    test(
      'orders items, appends newly declared items, and ignores stale IDs',
      () {
        const layout = SourceTabBarLayout(
          order: ['stale', 'c', 'a'],
          hidden: {'stale-hidden'},
        );
        final resolved = layout.resolve(
          ['a', 'b', 'c', 'd'],
          (id) => id,
          minVisible: 1,
        );
        expect(resolved.visible, ['c', 'a', 'b', 'd']);
        expect(resolved.hidden, isEmpty);
      },
    );

    test('enforces minVisible zero-lockout invariant', () {
      const layout = SourceTabBarLayout(
        order: ['b', 'a', 'c'],
        hidden: {'a', 'b', 'c'},
      );
      final resolved = layout.resolve(
        ['a', 'b', 'c'],
        (id) => id,
        minVisible: 1,
      );
      expect(resolved.visible, ['b']);
      expect(resolved.hidden, ['a', 'c']);
    });

    test('round-trips JSON cleanly', () {
      const original = SourceTabBarLayout(
        order: ['x', 'y'],
        hidden: {'z', 'w'},
      );
      final restored = SourceTabBarLayout.fromJson(original.toJson());
      expect(restored, equals(original));
      expect(restored.hashCode, equals(original.hashCode));
    });
  });

  group('SourceTabBarStore', () {
    test(
      'persists reorder, hide, restore, resetScope, and removeInstance',
      () async {
        final prefs = await SharedPreferences.getInstance();
        final store = SourceTabBarStore(prefs);
        var notifications = 0;
        store.addListener(() => notifications++);

        const instanceId = 'pixiv-1';
        const scope = SourceTabBarStore.localTabsScope;
        const all = ['library', 'creators', 'downloads', 'history'];

        // Reorder: move 'downloads' (index 2) to front (index 0).
        await store.reorder(instanceId, scope, all, 2, 0);
        expect(
          store.layoutFor(instanceId, scope).resolve(all, (id) => id).visible,
          ['downloads', 'library', 'creators', 'history'],
        );
        expect(store.revision(instanceId), 1);
        expect(notifications, 1);

        // Hide until 1 remains; hiding the last visible item is rejected.
        expect(
          await store.hide(instanceId, scope, 'downloads', allIds: all),
          isTrue,
        );
        expect(
          await store.hide(instanceId, scope, 'library', allIds: all),
          isTrue,
        );
        expect(
          await store.hide(instanceId, scope, 'creators', allIds: all),
          isTrue,
        );
        expect(
          await store.hide(instanceId, scope, 'history', allIds: all),
          isFalse,
        );

        // Reload from SharedPreferences to verify durability.
        final reloaded = SourceTabBarStore(prefs);
        final resolved = reloaded
            .layoutFor(instanceId, scope)
            .resolve(all, (id) => id, minVisible: 1);
        expect(resolved.visible, ['history']);
        expect(resolved.hidden, ['downloads', 'library', 'creators']);

        // Restore one tab.
        await reloaded.restore(instanceId, scope, 'library');
        expect(
          reloaded
              .layoutFor(instanceId, scope)
              .resolve(all, (id) => id)
              .visible,
          ['library', 'history'],
        );

        // Reset scope restores defaults.
        await reloaded.resetScope(instanceId, scope);
        expect(reloaded.layoutFor(instanceId, scope).isDefault, isTrue);

        // removeInstance clears all scopes for that instance only.
        await reloaded.reorder(
          'inst-a',
          SourceTabBarStore.creatorTabsScope,
          ['a', 'b'],
          1,
          0,
        );
        await reloaded.reorder(
          'inst-b',
          SourceTabBarStore.creatorTabsScope,
          ['a', 'b'],
          1,
          0,
        );
        await reloaded.removeInstance('inst-a');
        expect(
          reloaded
              .layoutFor('inst-a', SourceTabBarStore.creatorTabsScope)
              .isDefault,
          isTrue,
        );
        expect(
          reloaded
              .layoutFor('inst-b', SourceTabBarStore.creatorTabsScope)
              .isDefault,
          isFalse,
        );
      },
    );
  });
}
