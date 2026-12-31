import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import 'source_operation_policy.dart';

typedef SourceBrowseTarget = ({
  String operation,
  Map<String, dynamic> parameters,
});

String queryAfterSortChange(String query, String? language) {
  if (language != 'q') return query;
  return RegExp(r'(?:[^\s"\\]|\\.|"(?:[^"\\]|\\.)*")+')
      .allMatches(query)
      .map((match) => match.group(0)!)
      .where((token) => !token.startsWith('sort:'))
      .join(' ');
}

String? creatorFilterKey(BrowseControls controls) {
  for (final field in controls.leaves) {
    final key = field['key'];
    if (key is String && field['role'] == 'creator') return key;
  }
  for (final field in controls.leaves) {
    final key = field['key'];
    if (!field.containsKey('role') &&
        (key == 'creatorId' || key == 'hostMid')) {
      return key as String;
    }
  }
  return null;
}

const _reserved = {
  'id',
  'cursor',
  'entry',
  'query',
  'instanceId',
  'destination',
  'section',
  'operation',
};

const _profileCreatorOperations = {
  'creatorFollowing',
  'creatorFans',
  'followingCreators',
  'creatorFollowers',
};

bool isProfileCreatorPage(Map<String, dynamic> page) =>
    page['placement'] == 'profile' ||
    _profileCreatorOperations.contains(page['operation']);

extension SourceBrowsePolicy on SourceDescription {
  Map<String, dynamic>? _entry(String? id) =>
      capabilities.entries.where((e) => e['id'] == id).firstOrNull;

  bool canOpenPage(Object? value) {
    final op = SourceActionBinding.reference(value);
    return op != null &&
        capabilities.supports(op) &&
        !requiresIsolatedExecution(this, op);
  }

  bool canFollowCreator(Map<String, dynamic> creator) {
    final bindings = interactions.where((v) => v.isFollow);
    if (bindings.isEmpty) return capabilities.supports('follow');
    if (bindings.length != 1) return false;
    final v = bindings.single;
    return v.enabled &&
        capabilities.supports(v.operation) &&
        canOpenPage(v.read) &&
        v.appliesTo(creator);
  }

  bool filterTagsLocally(String? entry, String operation) {
    final data = _entry(entry);
    return data?.containsKey('localTagFilter') == true
        ? data!['localTagFilter'] == true
        : operation == 'bookmarkTags';
  }

  /// Entry mappings only copy filter fields accepted by the destination.
  /// The instance, cursor and operation never come from a tag or a label.
  SourceBrowseTarget? _mapTarget(
    Object? raw,
    String value,
    Map<String, dynamic> filters,
  ) {
    final target = jsonMap(raw);
    final entry = target['entry'];
    final key = target['parameter'];
    if (entry is! String || key is! String || _reserved.contains(key)) {
      return null;
    }
    final dest = _entry(entry);
    if (dest == null ||
        !navigation.destinations.any((v) => v.entries.contains(entry))) {
      return null;
    }
    final op = dest['operation'] ?? 'browse';
    if (op is! String || !canOpenPage(op)) return null;
    final controls = capabilities.controls(op, entry);
    final known = controls.leaves.map((v) => v['key']).toSet();
    final inherit = target['inherit'] ?? const [];
    if (inherit is! List ||
        inherit.length > 16 ||
        (!known.contains(key) && key != 'collection')) {
      return null;
    }
    final normalized = controls.normalize({
      for (final name in inherit.whereType<String>())
        if (!_reserved.contains(name) &&
            known.contains(name) &&
            filters.containsKey(name))
          name: filters[name],
      key: value,
    });
    if (key != 'collection' && normalized[key] != value) return null;
    return (
      operation: 'browse',
      parameters: {
        'entry': entry,
        for (final name in inherit.whereType<String>())
          if (!_reserved.contains(name) &&
              known.contains(name) &&
              normalized[name] != null)
            name: normalized[name],
        key: value,
      },
    );
  }

  SourceBrowseTarget? tagDestination(
    String name, {
    String? entry,
    String? operation,
    Map<String, dynamic> filters = const {},
  }) {
    if (name.trim().isEmpty || name.length > 4096) return null;
    final data = _entry(entry);
    if (data?.containsKey('tagTarget') == true) {
      return _mapTarget(data!['tagTarget'], name, filters);
    }
    if (operation == 'bookmarkTags') {
      return _mapTarget(
        const {
          'entry': 'favorites',
          'parameter': 'tag',
          'inherit': ['restrict'],
        },
        name,
        {'restrict': 'public', ...filters},
      );
    }
    final target = search.target('works');
    if (target == null || !canOpenPage('search')) return null;
    return (
      operation: 'search',
      parameters: {
        ...target.parameters,
        if (target.entry != null || search.defaultEntry != null)
          'entry': target.entry ?? search.defaultEntry,
        'query': name,
      },
    );
  }

