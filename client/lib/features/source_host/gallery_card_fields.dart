import 'video_player_controls.dart' show videoTime;
import '../../plugins/gallery_preferences.dart';
import '../../shared/widgets/wow_components.dart';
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
              block.dataKey != 'pageCount' &&
              block.operation == null &&
              const {
                'statistics',
                'date',
                'badge',
                'tag',
                'text',
              }.contains(block.type))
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
    (field.type == 'date' && field.dataKey == 'postedAt'
        ? settings['showTime'] as bool?
        : null) ??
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
    if (GalleryPreferences.granularBadgeKeys.contains(prefKey)) {
      return GalleryPreferences.badgeVisible(settings, prefKey);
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

/// Synthesize fallback `showVideoViews` / `showVideoDanmaku` only for legacy
/// video-presentation plugins that have not declared explicit `work.card`
/// blocks. Local `playback.containers`-only sources (`device`, `smb`, `webdav`)
/// and sources with explicit `work.card` (such as `wallpaper-engine`) only show
/// duration plus their real declared fields.
bool galleryIncludeFallbackVideoMetrics(
  SourceDescription? description, {
  required bool video,
}) =>
    video &&
    (description == null ||
        (description.playback.videoDetailPresentation &&
            !description.presentation.data.containsKey('work.card')));

/// Canonical built-in card elements shared by both the Card Canvas Editor
/// and every live work card layout (`masonry`, `grid`, `image`, `list`, `post`,
/// `timeline`).
const List<GalleryCardComponent> kGalleryCoreCardComponents = [
  GalleryCardComponent(
    prefKey: 'showTitle',
    zhLabel: '作品标题',
    enLabel: 'Title',
    icon: Icons.title_rounded,
    defaultSlot: CardSnapSlot.footer,
    defaultEnabled: true,
  ),
  GalleryCardComponent(
    prefKey: 'showCreator',
    zhLabel: '作者名',
    enLabel: 'Creator',
    icon: Icons.person_outline_rounded,
    defaultSlot: CardSnapSlot.footer,
    defaultEnabled: true,
  ),
  GalleryCardComponent(
    prefKey: 'showSourceBadge',
    zhLabel: '来源角标',
    enLabel: 'Source',
    icon: Icons.layers_outlined,
    defaultSlot: CardSnapSlot.footer,
    defaultEnabled: true,
  ),
  GalleryCardComponent(
    prefKey: 'showLocalStatus',
    zhLabel: '本地状态',
    enLabel: 'Status',
    icon: Icons.star_outline_rounded,
    defaultSlot: CardSnapSlot.topLeft,
    defaultEnabled: true,
  ),
  GalleryCardComponent(
    prefKey: 'showTime',
    zhLabel: '发布时间',
    enLabel: 'Date',
    icon: Icons.schedule_rounded,
    defaultSlot: CardSnapSlot.footer,
    defaultEnabled: false,
  ),
  GalleryCardComponent(
    prefKey: 'restrictedMask',
    zhLabel: '敏感遮罩',
    enLabel: 'R-18 Mask',
    icon: Icons.visibility_off_outlined,
    defaultSlot: CardSnapSlot.topRight,
    defaultEnabled: false,
  ),
  GalleryCardComponent(
    prefKey: 'showPageCount',
    zhLabel: '页数角标',
    enLabel: 'Pages',
    icon: Icons.filter_none_rounded,
    defaultSlot: CardSnapSlot.topRight,
    defaultEnabled: true,
  ),
  GalleryCardComponent(
    prefKey: 'showRatingBadge',
    zhLabel: '分级标签',
    enLabel: 'Rating',
    icon: Icons.shield_outlined,
    defaultSlot: CardSnapSlot.footer,
    defaultEnabled: true,
  ),
  GalleryCardComponent(
    prefKey: 'showAiBadge',
    zhLabel: 'AI 标识',
    enLabel: 'AI Tag',
    icon: Icons.auto_awesome_outlined,
    defaultSlot: CardSnapSlot.footer,
    defaultEnabled: true,
  ),
  GalleryCardComponent(
    prefKey: 'showAnimationBadge',
    zhLabel: '动图标识',
    enLabel: 'Animation',
    icon: Icons.motion_photos_on_outlined,
    defaultSlot: CardSnapSlot.footer,
    defaultEnabled: true,
  ),
  GalleryCardComponent(
    prefKey: 'showSeriesBadge',
    zhLabel: '系列标签',
    enLabel: 'Series',
    icon: Icons.collections_bookmark_outlined,
    defaultSlot: CardSnapSlot.footer,
    defaultEnabled: true,
  ),
];

/// Complete ordered list of editable card components for a source instance
/// (core host fields + granular work tags + plugin-declared `work.card` blocks).
List<GalleryCardComponent> galleryCardAllComponents(
  SourceDescription? description, {
  required bool video,
}) {
  final fields = galleryCardFields(description);
  final hasDeclaredDate = fields.any((f) => f.dataKey == 'postedAt');
  return [
    for (final component in kGalleryCoreCardComponents)
      if (component.prefKey != 'showTime' || !hasDeclaredDate) component,
    ...galleryCardDataComponents(
      fields,
      video: video,
      includeFallbackVideoMetrics: galleryIncludeFallbackVideoMetrics(
        description,
        video: video,
      ),
    ),
  ];
}

CardSnapSlot _declaredDefaultSlot(SourceBlock field, {required bool video}) {
  final raw = field.data['defaultSlot'];
  if (raw is String) {
    final match = CardSnapSlot.values.where((s) => s.name == raw).firstOrNull;
    if (match != null) return match;
  }
  const views = 'stats.views', danmaku = 'stats.danmaku';
  if (video && {views, danmaku}.contains(field.dataKey)) {
    return CardSnapSlot.bottomLeft;
  }
  return CardSnapSlot.footer;
}

List<GalleryCardComponent> galleryCardDataComponents(
  List<SourceBlock> fields, {
  required bool video,
  bool includeFallbackVideoMetrics = true,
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
        defaultEnabled: field.data['defaultVisible'] == true,
        icon: switch (field.dataKey) {
          views => Icons.play_arrow_rounded,
          danmaku => Icons.subtitles_outlined,
          _ when field.type == 'date' => Icons.schedule_rounded,
          _ when field.type == 'badge' => Icons.label_important_outline_rounded,
          _ when field.type == 'tag' => Icons.tag_rounded,
          _ when field.type == 'text' => Icons.short_text_rounded,
          _ => Icons.bar_chart_rounded,
        },
        defaultSlot: _declaredDefaultSlot(field, video: video),
      ),
    if (video) ...[
      if (includeFallbackVideoMetrics && !fields.any((f) => f.dataKey == views))
        const GalleryCardComponent(
          prefKey: 'showVideoViews',
          zhLabel: '播放量',
          enLabel: 'Views',
          dataKey: views,
          icon: Icons.play_arrow_rounded,
          defaultSlot: CardSnapSlot.bottomLeft,
        ),
      if (includeFallbackVideoMetrics &&
          !fields.any((f) => f.dataKey == danmaku))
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
  bool includeFallbackVideoMetrics = true,
  SourceMediaItem? activeMedia,
}) {
  final items = <CardSnapSlot, List<Widget>>{};
  final sample = work == null;
  final zh = HostStrings.locale.languageCode == 'zh';
  for (final component in galleryCardDataComponents(
    fields,
    video: video,
    includeFallbackVideoMetrics: includeFallbackVideoMetrics,
  )) {
    if (!component.enabled(settings)) continue;
    final key = component.dataKey;
    final duration = key == 'durationMs';
    final metric = key == 'stats.views' || key == 'stats.danmaku';
    final slot = work != null && work.assets.isEmpty
        ? CardSnapSlot.footer
        : component.slot(settings);
    final onCover =
        slot != CardSnapSlot.footer || settings['layout'] == 'image';
    if ((duration || metric && video || settings['layout'] == 'image') &&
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
      value = switch (field?.type) {
        'date' => HostStrings.date(DateTime(2026, 1, 6)),
        'badge' || 'tag' => field!.label,
        'text' => field!.label,
        _ => '128',
      };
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
    final isDeclaredTag = field?.type == 'badge' || field?.type == 'tag';
    final isDeclaredText = field?.type == 'text';
    final text =
        duration || field?.type == 'date' || isDeclaredTag || isDeclaredText
        ? value
        : '$label · $value';
    final item = !onCover
        ? (isDeclaredTag
              ? WowStatusBadge(label: text, icon: component.icon)
              : Text(
                  text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall,
                ))
        : Semantics(
            label: '$label $value',
            excludeSemantics: true,
            child: WowCoverTag(
              key: duration
                  ? const ValueKey('video-card-duration-overlay')
                  : null,
              label: metric || duration ? value : text,
              icon: field?.type != 'date' && !duration ? component.icon : null,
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
  if (field.type == 'badge' || field.type == 'tag' || field.type == 'text') {
    if (value == null) return null;
    if (value is bool) return value ? field.label : null;
    if (value is String) {
      final trimmed = value.trim();
      return trimmed.isEmpty ? null : trimmed;
    }
    if (value is num) return HostStrings.number(value);
    if (value is List) {
      final parts = value
          .map((e) => '$e'.trim())
          .where((e) => e.isNotEmpty)
          .take(2)
          .toList();
      return parts.isEmpty ? null : parts.join(' · ');
    }
    return null;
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
