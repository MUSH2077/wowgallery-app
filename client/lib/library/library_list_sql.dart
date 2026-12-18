part of 'host_database.dart';

// Fixed-width code units preserve String.compareTo, including supplementary
// characters. SQLite's default UTF8 order is different for those characters.
String _librarySortKey(String value) =>
    value.codeUnits.map((v) => v.toRadixString(16).padLeft(4, '0')).join();

extension HostLibraryLists on HostDatabase {
  Future<void> _createLibraryProjection() async {
    await transaction(() async {
      await customStatement('''CREATE TABLE IF NOT EXISTS host_library_list_v1 (
        ref TEXT PRIMARY KEY NOT NULL, instance_id TEXT NOT NULL,
        source_name TEXT NOT NULL, author_key TEXT NOT NULL,
        author_label TEXT NOT NULL, has_author INTEGER NOT NULL,
        title_key TEXT NOT NULL, saved_key TEXT NOT NULL,
        search_text TEXT NOT NULL, starred INTEGER NOT NULL,
        position INTEGER NOT NULL UNIQUE)''');
      await customStatement(
        'CREATE TABLE IF NOT EXISTS host_library_list_state_v1 (id INTEGER PRIMARY KEY CHECK(id = 1), dirty INTEGER NOT NULL)',
      );
      await customStatement(
        'INSERT OR IGNORE INTO host_library_list_state_v1 VALUES (1, 1)',
      );
      for (final event in ['INSERT', 'UPDATE', 'DELETE']) {
        final scope = event == 'DELETE' ? 'OLD' : 'NEW';
        await customStatement(
          '''CREATE TRIGGER IF NOT EXISTS host_library_list_${event.toLowerCase()}_v1
          AFTER $event ON host_documents WHEN $scope.scope = 'library'
          BEGIN UPDATE host_library_list_state_v1 SET dirty = 1 WHERE id = 1; END''',
        );
      }
      for (final (name, columns) in [
        ('newest', 'saved_key DESC, position DESC'),
        ('oldest', 'saved_key ASC, position DESC'),
        ('title', 'title_key ASC, position DESC'),
        ('source', 'instance_id, saved_key DESC, position DESC'),
        ('star', 'starred, saved_key DESC, position DESC'),
      ]) {
        await customStatement(
          'CREATE INDEX IF NOT EXISTS host_library_list_${name}_v1 ON host_library_list_v1 ($columns)',
        );
      }
    });
  }

  Future<void> _replaceLibraryProjection(Map<String, dynamic> state) async {
    await customStatement('DELETE FROM host_library_list_v1');
    final items = state['items'] as List? ?? [];
    for (var offset = 0; offset < items.length; offset += 256) {
      await batch((b) {
        for (var i = offset; i < items.length && i < offset + 256; i++) {
          final work = jsonMap(items[i]);
          final ref = jsonMap(work['ref']);
          final creator = jsonMap(jsonMap(work['snapshot'])['creator']);
          final author = '${creator['lookupKey'] ?? creator['id'] ?? ''}';
          final title = '${work['title'] ?? ''}';
          final name = '${work['creator'] ?? ''}';
          final source = '${work['sourceName'] ?? ''}';
          final tags = List<String>.from(work['tags'] as List? ?? []);
          b.customStatement(
            'INSERT INTO host_library_list_v1 VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
            [
              jsonEncode(ref),
              '${ref['instanceId']}',
              source,
              '${ref['instanceId']}:$author',
              '$name · $source',
              author.isEmpty ? 0 : 1,
              _librarySortKey(title),
              _librarySortKey('${work['savedAt'] ?? ''}'),
              '$title $name ${tags.join(' ')} ${ref['id']}'.toLowerCase(),
              work['starred'] != false ? 1 : 0,
              i,
            ],
          );
        }
      });
    }
    await _markLibraryProjectionCurrent();
  }

  Future<void> _markLibraryProjectionCurrent() => customStatement(
    'UPDATE host_library_list_state_v1 SET dirty = 0 WHERE id = 1',
  );

  Future<void> _ensureLibraryProjection() async {
    if (!_cache.containsKey('library')) {
      final document = await (select(
        hostDocuments,
      )..where((row) => row.scope.equals('library'))).getSingleOrNull();
      if (document != null) {
        _cache['library'] = jsonDecode(document.payload);
        _indexLibraryCache();
      }
    }
    final state = await customSelect(
      'SELECT dirty FROM host_library_list_state_v1 WHERE id = 1',
    ).getSingle();
    if (state.read<int>('dirty') == 0) return;
    await _replaceLibraryProjection(jsonMap(_cache['library']));
  }

