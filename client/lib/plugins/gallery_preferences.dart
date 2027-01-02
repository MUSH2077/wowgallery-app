import '../core/gallery_card_slots.dart';
export '../core/gallery_card_slots.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

/// Shared presentation defaults; source queries and credentials never belong here.
class GalleryPreferences {
  static Map<String, dynamic> _browse(SourceDescription? source) =>
      jsonMap(jsonMap(source?.presentation.data['browse'])['layoutConfig']);

  static double? videoCoverRatio(SourceDescription? source) {
    final value = _browse(source)['aspectRatio'];
    return value is num && value.isFinite && value >= 0.5 && value <= 3
        ? value.toDouble()
        : null;
  }

  static Iterable<SourceBlock> publicationFields(SourceDescription? source) =>
      (source?.presentation.region('work.card').blocks ?? const <SourceBlock>[])
          .where(
            (block) =>
                block.type == 'date' &&
                block.dataKey == 'postedAt' &&
                block.data['enabled'] != false &&
                block.operation == null,
          );

  // Source hints are visual only. Never inherit download, account or
  // content-filter settings, even when their values are valid preferences.
  static Map<String, dynamic> sourceDefaults(
    SourceDescription? source,
    Set<String> manual,
  ) {
    if (source == null) return const {};
    final config = _browse(source);
    final columns = config['columns'];
    final landscape = config['columnsLandscape'];
    final date = publicationFields(source).firstOrNull;
    return normalize({
      for (final key in const [
        'layout',
        'cardStyle',
        'tileRadius',
        'spacingDp',
        'showTitle',
        'showCreator',
        'showSourceBadge',
        'coverFit',
      ])
        if (config.containsKey(key)) key: config[key],
      if (config['showTime'] is bool)
        'showTime': config['showTime']
      else if (date != null)
        'showTime': date.data['defaultVisible'] == true,
      if (config['showDurationBadge'] is bool)
        'showVideoDuration': config['showDurationBadge'],
      if (columns is int &&
          columns >= 1 &&
          columns <= 6 &&
          !manual.contains('columnWidth') &&
          !manual.contains('densityPortrait'))
        'columnsPortrait': columns,
      if (landscape is int &&
          landscape >= 1 &&
          landscape <= 8 &&
          !manual.contains('columnWidth') &&
          !manual.contains('densityLandscape'))
        'columnsLandscape': landscape,
    });
  }

  static const cardKeys = {
    'layout',
    'cardStyle',
    'tileRadius',
    'spacingDp',
    'cardPalette',
    'cardSlots',
    'cardSlotDirections',
    'showTitle',
    'showCreator',
    'showTime',
    'showMediaBadges',
    'showPageCount',
    'showRatingBadge',
    'showAiBadge',
    'showAnimationBadge',
    'showSeriesBadge',
    'showVideoDuration',
    'showVideoViews',
    'showVideoDanmaku',
    'showSourceBadge',
    'showLocalStatus',
    'restrictedMask',
    'coverFit',
  };

  static const granularBadgeKeys = {
    'showPageCount',
    'showRatingBadge',
    'showAiBadge',
    'showAnimationBadge',
    'showSeriesBadge',
  };

  /// Granular tag visibility respecting the legacy combined `showMediaBadges` switch.
  static bool badgeVisible(Map<String, dynamic> settings, String key) =>
      settings['showMediaBadges'] != false && settings[key] != false;

  /// Reconciles legacy `showMediaBadges: false` with explicitly enabled
  /// granular badge switches so user choices in the Card Canvas Editor are
  /// never silently hidden on live cards.
  static Map<String, dynamic> resolveGranularBadges(
    Map<String, dynamic> merged,
    Map<String, dynamic> explicitOverrides,
  ) {
    if (merged['showMediaBadges'] != false) return merged;
    final hasExplicitOn = granularBadgeKeys.any(
      (key) => explicitOverrides[key] == true,
    );
    if (!hasExplicitOn) return merged;
    final next = Map<String, dynamic>.from(merged);
    for (final key in granularBadgeKeys) {
      if (explicitOverrides[key] == true) {
        next[key] = true;
      } else if (!explicitOverrides.containsKey(key)) {
        next[key] = false;
      }
    }
    next['showMediaBadges'] = true;
    return next;
  }

