import 'dart:convert';

enum LibraryListSort { newest, oldest, title }

enum LibraryStarFilter { ignore, include, exclude }

/// A host-library selection, independent of source permissions and protocols.
class LibraryListQuery {
  LibraryListQuery({
    this.instanceId,
    this.sourceId,
    this.author,
    this.text = '',
    this.starred = LibraryStarFilter.ignore,
    this.sort = LibraryListSort.newest,
    Set<String> categories = const {},
  }) : categories = Set.unmodifiable(categories);

  final String? instanceId, sourceId, author;
  final String text;
  final LibraryStarFilter starred;
  final LibraryListSort sort;
  final Set<String> categories;
  String get key => jsonEncode([
    instanceId,
    sourceId,
    author,
    text.toLowerCase(),
    starred.name,
    sort.name,
    categories.toList()..sort(),
  ]);
}

class LibraryListCursor {
  const LibraryListCursor(
    this.owner,
    this.queryKey,
    this.generation,
    this.sortKey,
    this.position,
  );
  final Object owner;
  final String queryKey, sortKey;
  final int generation, position;
}

class StaleLibraryListCursor implements Exception {
  const StaleLibraryListCursor();
}

class LibraryListPage {
  const LibraryListPage(this.records, this.total, this.generation, this.next);
  final List<Map<String, dynamic>> records;
  final int total, generation;
  final LibraryListCursor? next;
}

class LibraryListOptions {
  LibraryListOptions({
    required Map<String, String> sources,
    required Map<String, String> authors,
    required Map<String, String> categories,
  }) : sources = Map.unmodifiable(sources),
       authors = Map.unmodifiable(authors),
       categories = Map.unmodifiable(categories);
  final Map<String, String> sources, authors, categories;
}
