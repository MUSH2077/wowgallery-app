import 'package:drift/drift.dart';
import 'host_database.dart';

enum LibraryMetric {
  creators,
  accounts,
  works,
  media,
  starred,
  categories,
  downloads,
  history,
}

class LibraryStatistics {
  LibraryStatistics(
    Map<LibraryMetric, int> totals,
    Map<String, Map<LibraryMetric, int>> byInstance,
    Map<String, int> downloadStates, {
    Map<String, ({String name, int works})> categoryWorks = const {},
  }) : totals = Map.unmodifiable(totals),
       byInstance = Map.unmodifiable({
         for (final e in byInstance.entries)
           e.key: Map<LibraryMetric, int>.unmodifiable(e.value),
       }),
       downloadStates = Map.unmodifiable(downloadStates),
       categoryWorks = Map.unmodifiable(categoryWorks);
  final Map<LibraryMetric, int> totals;
  final Map<String, Map<LibraryMetric, int>> byInstance;
  final Map<String, int> downloadStates;
  final Map<String, ({String name, int works})> categoryWorks;
}

class PersonalHistorySummary {
  const PersonalHistorySummary(this.works, this.dates, this.recent);
  final int works;
  final Map<String, int> dates;
  final List<({String instance, String work, String title, String visitedAt})>
  recent;
}

extension HostLibraryStatistics on HostDatabase {
  Future<List<({String instance, String uri})>>
  libraryDownloadFiles() async => List.unmodifiable([
    for (final row in await customSelect(
      "SELECT instance_id, json_extract(payload,'\$.localUri') uri FROM host_downloads WHERE json_extract(payload,'\$.status')='completed' AND json_type(payload,'\$.localUri')='text'",
    ).get())
      (instance: row.read<String>('instance_id'), uri: row.read<String>('uri')),
  ]);
  Future<List<({String instance, String token})>>
  libraryCoverReferences() async => List.unmodifiable(
    (await customSelect(
          "SELECT instance_id, json_extract(payload,'\$.cover') token FROM host_works WHERE json_type(payload,'\$.cover')='text'",
        ).get())
        .map(
          (row) => (
            instance: row.read<String>('instance_id'),
            token: row.read<String>('token'),
          ),
        )
        .where((row) => RegExp(r'^[a-f0-9]{64}\.thumb$').hasMatch(row.token)),
  );
  Future<LibraryStatistics> libraryStatistics() => transaction(() async {
    final totals = <LibraryMetric, int>{};
    final byInstance = <String, Map<LibraryMetric, int>>{};
    Future<void> measure(
      LibraryMetric metric,
      String total,
      String grouped,
    ) async {
      totals[metric] = (await customSelect(total).getSingle()).read<int>('n');
      for (final row in await customSelect(grouped).get()) {
        (byInstance[row.read<String>('instance')] ??= {})[metric] = row
            .read<int>('n');
      }
    }

    await measure(
      LibraryMetric.creators,
      'SELECT count(*) n FROM host_creators',
      'SELECT a.instance_id instance, count(DISTINCT ca.creator_id) n FROM host_accounts a JOIN host_creator_accounts ca ON ca.account_id=a.id GROUP BY a.instance_id',
    );
    await measure(
      LibraryMetric.accounts,
      'SELECT count(*) n FROM host_accounts',
      'SELECT instance_id instance, count(*) n FROM host_accounts GROUP BY instance_id',
    );
    await measure(
      LibraryMetric.works,
      'SELECT count(*) n FROM host_works',
      'SELECT instance_id instance, count(*) n FROM host_works GROUP BY instance_id',
    );
    await measure(
      LibraryMetric.media,
      'SELECT count(*) n FROM host_media',
      'SELECT w.instance_id instance, count(*) n FROM host_media m JOIN host_works w ON w.ref=m.work_ref GROUP BY w.instance_id',
    );
    await measure(
      LibraryMetric.starred,
      'SELECT count(*) n FROM host_works WHERE starred=1',
      'SELECT instance_id instance, count(*) n FROM host_works WHERE starred=1 GROUP BY instance_id',
    );
    await measure(
      LibraryMetric.categories,
      'SELECT count(*) n FROM host_categories',
      'SELECT w.instance_id instance, count(DISTINCT c.category_id) n FROM host_work_categories c JOIN host_works w ON w.ref=c.work_ref GROUP BY w.instance_id',
    );
    await measure(
      LibraryMetric.downloads,
      'SELECT count(*) n FROM host_downloads',
      'SELECT instance_id instance, count(*) n FROM host_downloads GROUP BY instance_id',
    );
    await measure(
      LibraryMetric.history,
      "SELECT count(*) n FROM host_history WHERE scope LIKE 'history:browse:%'",
      "SELECT substr(scope,16) instance, count(*) n FROM host_history WHERE scope LIKE 'history:browse:%' GROUP BY scope",
    );
    final states = <String, int>{};
    for (final row in await customSelect(
      "SELECT json_extract(payload,'\$.status') status, count(*) n FROM host_downloads GROUP BY status",
    ).get()) {
      final raw = row.readNullable<String>('status');
      final status =
          const {
            'queued',
            'running',
            'paused',
            'completed',
            'failed',
            'cancelled',
          }.contains(raw)
          ? raw!
          : 'other';
      states[status] = (states[status] ?? 0) + row.read<int>('n');
    }
    final categories = <String, ({String name, int works})>{};
    for (final row in await customSelect(
      'SELECT c.id, c.name, count(DISTINCT wc.work_ref) n FROM host_categories c LEFT JOIN host_work_categories wc ON wc.category_id=c.id GROUP BY c.id, c.name ORDER BY n DESC, c.name',
    ).get()) {
      categories[row.read<String>('id')] = (
        name: row.read<String>('name'),
        works: row.read<int>('n'),
      );
    }
    return LibraryStatistics(
      totals,
      byInstance,
      states,
      categoryWorks: categories,
    );
  });

