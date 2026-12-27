import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/core/host_strings.dart';
import 'package:wowgallery/features/source_host/library_backup_preview.dart';
import 'package:wowgallery/library/host_database.dart';
import 'package:wowgallery/library/library_backup.dart';

void main({Future<void> Function(WidgetTester, String)? capture}) {
  for (final language in ['en', 'zh']) {
    testWidgets(
      'backup details are paged, readable and cancel without writes ($language)',
      (tester) async {
        HostStrings.locale = Locale(language);
        addTearDown(() => HostStrings.locale = const Locale('zh'));
        tester.view.physicalSize = const Size(320, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final db = HostDatabase(NativeDatabase.memory());
        addTearDown(db.close);
        late LibraryBackupPreview preview;
        await tester.runAsync(() async {
          await db.load();
          preview = await LibraryBackup(db).preview({
            'format': LibraryBackup.format,
            'version': 1,
            'creators': [],
            'library': {
              'categories': {},
              'items': [
                for (var i = 0; i < 75; i++)
                  {
                    'ref': {'instanceId': 'missing.site', 'id': '$i'},
                    'title': 'Work $i',
                    'sourceName': 'Known missing source',
                    'starred': true,
                    'categoryIds': [],
                    'snapshot': {'id': '$i', 'assets': []},
                  },
              ],
            },
          }, {});
        });
        final before = await tester.runAsync(db.snapshot);
        bool? result;
        await tester.pumpWidget(
          MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(2)),
              child: child!,
            ),
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () async {
                    result = await showLibraryBackupPreview(
                      context: context,
                      preview: preview,
                    );
                  },
                  child: const Text('Open preview'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open preview'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('backup-row-newWorks-0')),
          findsNothing,
        );
        final header = find.text('${ht('hBackupSection_newWorks')} (75)');
        await tester.ensureVisible(header);
        await tester.tap(header);
        await tester.pumpAndSettle();
        final next = find.byKey(const ValueKey('backup-next-newWorks'));
        await tester.ensureVisible(next);
        await tester.tap(next);
        await tester.pumpAndSettle();
        final row = find.byKey(const ValueKey('backup-row-newWorks-20'));
        await tester.ensureVisible(row);
        await tester.tap(row);
        await tester.pumpAndSettle();
        expect(find.text('Work 20'), findsWidgets);
        expect(
          tester.widget<SelectableText>(find.byType(SelectableText)).data,
          contains('missing.site / 20'),
        );
        await capture?.call(tester, 'backup_preview_${language}_work_details');
        await tester.tap(find.text(ht('hClose222')));
        await tester.pumpAndSettle();
        await tester.tap(find.text(ht('hCancel393')));
        await tester.pumpAndSettle();
        expect(result, isFalse);
        expect(await tester.runAsync(db.snapshot), before);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'blocked ID conflict disables merge and exposes both identities',
    (tester) async {
      final preview = LibraryBackupPreview(
        {},
        0,
        0,
        0,
        0,
        0,
        {},
        blockingConflicts: const [
          BackupAccountConflict(
            'author',
            'Author name',
            'same-id',
            'one / 123',
            'two / 456',
          ),
        ],
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showLibraryBackupPreview(
                  context: context,
                  preview: preview,
                ),
                child: const Text('Preview'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Preview'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('backup-confirm-merge')),
            )
            .onPressed,
        isNull,
      );
      final header = find.text('${ht('hBackupSection_blockedAccounts')} (1)');
      await tester.ensureVisible(header);
      await tester.tap(header);
      await tester.pumpAndSettle();
      final row = find.byKey(const ValueKey('backup-row-blockedAccounts-0'));
      await tester.ensureVisible(row);
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(find.textContaining('one / 123'), findsOneWidget);
      expect(find.textContaining('two / 456'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
