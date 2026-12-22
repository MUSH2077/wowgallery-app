import 'dart:io';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/core/host_cache.dart';
import 'package:wowgallery/library/host_database.dart';
import 'package:wowgallery/library/host_storage_ledger.dart';

void main() {
  test(
    'ledger separates physical shared files, source attribution and missing covers',
    () async {
      final root = await Directory.systemTemp.createTemp('ledger-');
      final temp = await Directory('${root.path}/temp').create();
      final support = await Directory('${root.path}/support').create();
      final covers = await Directory(
        '${support.path}/local-favorites/covers',
      ).create(recursive: true);
      final db = HostDatabase(NativeDatabase.memory());
      addTearDown(() async {
        await db.close();
        await root.delete(recursive: true);
      });
      await db.load();
      final token = '${'a' * 64}.thumb', missing = '${'b' * 64}.thumb';
      await db.write('library', {
        'items': [
          for (final id in ['one', 'two'])
            {
              'ref': {'instanceId': id, 'id': 'same'},
              'cover': token,
            },
          {
            'ref': {'instanceId': 'one', 'id': 'missing'},
            'cover': missing,
          },
        ],
        'categories': {},
      });
      await File('${covers.path}/$token').writeAsBytes([1, 2, 3]);
      await File('${covers.path}/orphan.thumb').writeAsBytes([1, 2]);
      final cache = HostCacheManager(temp);
      final known = await File(
        '${temp.path}/source-123',
      ).writeAsBytes([1, 2, 3, 4]);
      cache.register(known, CacheCategory.browsing, instanceId: 'one');
      await File('${temp.path}/source-456').writeAsBytes([1]);
      final personal = await File(
        '${temp.path}/personal-photo.jpg',
      ).writeAsBytes([9]);
      final ledger = await HostStorageLedger.measure(support, cache, db);
      expect(ledger.physical[StorageArea.covers]!.bytes, 5);
      expect(ledger.coversByInstance[null]!.bytes, 5);
      expect(ledger.coverAttribution[CoverOwnership.shared]!.bytes, 3);
      expect(ledger.coverAttribution[CoverOwnership.unattributed]!.bytes, 2);
      final unreadable = await HostStorageLedger.measure(
        support,
        cache,
        db,
        coverFiles: (_) => Stream.error(
          const FileSystemException('synthetic inaccessible directory'),
        ),
      );
      expect(unreadable.missingCovers, isNull);
      expect(unreadable.coversFor('one').bytes, isNull);
      expect(unreadable.coversFor('unknown-instance').bytes, isNull);
      expect(unreadable.coverAttribution[CoverOwnership.shared]!.bytes, isNull);
      expect(unreadable.attributionReadable, false);
      expect(ledger.missingCovers, 1);
      expect(ledger.cacheByInstance['one']![CacheCategory.browsing]!.bytes, 4);
      expect(ledger.cacheByInstance[null]![CacheCategory.browsing]!.bytes, 1);
      expect(await known.exists(), true);
      expect(await personal.exists(), true);
    },
  );
}
