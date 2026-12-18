import 'package:flutter/material.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../core/host_strings.dart';

/// Card declarations only format values already supplied with the work.
/// A card never invokes an operation to fill a missing field.
List<SourceBlock> galleryCardFields(SourceDescription? description) {
  if (description == null) return const [];
  final region = description.presentation.region('work.card');
  if (description.presentation.data.containsKey('work.card')) {
    return [
      for (final id in region.arrange(const []))
        for (final block in region.blocks)
          if (block.id == id &&
              block.data['enabled'] != false &&
              block.dataKey != null &&
              block.operation == null &&
              const {'statistics', 'date'}.contains(block.type))
            block,
    ];
  }
  // Already-installed packages can expose the counts they declare for work
  // interactions. Reuse that vocabulary without changing signed packages.
  final fields = <String, SourceBlock>{};
  void countField(String key, String label) {
    fields.putIfAbsent(
      key,
      () => SourceBlock.fromJson({
        'id': key,
        'type': 'statistics',
        'label': label,
        'dataKey': 'stats.$key',
        if (key == 'score') 'signed': true,
      }),
    );
  }

  for (final interaction in description.interactions) {
    final count = interaction.countKey;
    if (interaction.scope != 'work' ||
        count == null ||
        !RegExp(r'^[a-zA-Z0-9_-]{1,32}$').hasMatch(count)) {
      continue;
    }
    countField(count, interaction.label);
  }
  // Older bookmark editors already emit the public work statistics.
  if (description.capabilities.supports('bookmarkInfo')) {
    countField('views', ht('hCardViewCount'));
    countField('bookmarks', ht('hCardBookmarkCount'));
  }
  if (description.capabilities.supports('like')) {
    countField('likes', ht('hCardLikeCount'));
  }
  return fields.values.toList();
}

bool galleryCardFieldVisible(
  SourceBlock field,
  Map<String, dynamic> settings,
) =>
    (jsonMap(settings['cardFields'])[field.id] as bool?) ??
    (field.data['defaultVisible'] == true);

List<Widget> galleryCardMetadata(
  BuildContext context,
  SourceWork work,
  Iterable<SourceBlock> fields,
  Map<String, dynamic> settings,
) {
  final style = Theme.of(context).textTheme.labelSmall;
  final onCover = settings['layout'] == 'image';
  return [
    for (final field in fields)
      if (_displayValue(field, work) case final String value
          when galleryCardFieldVisible(field, settings))
        Text(
          field.type == 'date' ? value : '${field.label} · $value',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: onCover
              ? style?.copyWith(
                  color: Colors.white,
                  shadows: const [Shadow(color: Colors.black, blurRadius: 4)],
                )
              : style,
        ),
  ];
}

String? _displayValue(SourceBlock field, SourceWork work) {
  final value = field.value(work.data);
  if (field.type == 'date') {
    if (work.data['timestampKind'] == 'indexed') return null;
    final date = value is String ? DateTime.tryParse(value) : null;
    return date == null ? null : HostStrings.date(date);
  }
  final count = value is int
      ? value
      : value is String
      ? int.tryParse(value)
      : null;
  return count != null && (count >= 0 || field.data['signed'] == true)
      ? HostStrings.number(count)
      : null;
}