  SourceBrowseTarget? collectionDestination(
    Map<String, dynamic> item, {
    String? entry,
    Map<String, dynamic> filters = const {},
  }) {
    final id = '${item['id'] ?? ''}';
    if (id.isEmpty) return null;
    final data = _entry(entry);
    if (data?.containsKey('collectionTarget') == true) {
      return _mapTarget(data!['collectionTarget'], id, filters);
    }
    final op = item['operation'];
    if (op != null && op != '') {
      if (op is! String || !canOpenPage(op)) return null;
      final params = jsonMap(item['parameters']);
      if (params.keys.any(
        const {'cursor', 'instanceId', 'operation'}.contains,
      )) {
        return null;
      }
      return (
        operation: op,
        parameters: params.isNotEmpty ? params : {'id': item['id']},
      );
    }
    if (!canOpenPage('browse')) return null;
    return (
      operation: 'browse',
      parameters: {'entry': entry, 'collection': item['id']},
    );
  }

  List<CreatorWorkStream> get creatorStreams => creatorIntegration.streams
      .where(
        (v) =>
            canOpenPage(v.operation) &&
            !v.parameters.keys.any(_reserved.contains),
      )
      .toList();

  List<Map<String, dynamic>> creatorPages(
    Map<String, dynamic> creator, {
    required String works,
    required String bookmarks,
  }) {
    final pages = [
      for (final p in jsonMaps(creator['pages']))
        if (!isProfileCreatorPage(p) &&
            p['enabled'] != false &&
            canOpenPage(p['operation']))
          {...p},
    ];
    bool missing(String op) =>
        !pages.any((p) => p['operation'] == op) &&
        !jsonMaps(
          creator['pages'],
        ).any((p) => p['operation'] == op && p['enabled'] == false);
    if (canOpenPage('creatorWorks') && missing('creatorWorks')) {
      pages.insert(0, {'operation': 'creatorWorks', 'label': works});
    }
    for (final stream in creatorStreams) {
      if (stream.operation != 'creatorWorks' && missing(stream.operation)) {
        final group = creatorStreams.where(
          (v) => v.operation == stream.operation,
        );
        pages.add({
          'operation': stream.operation,
          'label': stream.label,
          if (group.length == 1)
            'parameters': stream.parameters
          else
            'variants': [
              for (final v in group)
                {'label': v.label, 'parameters': v.parameters},
            ],
        });
      }
    }
    if (canOpenPage('creatorBookmarks') && missing('creatorBookmarks')) {
      pages.add({'operation': 'creatorBookmarks', 'label': bookmarks});
    }
    for (final page in pages.where(
      (p) =>
          p['operation'] == 'creatorWorks' && jsonMaps(p['variants']).isEmpty,
    )) {
      final type = capabilities
          .controls('creatorWorks', null)
          .leaves
          .where((f) => f['key'] == 'type')
          .firstOrNull;
      if (type != null) {
        page['variants'] = [
          for (final option in jsonMaps(type['options']))
            {
              'label': option['label'],
              'parameters': {'type': option['value']},
            },
        ];
      } else {
        final variants = creatorStreams.where(
          (v) => v.operation == 'creatorWorks' && v.parameters.isNotEmpty,
        );
        if (variants.isNotEmpty) {
          page['variants'] = [
            for (final v in variants)
              {'label': v.label, 'parameters': v.parameters},
          ];
        }
      }
    }
    return pages;
  }

  bool isWorkPage(String operation, Map<String, dynamic> parameters) {
    if (operation == visibility['operation'] || !canOpenPage(operation)) {
      return false;
    }
    final entry = parameters['entry'];
    final spec = capabilities.browseSpecs.where(
      (v) =>
          (v['operation'] ?? 'browse') == operation &&
          (v['entry'] == null || v['entry'] == entry) &&
          v.containsKey('resultKind'),
    );
    final kind =
        (entry is String ? (_entry(entry)?['resultKind']) : null) ??
        spec.where((v) => v['entry'] == entry).firstOrNull?['resultKind'] ??
        spec.firstOrNull?['resultKind'];
    if (kind != null) return kind == 'works';
    return const {
          'browse',
          'search',
          'creatorWorks',
          'poolWorks',
          'favoriteGroupWorks',
          'related',
          'creatorBookmarks',
          'creatorVideos',
        }.contains(operation) ||
        creatorStreams.any((v) => v.operation == operation);
  }
}
