import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/plugins/creator_library.dart';
import 'package:wowgallery/plugins/mixed_browse_scheme.dart';

void main() {
  test(
    'failed durable save keeps the previous definition and later saves recover',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'mixed-write-failure',
      );
      addTearDown(() => directory.delete(recursive: true));
      var fail = false;
      final library = CreatorLibraryStore(
        directory,
        writeFile: (file, text) async {
          if (fail) throw const FileSystemException('simulated disk failure');
          await file.writeAsString(text);
        },
      );
      final original = MixedBrowseScheme(
        id: 'a',
        name: 'Original',
        members: [],
      );
      await library.saveMixedScheme(original);
      fail = true;
      await expectLater(
        library.saveMixedScheme(original.copy(name: 'Unsaved')),
        throwsA(isA<FileSystemException>()),
      );
      expect(library.mixedSchemes.single.name, 'Original');
      final restarted = CreatorLibraryStore(directory);
      await restarted.load();
      expect(restarted.mixedSchemes.single.name, 'Original');
      fail = false;
      await library.saveMixedScheme(original.copy(name: 'Recovered'));
      expect(library.mixedSchemes.single.name, 'Recovered');
    },
  );
  test(
    'named mixed schemes persist independently and deletion preserves library settings',
    () async {
      final directory = await Directory.systemTemp.createTemp('mixed-schemes');
      addTearDown(() => directory.delete(recursive: true));
      final library = CreatorLibraryStore(directory);
      await library.setScopedSetting('mixed/all', 'sort', 'oldest');
      final member = MixedBrowseMember(
        creatorId: 'host',
        accountId: 'account',
        instanceId: 'source',
        remoteId: '7',
        name: 'Artist',
        streams: ['works'],
      );
      final a = MixedBrowseScheme(
        id: 'a',
        name: 'Landscape',
        members: [member],
        sort: 'oldest',
      );
      await Future.wait([
        library.saveMixedScheme(a),
        library.saveMixedScheme(
          a.copy(id: 'b', name: 'Portrait', sort: 'arrival'),
        ),
      ]);
      final restarted = CreatorLibraryStore(directory);
      await restarted.load();
      expect(restarted.mixedSchemes.map((s) => s.name), [
        'Landscape',
        'Portrait',
      ]);
      expect(restarted.mixedSchemes.first.members.single.streams, ['works']);
      await restarted.deleteMixedScheme('a');
      expect(restarted.mixedSchemes.single.id, 'b');
      expect(restarted.settings['mixed/all'], {'sort': 'oldest'});
      expect(library.mixedSchemes.first.name, 'Landscape');
      expect(
        a.toJson().keys,
        unorderedEquals(['id', 'name', 'members', 'sort', 'mediaRange']),
      );
    },
  );
}
