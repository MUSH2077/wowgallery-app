import 'video_player_controls.dart' show videoTime;
import '../../plugins/gallery_preferences.dart';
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

/// Both the editor and the actual card use these identities. The key for a
/// declared field is scoped to the instance and independent of its translation.
class GalleryCardComponent {
  const GalleryCardComponent({
    required this.prefKey,
    required this.zhLabel,
    required this.enLabel,
    required this.icon,
    required this.defaultSlot,
    this.defaultEnabled = true,
    this.field,
    this.dataKey,
  });
  final String prefKey, zhLabel, enLabel;
  final String? dataKey;
  final IconData icon;
  final CardSnapSlot defaultSlot;
  final bool defaultEnabled;
  final SourceBlock? field;
  String label(bool isZh) => isZh ? zhLabel : enLabel;
  bool enabled(Map<String, dynamic> settings) {
    final declaration = field;
    if (declaration != null) {
      return galleryCardFieldVisible(declaration, settings);
    }
    final raw = settings[prefKey];
    return raw is bool ? raw : defaultEnabled;
  }

  CardSnapSlot slot(Map<String, dynamic> settings) {
    // A list thumbnail is only 72dp wide. Keep counts beside it until the
    // user chooses a corner. The canvas previews the same fallback.
    final besideThumbnail =
        settings['layout'] == 'list' &&
        dataKey != null &&
        dataKey != 'durationMs';
    return cardSlot(
      settings,
      prefKey,
      besideThumbnail ? CardSnapSlot.footer : defaultSlot,
    );
  }
}

bool galleryVideoCardSource(SourceDescription? description) =>
    description?.playback.videoDetailPresentation == true ||
    description?.playback.containers.any((type) => type.startsWith('video/')) ==
        true;

List<GalleryCardComponent> galleryCardDataComponents(
  List<SourceBlock> fields, {
  required bool video,
}) {
  const views = 'stats.views', danmaku = 'stats.danmaku';
  return [
    for (final field in fields)
      GalleryCardComponent(
        prefKey: 'field.${field.id}',
        zhLabel: field.label,
        enLabel: field.label,
        field: field,
        dataKey: field.dataKey,
        icon: switch (field.dataKey) {
          views => Icons.play_arrow_rounded,
          danmaku => Icons.subtitles_outlined,
          _ when field.type == 'date' => Icons.schedule_rounded,
          _ => Icons.bar_chart_rounded,
        },
        defaultSlot: video && {views, danmaku}.contains(field.dataKey)
            ? CardSnapSlot.bottomLeft
            : CardSnapSlot.footer,
      ),
    if (video) ...[
      if (!fields.any((f) => f.dataKey == views))
        const GalleryCardComponent(
          prefKey: 'showVideoViews',
          zhLabel: '播放量',
          enLabel: 'Views',
          dataKey: views,
          icon: Icons.play_arrow_rounded,
          defaultSlot: CardSnapSlot.bottomLeft,
        ),
      if (!fields.any((f) => f.dataKey == danmaku))
        const GalleryCardComponent(
          prefKey: 'showVideoDanmaku',
          zhLabel: '弹幕数',
          enLabel: 'Danmaku',
          dataKey: danmaku,
          icon: Icons.subtitles_outlined,
          defaultSlot: CardSnapSlot.bottomLeft,
        ),
      const GalleryCardComponent(
        prefKey: 'showVideoDuration',
        zhLabel: '视频时长',
        enLabel: 'Duration',
        dataKey: 'durationMs',
        icon: Icons.timer_outlined,
        defaultSlot: CardSnapSlot.bottomRight,
      ),
    ],
  ];
}

Map<CardSnapSlot, List<Widget>> galleryCardMetadata(
  BuildContext context,
  SourceWork? work,
  List<SourceBlock> fields,
  Map<String, dynamic> settings, {
  required bool video,
  SourceMediaItem? activeMedia,
}) {
  final items = <CardSnapSlot, List<Widget>>{};
  final sample = work == null;
  final zh = HostStrings.locale.languageCode == 'zh';
  for (final component in galleryCardDataComponents(fields, video: video)) {
    if (!component.enabled(settings)) continue;
    final key = component.dataKey;
    final duration = key == 'durationMs';
    final metric = key == 'stats.views' || key == 'stats.danmaku';
    final slot = work != null && work.assets.isEmpty
        ? CardSnapSlot.footer
        : component.slot(settings);
    final onCover =
        slot != CardSnapSlot.footer || settings['layout'] == 'image';
    if ((duration || metric && video) &&
        settings['showMediaBadges'] == false &&
        onCover) {
      continue;
    }
    final field = component.field;
    String? value;
    if (duration) {
      final ms = sample
          ? 103000
          : (activeMedia ?? work.mediaItems.firstOrNull)?.durationMs?.toInt() ??
                0;
      if (ms > 0) value = videoTime(Duration(milliseconds: ms));
    } else if (sample) {
      value = field?.type == 'date'
          ? HostStrings.date(DateTime(2026, 1, 6))
          : '128';
    } else if (metric && video) {
      final raw = jsonMap(
        work.data['stats'],
      )[key == 'stats.views' ? 'views' : 'danmaku'];
      final count = raw is num ? raw.round() : int.tryParse('$raw');
      if (count != null && count >= 0) {
        value = !onCover || !zh
            ? HostStrings.number(count)
            : count >= 100000000
            ? '${(count / 100000000).toStringAsFixed(1)}亿'
            : count >= 10000
            ? '${(count / 10000).toStringAsFixed(1)}万'
            : '$count';
      }
    } else if (field != null) {
      value = _displayValue(field, work);
    }
    if (value == null) continue;
    final label = component.label(zh);
    final text = duration || field?.type == 'date' ? value : '$label · $value';
    final item = !onCover
        ? Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelSmall,
          )
        : Semantics(
            label: '$label $value',
            excludeSemantics: true,
            child: DecoratedBox(
              key: duration
                  ? const ValueKey('video-card-duration-overlay')
                  : null,
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.64),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (field?.type != 'date' && !duration) ...[
                      Icon(component.icon, size: 12, color: Colors.white),
                      const SizedBox(width: 2),
                    ],
                    Flexible(
                      child: Text(
                        metric || duration ? value : text,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
    (items[slot] ??= []).add(
      KeyedSubtree(
        key: ValueKey('card-component:${component.prefKey}'),
        child: IgnorePointer(child: item),
      ),
    );
  }
  return items;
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