  Future<LibraryListPage> libraryPage(
    LibraryListQuery query, {
    LibraryListCursor? after,
    int limit = 60,
  }) {
    if (limit < 1 || limit > 200) {
      throw RangeError.range(limit, 1, 200, 'limit');
    }
    return _commit(
      () => transaction(() async {
        await _ensureLibraryProjection();
        if (after != null &&
            (!identical(after.owner, this) ||
                after.generation != libraryGeneration ||
                after.queryKey != query.key)) {
          throw const StaleLibraryListCursor();
        }
        final conditions = <String>[];
        final values = <Variable>[];
        void condition(String sql, Object value) {
          conditions.add(sql);
          values.add(Variable(value));
        }

        if (query.instanceId != null) {
          condition('p.instance_id = ?', query.instanceId!);
        }
        if (query.sourceId != null) {
          final exists = await customSelect(
            'SELECT 1 FROM host_library_list_v1 WHERE instance_id = ? LIMIT 1',
            variables: [Variable(query.sourceId!)],
          ).get();
          if (exists.isNotEmpty) {
            condition('p.instance_id = ?', query.sourceId!);
          }
        }
        if (query.starred != LibraryStarFilter.ignore) {
          condition(
            'p.starred = ?',
            query.starred == LibraryStarFilter.include ? 1 : 0,
          );
        }
        if (query.author != null) condition('p.author_key = ?', query.author!);
        if (query.text.isNotEmpty) {
          condition('instr(p.search_text, ?) > 0', query.text.toLowerCase());
        }
        final validCategories = (await select(
          hostCategories,
        ).get()).map((v) => v.id).toSet();
        final tree = GroupTree(libraryCategories, libraryCategoryParents);
        final wantsStarredGroup = query.categories.contains(kStarredGroupId);
        if (wantsStarredGroup && query.starred == LibraryStarFilter.ignore) {
          condition('p.starred = ?', 1);
        }
        final rawQueryCategories = query.categories
            .where((id) => !isStarredGroupId(id))
            .toSet();
        final targetsRecycleBin =
            rawQueryCategories.isNotEmpty &&
            rawQueryCategories.any(tree.isInRecycleBinSubtree);
        final recycleIds = tree.recycleBinIds
            .where(validCategories.contains)
            .toList();
        if (!targetsRecycleBin && recycleIds.isNotEmpty) {
          conditions.add(
            'NOT EXISTS (SELECT 1 FROM host_work_categories rc WHERE rc.work_ref = p.ref AND rc.category_id IN (${List.filled(recycleIds.length, '?').join(',')}))',
          );
          values.addAll(recycleIds.map(Variable.new));
        }
        final expanded = tree.expandSelection(rawQueryCategories);
        final categories = expanded
            .where((id) => id.isEmpty || validCategories.contains(id))
            .toList();
        if (categories.isNotEmpty) {
          final parts = <String>[];
          if (categories.remove('')) {
            parts.add(
              'NOT EXISTS (SELECT 1 FROM host_work_categories c WHERE c.work_ref = p.ref)',
            );
          }
          if (categories.isNotEmpty) {
            parts.add(
              'EXISTS (SELECT 1 FROM host_work_categories c WHERE c.work_ref = p.ref AND c.category_id IN (${List.filled(categories.length, '?').join(',')}))',
            );
            values.addAll(categories.map(Variable.new));
          }
          conditions.add('(${parts.join(' OR ')})');
        }
        String where() =>
            conditions.isEmpty ? '' : 'WHERE ${conditions.join(' AND ')}';
        final total = (await customSelect(
          'SELECT COUNT(*) AS n FROM host_library_list_v1 p ${where()}',
          variables: values,
        ).getSingle()).read<int>('n');
        final key = query.sort == LibraryListSort.title
            ? 'title_key'
            : 'saved_key';
        final descending = query.sort == LibraryListSort.newest;
        if (after != null) {
          if (descending) {
            // Both terms descend, allowing SQLite to seek the entire tuple,
            // including a continuation inside a group of equal saved times.
            conditions.add('(p.$key, p.position) < (?, ?)');
            values.addAll([Variable(after.sortKey), Variable(after.position)]);
          } else {
            // The mixed directions retain the original predicate. The outer
            // bound lets the index skip keys preceding this equal-key group.
            conditions.add(
              'p.$key >= ? AND (p.$key > ? OR (p.$key = ? AND p.position < ?))',
            );
            values.addAll([
              Variable(after.sortKey),
              Variable(after.sortKey),
              Variable(after.sortKey),
              Variable(after.position),
            ]);
          }
        }
        final rows = await customSelect(
          '''SELECT w.payload, p.$key AS page_key, p.position
        FROM host_library_list_v1 p JOIN host_works w ON w.ref = p.ref
        ${where()} ORDER BY p.$key ${descending ? 'DESC' : 'ASC'}, p.position DESC LIMIT ?''',
          variables: [...values, Variable(limit + 1)],
        ).get();
        final selected = rows.take(limit).toList();
        final last = selected.lastOrNull;
        return LibraryListPage(
          [
            for (final row in selected)
              jsonMap(jsonDecode(row.read<String>('payload'))),
          ],
          total,
          libraryGeneration,
          rows.length <= limit || last == null
              ? null
              : LibraryListCursor(
                  this,
                  query.key,
                  libraryGeneration,
                  last.read<String>('page_key'),
                  last.read<int>('position'),
                ),
        );
      }),
    );
  }

  Future<LibraryListOptions> libraryListOptions() => _commit(
    () => transaction(() async {
      await _ensureLibraryProjection();
      Future<Map<String, String>> options(
        String key,
        String label, {
        String where = '',
      }) async => {
        for (final row in await customSelect(
          '''SELECT p.$key AS id, p.$label AS label FROM host_library_list_v1 p
        JOIN (SELECT $key, MIN(position) AS oldest, MAX(position) AS newest
          FROM host_library_list_v1 $where GROUP BY $key) g ON p.$key = g.$key AND p.position = g.oldest
        ORDER BY g.newest DESC''',
        ).get())
          row.read<String>('id'): row.read<String>('label'),
      };
      return LibraryListOptions(
        sources: await options('instance_id', 'source_name'),
        authors: await options(
          'author_key',
          'author_label',
          where: 'WHERE has_author = 1',
        ),
        categories: {
          for (final row in await select(hostCategories).get())
            row.id: row.name,
        },
      );
    }),
  );
}
