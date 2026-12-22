import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wowgallery/plugins/reader_progress.dart';
import 'package:wowgallery/plugins/gallery_state.dart';
import 'package:wowgallery/plugins/source_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'recent positions expose only the selected current account references',
    () async {
      SharedPreferences.setMockInitialValues({});
      final progress = ReaderProgressStore(
        await SharedPreferences.getInstance(),
      );
      await progress.save(
        'one',
        'old',
        'private',
        const ReaderPosition('a', 1, .2),
      );
      await progress.save(
        'one',
        'new',
        'current',
        const ReaderPosition('b', 2, .3),
      );
      await progress.save(
        'two',
        'new',
        'other',
        const ReaderPosition('c', 0, .1),
      );
      expect(progress.recent({'one': 'new'}).map((r) => r.work), ['current']);
      await progress.clear(instance: 'one');
      expect(progress.recent({'one': 'new'}), isEmpty);
    },
  );
  test(
    'retired archive and directory positions are preserved outside image retention',
    () async {
      final retired = [
        {
          'instance': 'one',
          'account': 'A',
          'work': 'comic',
          'asset': 'archive:book:1.png',
          'index': 1,
          'fraction': .2,
          'savedAt': 1,
        },
        {
          'instance': 'one',
          'account': 'A',
          'work': 'directory:folder',
          'asset': 'photo',
          'index': 9,
          'fraction': .7,
          'savedAt': 2,
        },
      ];
      SharedPreferences.setMockInitialValues({
        ReaderProgressStore.key: jsonEncode(retired),
      });
      final prefs = await SharedPreferences.getInstance();
      final progress = ReaderProgressStore(prefs);
      await progress.prune();
      await progress.save(
        'one',
        'A',
        'image',
        const ReaderPosition('photo', 0, .3),
      );
      expect(progress.count(), 1);
      expect(progress.read('one', 'A', 'comic'), isNull);
      expect(progress.read('one', 'A', 'directory:folder'), isNull);
      final rows =
          jsonDecode(prefs.getString(ReaderProgressStore.key)!) as List;
      expect(rows.where((r) => r['work'] != 'image'), retired);
    },
  );
  test(
    'image progress leaves withdrawn reader records dormant and unchanged',
    () async {
      const anchors = '[{"instance":"one","kind":"novel","savedAt":1}]';
      const modes = '{"one/book":"comic"}';
      SharedPreferences.setMockInitialValues({
        'wowgallery_reading_anchors_v1': anchors,
        'wowgallery_work_reader_modes_v1': modes,
      });
      final prefs = await SharedPreferences.getInstance();
      final progress = ReaderProgressStore(prefs);
      await progress.prune();
      await progress.save(
        'one',
        'account',
        'book',
        const ReaderPosition('page', 2, .4),
      );
      expect(progress.read('one', 'account', 'book')!.index, 2);
      expect(progress.count(), 1);
      expect(prefs.getString('wowgallery_reading_anchors_v1'), anchors);
      expect(prefs.getString('wowgallery_work_reader_modes_v1'), modes);
    },
  );
  test(
    'progress resolves stable assets, isolates account/instance and honors history',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final progress = ReaderProgressStore(prefs);
      await progress.save(
        'one',
        'A',
        'work',
        const ReaderPosition('asset', 2, .4),
      );
      expect(progress.read('one', 'B', 'work'), null);
      expect(progress.read('two', 'A', 'work'), null);
      final saved = progress.read('one', 'A', 'work')!;
      expect(
        saved.resolve([
          {'id': 'asset'},
          {'id': 'other'},
        ]),
        0,
      );
      expect(
        saved.resolve([
          {'id': 'other'},
        ]),
        0,
      );
      expect(saved.fraction, .4);
      await progress.save(
        'one',
        'A',
        'work',
        const ReaderPosition('other', 0, 0),
        recordHistory: false,
      );
      expect(progress.read('one', 'A', 'work')!.assetId, 'asset');
      final epoch = progress.epoch('one', 'work');
      await progress.clear(instance: 'one', works: {'work'});
      await progress.save('one', 'A', 'work', saved, expectedEpoch: epoch);
      expect(progress.read('one', 'A', 'work'), null);
    },
  );
  test('restart pruning enforces 30 days and 500 positions', () async {
    final now = DateTime.now().millisecondsSinceEpoch;
    SharedPreferences.setMockInitialValues({
      ReaderProgressStore.key: jsonEncode([
        for (var i = 0; i < 505; i++)
          {
            'instance': 'one',
            'account': 'A',
            'work': '$i',
            'asset': 'a',
            'index': 0,
            'fraction': .3,
            'savedAt': now - i,
          },
        {
          'instance': 'one',
          'account': 'A',
          'work': 'expired',
          'asset': 'a',
          'index': 0,
          'fraction': .3,
          'savedAt': now - const Duration(days: 31).inMilliseconds,
        },
      ]),
    });
    final prefs = await SharedPreferences.getInstance();
    final progress = ReaderProgressStore(prefs);
    await progress.prune();
    expect(progress.count(), 500);
    expect(progress.read('one', 'A', 'expired'), null);
    expect(
      (jsonDecode(prefs.getString(ReaderProgressStore.key)!) as List).length,
      500,
    );
  });
  test(
    'history deletion clears matching reading progress without touching another instance',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final progress = ReaderProgressStore(prefs);
      final state = GalleryState(
        SourceStore(
          prefs,
          SourceSecrets(
            read: (_) async => null,
            write: (_, __) async {},
            delete: (_) async {},
          ),
        ),
      );
      await state.updateLocal(
        'one',
        (v) => {
          ...v,
          'history': [
            {'id': 'work'},
          ],
        },
      );
      await progress.save(
        'one',
        'A',
        'work',
        const ReaderPosition('asset', 2, .2),
      );
      await progress.save(
        'two',
        'A',
        'work',
        const ReaderPosition('asset', 2, .2),
      );
      await state.updateLocal('one', (v) => {...v, 'history': []});
      expect(progress.read('one', 'A', 'work'), null);
      expect(progress.read('two', 'A', 'work'), isNotNull);
      expect(state.exportDisplay().toString(), isNot(contains('asset')));
    },
  );
}
