part of 'source_plugin_sdk.dart';

/// Bounded metadata predicates, never executable plugin expressions.
class SourceVisibility {
  SourceVisibility.fromJson(Map<String, dynamic> data) {
    final rows = jsonMaps(data['predicates']);
    var nodes = 0;
    void validate(Map<String, dynamic> rule, int depth) {
      if (depth > 4 || ++nodes > 15000) throw const FormatException('过滤规则过大');
      final op = rule['op'];
      if (const {'all', 'any', 'not'}.contains(op)) {
        final items = jsonMaps(rule['items']);
        if (items.isEmpty || (op == 'not' && items.length != 1))
          throw const FormatException('过滤组合无效');
        for (final item in items) {
          validate(item, depth + 1);
        }
      } else if (op == 'tag') {
        if (rule['value'] is! String || '${rule['value']}'.length > 256)
          throw const FormatException('标签条件无效');
      } else if (!const {'eq', 'lt', 'contains'}.contains(op) ||
          !const {
            'rating',
            'score',
            'uploaderId',
            'status',
          }.contains(rule['field']) ||
          !(rule['value'] is String || rule['value'] is num)) {
        throw const FormatException('过滤字段或运算无效');
      }
    }

    for (final row in rows) {
      validate(row, 0);
    }
    predicates = rows;
    unsupported = (data['unsupported'] as List? ?? [])
        .map((v) => '$v')
        .toList();
  }
  late final List<Map<String, dynamic>> predicates;
  late final List<String> unsupported;
  bool hides(SourceWork work) {
    final extensions = jsonMap(work.data['extensions']);
    Object? field(String key) => switch (key) {
      'rating' => work.data['rating'],
      'score' => jsonMap(work.data['stats'])['score'],
      'uploaderId' => extensions['uploaderId'],
      'status' => extensions['status'],
      _ => null,
    };
    bool? matches(Map<String, dynamic> r) {
      final children = jsonMaps(r['items']);
      switch (r['op']) {
        case 'all':
          final states = children.map(matches).toList();
          return states.contains(false)
              ? false
              : states.contains(null)
              ? null
              : true;
        case 'any':
          final states = children.map(matches).toList();
          return states.contains(true)
              ? true
              : states.contains(null)
              ? null
              : false;
        case 'not':
          final state = matches(children.single);
          return state == null ? null : !state;
        case 'tag':
          return work.data['tags'] is! List
              ? null
              : work.tags.contains(r['value']);
        case 'eq':
          final v = field('${r['field']}');
          return v == null ? null : '$v' == '${r['value']}';
        case 'contains':
          final v = field('${r['field']}');
          return v is! List ? null : v.contains(r['value']);
        case 'lt':
          final v = field('${r['field']}');
          return v is! num ? null : v < r['value'];
        default:
          return false;
      }
    }

    return predicates.any((r) => matches(r) == true);
  }
}