  /// Last visits from retained history, not lifetime events or dwell time.
  Future<PersonalHistorySummary> personalHistory(
    Set<String> availableInstances,
  ) async {
    if (availableInstances.isEmpty) {
      return const PersonalHistorySummary(0, {}, []);
    }
    final scopes = availableInstances
        .map((id) => 'history:browse:$id')
        .toList();
    final where = 'scope IN (${List.filled(scopes.length, '?').join(',')})';
    final variables = scopes.map(Variable<String>.new).toList();
    final count = (await customSelect(
      'SELECT count(*) n FROM host_history WHERE $where',
      variables: variables,
    ).getSingle()).read<int>('n');
    final dates = <String, int>{};
    for (final row in await customSelect(
      "SELECT json_extract(payload,'\$.visitedAt') visited, count(*) n FROM host_history WHERE $where GROUP BY visited",
      variables: variables,
    ).get()) {
      // Use the same local calendar as the Dart UI. Some host SQLite builds
      // return NULL for their optional localtime modifier.
      final local = DateTime.tryParse(
        row.readNullable<String>('visited') ?? '',
      )?.toLocal();
      if (local == null) continue;
      final day =
          '${local.year.toString().padLeft(4, '0')}-${local.month.toString().padLeft(2, '0')}-${local.day.toString().padLeft(2, '0')}';
      dates[day] = (dates[day] ?? 0) + row.read<int>('n');
    }
    final rows = await customSelect(
      "SELECT substr(scope,16) instance, id, json_extract(payload,'\$.title') title, json_extract(payload,'\$.visitedAt') visited FROM host_history WHERE $where ORDER BY visited DESC LIMIT 20",
      variables: variables,
    ).get();
    return PersonalHistorySummary(
      count,
      Map.unmodifiable(
        Map.fromEntries(
          dates.entries.toList()..sort((a, b) => b.key.compareTo(a.key)),
        ),
      ),
      List.unmodifiable(
        rows.map(
          (row) => (
            instance: row.read<String>('instance'),
            work: row.read<String>('id'),
            title: row.readNullable<String>('title') ?? '',
            visitedAt: row.readNullable<String>('visited') ?? '',
          ),
        ),
      ),
    );
  }
}
