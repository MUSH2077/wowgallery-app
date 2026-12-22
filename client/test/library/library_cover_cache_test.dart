import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/library/host_database.dart';
import 'package:wowgallery/plugins/local_favorites.dart';

import '../../benchmark/library_capacity.dart';

void main() {
  late Directory root;
  late HostDatabase db;
  late LocalFavoriteStore library;
  late File image;
  const target = WorkRef('capacity.one', '0');
  setUp(() async {
    root = await Directory.systemTemp.createTemp('library-cover-cache-');
    db = HostDatabase.open(File('${root.path}/library.sqlite'));
    await db.load();
    await db.writeAll(capacityFixture(10));
    library = LocalFavoriteStore(root, database: db);
    await library.load();
    image = await File('${root.path}/image').writeAsBytes([1, 2, 3]);
  });
  tearDown(() async {
    library.dispose();
    await db.close();
    await root.delete(recursive: true);
  });

  test(
    'authorized cover repair retains all work preferences after reopening',
    () async {
      final before = library.find(target)!.toJson();
      final others = library.items
          .where((item) => item.ref.id != target.id)
          .map((item) => item.toJson())
          .toList();
      expect(
        await library.cacheCover(
          target,
          image,
          kind: 'document',
          epoch: 7,
          isCurrent: () => true,
        ),
        true,
      );
      final saved = library.find(target)!;
      expect(saved.toJson(), {
        ...before,
        'cover': saved.cover,
        'coverKind': 'document',
        'coverEpoch': 7,
      });
      expect(await library.coverFile(saved)!.readAsBytes(), [1, 2, 3]);
      await db.close();
      db = HostDatabase.open(File('${root.path}/library.sqlite'));
      await db.load();
      final restored = LocalFavoriteStore(root, database: db);
      try {
        await restored.load();
        expect(restored.find(target)!.toJson(), saved.toJson());
        expect(
          restored.items
              .where((item) => item.ref.id != target.id)
              .map((item) => item.toJson())
              .toList(),
          others,
        );
      } finally {
        restored.dispose();
      }
    },
  );

  test(
    'context revoked during cover copy leaves record and cover directory unchanged',
    () async {
      final before = library.find(target)!.toJson();
      var checks = 0;
      expect(
        await library.cacheCover(
          target,
          image,
          kind: 'document',
          epoch: 7,
          isCurrent: () => ++checks == 1,
        ),
        false,
      );
      expect(library.find(target)!.toJson(), before);
      expect(await Directory('${root.path}/covers').list().toList(), isEmpty);
    },
  );

  test('a removed work cannot be resurrected by a late cover repair', () async {
    await library.remove(target);
    expect(
      await library.cacheCover(
        target,
        image,
        kind: 'document',
        epoch: 7,
        isCurrent: () => true,
      ),
      false,
    );
    expect(library.find(target), isNull);
  });

  test(
    'failed cover commit keeps old metadata and removes the uncommitted copy',
    () async {
      final before = library.find(target)!.toJson();
      await db.customStatement(
        "CREATE TRIGGER reject_cover BEFORE UPDATE ON host_documents BEGIN SELECT RAISE(ABORT, 'synthetic disk failure'); END",
      );
      await expectLater(
        library.cacheCover(
          target,
          image,
          kind: 'document',
          epoch: 7,
          isCurrent: () => true,
        ),
        throwsA(anything),
      );
      expect(library.find(target)!.toJson(), before);
      expect(await Directory('${root.path}/covers').list().toList(), isEmpty);
      final restored = LocalFavoriteStore(root, database: db);
      try {
        await restored.load();
        expect(restored.find(target)!.toJson(), before);
      } finally {
        restored.dispose();
      }
    },
  );
}
