import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/library/creator_update_store.dart';
import 'package:wowgallery/library/host_database.dart';

void main() {
  late HostDatabase db;
  late CreatorUpdateStore store;
  const target = UpdateTarget(
    instance: 'site',
    scope: 'account',
    creator: 'author',
    binding: 'binding',
    stream: 'stream',
    kind: 'published',
  );
  final clock = DateTime.utc(2026, 12, 15);
  SourcePage page(String ids, {bool more = false}) =>
      SourcePage.fromJson('site', {
        'items': [
          for (final id in ids.split(''))
            {
              'id': id,
              'postedAt': '2026-12-15T10:00:00Z',
              'title': id,
              'headers': {'cookie': 'never'},
              'assets': [],
            },
        ],
        if (more) 'cursor': 'next',
      });
  setUp(() async {
    db = HostDatabase(NativeDatabase.memory());
    store = CreatorUpdateStore(db);
    await store.initialize();
  });
  tearDown(() => db.close());
  Future<int> accept(
    String ids, {
    UpdateTarget item = target,
    int version = 0,
    bool more = false,
    bool Function()? current,
  }) => store.accept(
    [item],
    page(ids, more: more),
    version: version,
    now: clock,
    batch: 42,
    background: true,
    visible: (_) => true,
    current: current ?? () => true,
  );

  test(
    'first head is quiet, distinct IDs with equal timestamps survive and retry is idempotent',
    () async {
      await store.setRules([target], {target.rule}, () => true);
      expect(await accept('CBA'), 0);
      expect(await accept('EDCB', version: 1), 2);
      expect(await accept('EDCB', version: 1), 0);
      expect((await store.messages()).length, 2);
      expect((await store.pending()).length, 2);
      expect(
        (await store.messages()).first.work.data.containsKey('headers'),
        isFalse,
      );
      expect(await accept('AEDCB', version: 2), 0);
      final through = (await store.messages()).first.sequence;
      expect(await accept('FAED', version: 3), 1);
      await store.read(through: through);
      expect(
        (await store.messages()).where((w) => w.unread).single.work.id,
        'F',
      );
      expect((await store.pending()).length, 1);
    },
  );

  test(
    'empty success establishes a baseline, empty cursor page and stale work do not',
    () async {
      expect(await accept('', more: true), 0);
      expect(await store.head(target), isNull);
      expect(await accept(''), 0);
      expect(await accept('D', version: 1, current: () => false), 0);
      expect((await store.head(target))!.version, 1);
      expect(await accept('D', version: 1), 1);
      expect(await accept('YX', version: 2, more: true), 0);
      expect((await store.head(target))!.ids, ['D']);
      expect((await store.head(target))!.gap, isTrue);
    },
  );

  test(
    'same work from two types counts once, losing one owner preserves the other',
    () async {
      const second = UpdateTarget(
        instance: 'site',
        scope: 'account',
        creator: 'second',
        binding: 'binding2',
        stream: 'stream2',
        kind: 'unknown',
      );
      await accept('BA');
      await accept('BA', item: second);
      await accept('CBA', version: 1);
      await accept('CBA', version: 1, item: second);
      expect(await store.messages(), hasLength(1));
      await store.pruneBindings({second.owner});
      expect((await store.messages()).single.creator, 'second');
      await store.pruneBindings({});
      expect(await store.messages(), isEmpty);
    },
  );

  test('disabling the last alert removes pending delivery only', () async {
    await store.setRules([target], {target.rule}, () => true);
    await accept('AB');
    await accept('DAB', version: 1);
    await store.setRules([target], {}, () => true);
    expect(await store.pending(), isEmpty);
    expect((await store.messages()).single.unread, isTrue);
  });
}