  static Map<String, dynamic> cardOverrides(Object? raw) =>
      normalize(raw)..removeWhere((key, _) => !cardKeys.contains(key));
  static const defaults = <String, dynamic>{
    'layout': 'masonry',
    'densityPortrait': 'balanced',
    'densityLandscape': 'balanced',
    'columnsPortrait': 0,
    'columnsLandscape': 0,
    'columnWidth': 0,
    'spacingDp': 8,
    'tileRadius': 24,
    'cardPalette': 'inherit',
    'cardStyle': 'standard',
    'showTitle': true,
    'showCreator': true,
    'showBadges': true,
    'showTime': false,
    'cardFields': <String, bool>{},
    'cardSlots': <String, String>{},
    'cardSlotDirections': <String, String>{},
    'showVideoDuration': true,
    'showVideoViews': true,
    'showVideoDanmaku': true,
    'restrictedMask': false,
    'shareTemplate': '{title}\n{url}',
    'previewQuality': 'medium',
    'videoPreviewMode': 'playback',
    'detailQuality': 'large',
    'mangaQuality': 'large',
    'fullscreenQuality': 'large',
    'detailLayout': 'horizontal',
    'fullscreenLayout': 'horizontal',
    'longPressSaveDirect': false,
    'showMediaBadges': true,
    'showPageCount': true,
    'showRatingBadge': true,
    'showAiBadge': true,
    'showAnimationBadge': true,
    'showSeriesBadge': true,
    'showSourceBadge': true,
    'showLocalStatus': true,
    'coverFit': 'cover',
    'readerMode': 'ltr',
    'readerFit': 'screen',
    'readerDoubleTap': true,
    'readerDoubleTapScale': '2.0',
    'readerPageNumber': true,
    'readerBackground': 'black',
    'readerRememberProgress': true,
    'readerPageGap': '0',
    'readerAnimateTurn': true,
    'readerInvertVolume': false,
    'readerEdgeWidth': '28',
    'readerVolumeKeys': false,
    'readerTapZones': false,
    'readerKeepScreenOn': false,
  };
  static const choices = <String, List<String>>{
    'cardPalette': ['inherit', 'paper', 'darkroom'],
    'cardStyle': ['standard', 'dynamicColor', 'frostedOverlay'],
    'layout': ['masonry', 'grid', 'image', 'list', 'post', 'timeline'],
    'densityPortrait': ['compact', 'balanced', 'comfortable'],
    'densityLandscape': ['compact', 'balanced', 'comfortable'],
    'previewQuality': ['medium', 'large', 'original'],
    'videoPreviewMode': ['cover', 'playback'],
    'detailQuality': ['medium', 'large', 'original'],
    'mangaQuality': ['medium', 'large', 'original'],
    'fullscreenQuality': ['medium', 'large', 'original'],
    'detailLayout': ['vertical', 'horizontal'],
    'fullscreenLayout': ['vertical', 'horizontal'],
    'coverFit': ['cover', 'contain'],
    'readerMode': ['ltr', 'rtl', 'vertical', 'continuous'],
    'readerPageGap': ['0', '8', '16', '24'],
    'readerEdgeWidth': ['18', '28', '38'],
    'readerFit': ['screen', 'width', 'height'],
    'readerBackground': ['black', 'theme'],
    'readerDoubleTapScale': ['2.0', '2.5', '3.0'],
  };
  static Map<String, dynamic> validate(Object? raw) {
    if (raw != null && raw is! Map) {
      throw const FormatException('浏览与阅读设置值无效');
    }
    final result = jsonMap(raw);
    for (final entry in result.entries) {
      final expected = defaults[entry.key], value = entry.value;
      if (entry.key == 'cardSlots') {
        if (value is! Map ||
            value.length > 80 ||
            value.entries.any(
              (field) =>
                  field.key is! String ||
                  !RegExp(r'^[a-zA-Z0-9_.-]{1,70}$').hasMatch(field.key) ||
                  !CardSnapSlot.values.any((slot) => slot.name == field.value),
            )) {
          throw const FormatException('卡片位置无效');
        }
        continue;
      }
      if (entry.key == 'cardSlotDirections') {
        if (value is! Map ||
            value.length > CardSnapSlot.values.length ||
            value.entries.any(
              (field) =>
                  !CardSnapSlot.values.any((slot) => slot.name == field.key) ||
                  !CardSlotDirection.values.any(
                    (dir) => dir.name == field.value,
                  ),
            )) {
          throw const FormatException('卡片堆叠方向无效');
        }
        continue;
      }
      if (expected == null ||
          expected is bool && value is! bool ||
          expected is String && (value is! String || value.length > 4096) ||
          expected is Map &&
              (value is! Map ||
                  value.length > 64 ||
                  value.entries.any(
                    (field) =>
                        field.key is! String ||
                        !RegExp(
                          r'^[a-zA-Z0-9_.-]{1,64}$',
                        ).hasMatch(field.key) ||
                        field.value is! bool,
                  )) ||
          choices.containsKey(entry.key) &&
              !choices[entry.key]!.contains(value) ||
          expected is int &&
              (value is! int ||
                  value < 0 ||
                  value >
                      switch (entry.key) {
                        'columnWidth' => 320,
                        'spacingDp' || 'tileRadius' => 24,
                        _ => 8,
                      })) {
        throw const FormatException('浏览与阅读设置值无效');
      }
    }
    return result;
  }

  static Map<String, dynamic> normalize(Object? raw) {
    final result = <String, dynamic>{};
    for (final entry in jsonMap(raw).entries) {
      try {
        result.addAll(validate({entry.key: entry.value}));
      } on FormatException {
        /* A removed preference must not block the gallery. */
      }
    }
    // Preserve the old combined switch when upgrading to independent switches.
    if (result['showBadges'] is bool) {
      for (final key in [
        'showMediaBadges',
        'showSourceBadge',
        'showLocalStatus',
      ]) {
        result.putIfAbsent(key, () => result['showBadges']);
      }
      result.remove('showBadges');
    }
    return result;
  }
}
