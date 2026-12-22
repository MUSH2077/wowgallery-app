import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/core/host_cache.dart';

void main() {
  test(
    'editor originals and system-share copies remain clearable after restart',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'editor-output-cache-',
      );
      addTearDown(() => root.delete(recursive: true));
      final output = await File(
        '${root.path}/wowgallery-export-editor-first.png',
      ).writeAsBytes([1, 2, 3]);
      final shares = await Directory('${root.path}/share_plus').create();
      final copy = await File(
        '${shares.path}/wowgallery-export-editor-second.jpg',
      ).writeAsBytes([4, 5, 6, 7, 8]);
      final unrelated = await File(
        '${root.path}/personal-photo.png',
      ).writeAsBytes([9]);
      final original = HostCacheManager(root);
      original.register(output, CacheCategory.sharing, instanceId: 'one');
      await original.flushOwnership();

      final reopened = HostCacheManager(root);
      expect((await reopened.inspect())[CacheCategory.sharing]!.bytes, 8);
      final lease = reopened.retainSharingSession();
      expect((await reopened.clear({CacheCategory.sharing})).deletedFiles, 0);
      expect(await output.exists(), isTrue);
      expect(await copy.exists(), isTrue);
      lease.release();

      expect((await reopened.clear({CacheCategory.sharing})).deletedFiles, 2);
      expect(await output.exists(), isFalse);
      expect(await copy.exists(), isFalse);
      expect(await unrelated.exists(), isTrue);
    },
  );
}
