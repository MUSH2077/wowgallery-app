import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/plugins/video_save_owned_file.dart';

void main() {
  test(
    'sample hashing uses only the bounded sealed extent and guards its owner',
    () async {
      final root = await Directory(
        '${Directory.current.path}/.dart_tool',
      ).createTemp('video-owned-payload-');
      addTearDown(() => root.delete(recursive: true));
      final file = await File(
        '${root.path}/video.part',
      ).writeAsString('prefix:abc:suffix', flush: true);
      var current = true;
      final owned = await VideoSaveOwnedFile.seal(
        staging: root,
        file: file,
        maxBytes: 100,
        checkCurrent: () {
          if (!current) throw StateError('original owner revoked');
        },
      );
      expect(
        await owned.payloadSha256(7, 3),
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
      );
      for (final (offset, length) in [
        (-1, 1),
        (0, 0),
        (17, 1),
        (16, 2),
        (9007199254740991, 1),
      ]) {
        await expectLater(
          owned.payloadSha256(offset, length),
          throwsA(
            isA<VideoSaveOwnedFileException>().having(
              (e) => e.code,
              'code',
              'payload_bounds',
            ),
          ),
        );
      }
      current = false;
      await expectLater(owned.payloadSha256(7, 3), throwsStateError);
    },
  );
  test(
    'unchanged owned bytes remain bound across a full verification',
    () async {
      final root = await Directory(
        '${Directory.current.path}/.dart_tool',
      ).createTemp('video-owned-file-');
      addTearDown(() => root.delete(recursive: true));
      final file = await File(
        '${root.path}/video.part',
      ).writeAsBytes(List<int>.filled(2 * 64 * 1024 + 17, 7), flush: true);
      final owned = await VideoSaveOwnedFile.seal(
        staging: root,
        file: file,
        maxBytes: 200000,
        checkCurrent: () {},
      );
      expect(owned.length, 131089);
      expect(await owned.payloadSha256(0, owned.length), owned.sha256);
      await owned.verify();
    },
  );
  test('sealing refuses a file belonging to another staging owner', () async {
    final root = await Directory(
      '${Directory.current.path}/.dart_tool',
    ).createTemp('video-owned-file-');
    final outside = await Directory(
      '${Directory.current.path}/.dart_tool',
    ).createTemp('video-other-file-');
    addTearDown(() async {
      await root.delete(recursive: true);
      await outside.delete(recursive: true);
    });
    final file = await File('${outside.path}/video.part').writeAsBytes([1]);
    await expectLater(
      VideoSaveOwnedFile.seal(
        staging: root,
        file: file,
        maxBytes: 1024,
        checkCurrent: () {},
      ),
      throwsA(
        isA<VideoSaveOwnedFileException>().having(
          (e) => e.code,
          'code',
          'invalid_input',
        ),
      ),
    );
    expect(await file.readAsBytes(), [1]);
  });
  for (final size in [0, 5]) {
    test('sealing refuses an empty or oversized file $size', () async {
      final root = await Directory(
        '${Directory.current.path}/.dart_tool',
      ).createTemp('video-owned-file-');
      addTearDown(() => root.delete(recursive: true));
      final file = await File(
        '${root.path}/video.part',
      ).writeAsBytes(List.filled(size, 1));
      await expectLater(
        VideoSaveOwnedFile.seal(
          staging: root,
          file: file,
          maxBytes: 4,
          checkCurrent: () {},
        ),
        throwsA(
          isA<VideoSaveOwnedFileException>().having(
            (e) => e.code,
            'code',
            'limit',
          ),
        ),
      );
    });
  }
  test('verification preserves an account revocation error', () async {
    final root = await Directory(
      '${Directory.current.path}/.dart_tool',
    ).createTemp('video-owned-file-');
    addTearDown(() => root.delete(recursive: true));
    final file = await File('${root.path}/video.part').writeAsBytes([1]);
    var current = true;
    final revoked = StateError('source owner revoked');
    final owned = await VideoSaveOwnedFile.seal(
      staging: root,
      file: file,
      maxBytes: 1024,
      checkCurrent: () {
        if (!current) throw revoked;
      },
    );
    current = false;
    await expectLater(owned.verify(), throwsA(same(revoked)));
  });
  test('verification refuses a truncated or grown owned file', () async {
    final root = await Directory(
      '${Directory.current.path}/.dart_tool',
    ).createTemp('video-owned-file-');
    addTearDown(() => root.delete(recursive: true));
    final file = await File('${root.path}/video.part').writeAsBytes([1, 2]);
    final owned = await VideoSaveOwnedFile.seal(
      staging: root,
      file: file,
      maxBytes: 1024,
      checkCurrent: () {},
    );
    await file.writeAsBytes([1]);
    await expectLater(
      owned.verify(),
      throwsA(
        isA<VideoSaveOwnedFileException>().having(
          (e) => e.code,
          'code',
          'object_changed',
        ),
      ),
    );
  });
  test(
    'an owned video fingerprint detects same-length same-time replacement',
    () async {
      final root = await Directory(
        '${Directory.current.path}/.dart_tool',
      ).createTemp('video-owned-file-');
      addTearDown(() => root.delete(recursive: true));
      final file = await File(
        '${root.path}/video.part',
      ).writeAsBytes([1, 2, 3, 4], flush: true);
      final before = await file.lastModified();
      final owned = await VideoSaveOwnedFile.seal(
        staging: root,
        file: file,
        maxBytes: 1024,
        checkCurrent: () {},
      );
      expect(owned.length, 4);
      expect(
        owned.sha256,
        '9f64a747e1b97f131fabb6b447296c9b6f0201e79fb3c5356e6c77e89b6a806a',
      );
      await file.writeAsBytes([4, 3, 2, 1], flush: true);
      await file.setLastModified(before);
      expect(await file.lastModified(), before);
      expect(await file.length(), 4);
      await expectLater(
        owned.verify(),
        throwsA(
          isA<VideoSaveOwnedFileException>().having(
            (e) => e.code,
            'code',
            'object_changed',
          ),
        ),
      );
    },
  );
}
