import 'package:flutter/material.dart';

const accentPalette = {
  0xffc8ff00: ('酸性青柠', 'Lime'),
  0xffffb000: ('胶片琥珀', 'Amber'),
  0xffe0483e: ('朱砂红', 'Vermilion'),
  0xff7c8b74: ('鼠尾草绿', 'Sage'),
  0xff2563eb: ('经典蓝', 'Blue'),
  0xffc26d53: ('暖陶土', 'Terracotta'),
};

@immutable
class MoodPreset {
  const MoodPreset(
    this.nameZh,
    this.nameEn,
    this.layout,
    this.columns,
    this.spacingDp,
    this.tileRadius, {
    this.palette = 'inherit',
    this.coverFit = 'cover',
    this.caption = true,
    this.badges = true,
  });
  final String nameZh, nameEn, layout, palette, coverFit;
  final int columns, spacingDp, tileRadius;
  final bool caption, badges;

  /// Visual keys only. In particular a preset must never change visibility
  /// policy, resolution, provider-specific fields, account or query.
  Map<String, dynamic> get values => {
    'layout': layout,
    'columnsPortrait': columns,
    'columnsLandscape': columns,
    'columnWidth': 0,
    'spacingDp': spacingDp,
    'tileRadius': tileRadius,
    'cardPalette': palette,
    'coverFit': coverFit,
    'showTitle': caption,
    'showCreator': false,
    'showTime': false,
    'showMediaBadges': badges,
    'showLocalStatus': badges,
    'showSourceBadge': badges,
  };
  bool matches(Map<String, dynamic> settings) =>
      values.entries.every((e) => settings[e.key] == e.value);
}

const moods = [
  MoodPreset(
    '中灰暗房',
    'Darkroom',
    'grid',
    2,
    2,
    2,
    palette: 'darkroom',
    badges: false,
  ),
  MoodPreset(
    '呼吸画廊',
    'Gallery',
    'masonry',
    2,
    14,
    14,
    caption: false,
    badges: false,
    coverFit: 'contain',
  ),
  MoodPreset('暖纸杂志', 'Journal', 'grid', 2, 10, 6, palette: 'paper'),
  MoodPreset('高密度索引', 'Index', 'grid', 4, 1, 0, caption: false, badges: false),
];
