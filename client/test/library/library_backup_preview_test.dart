import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/library/host_database.dart';
import 'package:wowgallery/library/library_backup.dart';

void main() {
  late HostDatabase db;
  late LibraryBackup backup;
  Map<String, dynamic> incoming({
    List<Map<String, dynamic>> creators = const [],
    List<Map<String, dynamic>> works = const [],
  }) => {
    'format': LibraryBackup.format,
    'version': 1,
    'creators': creators,
    'library': {
      'items': works,
      'categories': {'new': 'New category'},
    },
  };
  setUp(() async {
    db = HostDatabase(NativeDatabase.memory());
    await db.load();
    await db.writeAll({
      'creators': {
        'items': [
          {
            'id': 'author',
            'name': 'Local name',
            'accounts': [
              {
                'id': 'account',
                'instanceId': 'fixture.one',
                'creatorId': 'original',
              },
            ],
          },
        ],
        'settings': {},
      },
      'library': {
        'items': [
          {
            'ref': {'instanceId': 'fixture.one', 'id': 'old'},
            'title': 'Local title',
            'sourceName': 'Known former source',
            'starred': false,
            'categoryIds': ['old'],
            'snapshot': {'id': 'old', 'assets': []},
          },
        ],
        'categories': {'old': 'Old category'},
      },
    });
    backup = LibraryBackup(db);
  });
  tearDown(() => db.close());

  test(
    'missing references retain known local names and history-only sources',
    () async {
      final value =
          incoming(
              creators: [
                {
                  'id': 'new-author',
                  'name': 'Author',
                  'accounts': [
                    {
                      'id': 'new-account',
                      'instanceId': 'fixture.one',
                      'creatorId': 'new',
                    },
                  ],
                },
              ],
            )
            ..['history'] = {
              'history:browse:history.only': <Object>[],
              'history:search:host': ['private host query'],
            };
      final preview = await backup.preview(value, {});
      expect(preview.missingSources, {'fixture.one', 'history.only'});
      expect(preview.sourceIds, {'fixture.one', 'history.only'});
      final row = preview.details(BackupPreviewSection.missingSources).first;
      expect(row.title, 'Known former source');
      expect(row.reference, 'fixture.one');
    },
  );

  test(
    'blocking account identities are explained before any restore writes',
    () async {
      final value = incoming(
        creators: [
          {
            'id': 'author',
            'name': 'Imported name',
            'accounts': [
              {
                'id': 'account',
                'instanceId': 'fixture.two',
                'creatorId': 'different',
              },
            ],
          },
        ],
      );
      final before = await db.snapshot();
      final preview = await backup.preview(value, {
        'fixture.one',
        'fixture.two',
      });
      expect(preview.blockingConflicts.single.accountId, 'account');
      expect(preview.blockingConflicts.single.creatorName, 'Local name');
      expect(await db.snapshot(), before);
      await expectLater(backup.restore(value), throwsFormatException);
      expect(await db.snapshot(), before);
    },
  );

  test(
    'approved preview rejects changed metadata and permits a new confirmation',
    () async {
      final value = incoming();
      final preview = await backup.preview(value, {'fixture.one'});
      final library = Map<String, dynamic>.from(db.read('library') as Map);
      library['categories'] = {'old': 'Renamed locally'};
      await db.write('library', library);
      final changed = await db.snapshot();
      await expectLater(
        backup.restore(preview.value, expectedFingerprint: preview.fingerprint),
        throwsA(isA<LibraryBackupPreviewChanged>()),
      );
      expect(await db.snapshot(), changed);
      final refreshed = await backup.preview(value, {'fixture.one'});
      await backup.restore(
        refreshed.value,
        expectedFingerprint: refreshed.fingerprint,
      );
      expect(db.read('library')['categories']['old'], 'Renamed locally');
    },
  );

  test(
    'paged work details use the actual merged stars categories and names',
    () async {
      final value = incoming(
        works: [
          {
            'ref': {'instanceId': 'fixture.one', 'id': 'old'},
            'title': 'Imported title',
            'starred': true,
            'categoryIds': ['new'],
            'snapshot': {'id': 'old', 'assets': []},
          },
          for (var i = 0; i < 75; i++)
            {
              'ref': {'instanceId': 'missing.site', 'id': '$i'},
              'title': 'New $i',
              'starred': false,
              'categoryIds': [],
              'snapshot': {'id': '$i', 'assets': []},
            },
        ],
      );
      final preview = await backup.preview(value, {'fixture.one'});
      final overlap = preview
          .details(BackupPreviewSection.existingWorks)
          .single;
      expect(overlap.title, 'Local title');
      expect(overlap.starred, isTrue);
      expect(overlap.categoryNames, ['Old category', 'New category']);
      expect(preview.count(BackupPreviewSection.newWorks), 75);
      expect(
        preview
            .details(BackupPreviewSection.newWorks, offset: 20, limit: 20)
            .map((row) => row.title),
        [for (var i = 20; i < 40; i++) 'New $i'],
      );
      await backup.restore(
        preview.value,
        expectedFingerprint: preview.fingerprint,
      );
      final result = (db.read('library')['items'] as List).first;
      expect(result['title'], overlap.title);
      expect(result['starred'], overlap.starred);
      expect(result['categoryIds'], ['old', 'new']);
    },
  );

  test(
    'shared identities are distinct from blocking ID contradictions',
    () async {
      final value = incoming(
        creators: [
          {
            'id': 'another',
            'name': 'Another author',
            'accounts': [
              {
                'id': 'another-account',
                'instanceId': 'fixture.one',
                'creatorId': 'original',
              },
            ],
          },
        ],
      );
      final preview = await backup.preview(value, {'fixture.one'});
      expect(preview.blockingConflicts, isEmpty);
      expect(
        preview.details(BackupPreviewSection.accounts).single.disposition,
        BackupAccountDisposition.conflict,
      );
      await backup.restore(
        preview.value,
        expectedFingerprint: preview.fingerprint,
      );
      final result = (db.read('creators')['items'] as List).last;
      expect(result['accounts'].single['status'], 'conflict');
      final repeated = await backup.preview(value, {'fixture.one'});
      expect(repeated.blockingConflicts, isEmpty);
    },
  );

  test(
    'input mutation and source changes invalidate approval without writes',
    () async {
      final preview = await backup.preview(incoming(), {'fixture.one'});
      final before = await db.snapshot();
      await expectLater(
        backup.restore(
          preview.value,
          expectedFingerprint: preview.fingerprint,
          isPreviewCurrent: () => false,
        ),
        throwsA(isA<LibraryBackupPreviewChanged>()),
      );
      expect(await db.snapshot(), before);
      preview.value['library']['categories']['changed'] =
          'Changed after review';
      await expectLater(
        backup.restore(preview.value, expectedFingerprint: preview.fingerprint),
        throwsA(isA<LibraryBackupPreviewChanged>()),
      );
      expect(await db.snapshot(), before);
    },
  );

  test(
    'only included history invalidates preview, unrelated downloads do not',
    () async {
      final value = incoming()
        ..['history'] = {
          'history:search:host': ['private query'],
        };
      final preview = await backup.preview(value, {'fixture.one'});
      expect(preview.details(BackupPreviewSection.history).single.count, 1);
      expect(
        preview.details(BackupPreviewSection.history).single.title,
        isNot(contains('private query')),
      );
      await db.write('downloads', {'items': []});
      await backup.restore(
        preview.value,
        expectedFingerprint: preview.fingerprint,
      );
      final refreshed = await backup.preview(value, {'fixture.one'});
      await db.write('history:search:host', ['a different private query']);
      final changed = await db.snapshot();
      await expectLater(
        backup.restore(
          refreshed.value,
          expectedFingerprint: refreshed.fingerprint,
        ),
        throwsA(isA<LibraryBackupPreviewChanged>()),
      );
      expect(await db.snapshot(), changed);
    },
  );
}
