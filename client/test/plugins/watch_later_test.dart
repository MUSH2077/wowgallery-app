import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/creator_library.dart';
import 'package:wowgallery/plugins/group_tree.dart';
import 'package:wowgallery/plugins/local_favorites.dart';

void main() {
  const id = kWatchLaterGroupId;
  test('upgrade preserves custom groups even when names overlap', () {
    expect(missingDefaultGroups({'custom': kWatchLaterGroupName}, {}), {
      kRecycleBinGroupId: kRecycleBinGroupName,
    });
    expect(missingDefaultGroups({'custom': kRecycleBinGroupName}, {}), {
      id: kWatchLaterGroupName,
    });
    expect(
      missingDefaultGroups({kRecycleBinGroupId: kRecycleBinGroupName}, {}),
      {id: kWatchLaterGroupName},
    );
  });
  test(
    'watch later can contain books and authors but is not a default, star or bin',
    () async {
      final dir = await Directory.systemTemp.createTemp('watch_later');
      addTearDown(() => dir.delete(recursive: true));
      final works = LocalFavoriteStore(dir);
      final authors = CreatorLibraryStore(dir);
      addTearDown(works.dispose);
      addTearDown(authors.dispose);
      await works.load();
      await authors.load();
      final custom = await works.createCategory('Mine');
      await works.setDefaultCategory(custom);
      for (var i = 0; i < 2; i++) {
        await works.ensureDefaultGroups();
        await authors.ensureDefaultGroups();
      }
      expect(works.categories[id], kWatchLaterGroupName);
      expect(authors.groups[id], kWatchLaterGroupName);
      final work = SourceWork.fromJson('a.b', {'id': 'a', 'title': 'Example'});
      await works.add(
        work,
        const SourceInstance(id: 'a.b', pluginId: 'a', name: 'Sample'),
        starred: false,
      );
      await works.setCategory(work.ref, id, true);
      final author = await authors.add('Example');
      await authors.setCreatorGroups(author.id, {id});
      for (final change in <Future<void> Function()>[
        () => works.renameCategory(id, 'Renamed'),
        () => works.moveCategory(id, custom),
        () => works.deleteCategory(id),
        () => works.setDefaultCategory(id),
        () => authors.renameGroup(id, 'Renamed'),
        () => authors.moveGroup(id, null),
        () => authors.deleteGroup(id),
        () => authors.setDefaultGroup(id),
      ]) {
        await expectLater(change(), throwsFormatException);
      }
      expect(works.defaultCategoryId, custom);
      expect(works.find(work.ref)!.categoryIds, containsAll([id, custom]));
      expect(works.find(work.ref)!.starred, isFalse);
      expect(authors.find(author.id)!.groupIds, {id});
      expect(authors.isInRecycleBin(authors.find(author.id)!), isFalse);
      await works.setCategory(work.ref, id, false);
      expect(works.find(work.ref)!.categoryIds, {custom});
    },
  );
}
