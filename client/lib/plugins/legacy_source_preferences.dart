import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';

String legacyRankingValue(Object? value) =>
    const {
      'daily': 'day',
      'male': 'day_male',
      'female': 'day_female',
      'original': 'week_original',
      'rookie': 'week_rookie',
      'weekly': 'week',
      'monthly': 'month',
      'ai': 'day_ai',
      'aiR18': 'day_r18_ai',
      'r18Daily': 'day_r18',
      'r18Weekly': 'week_r18',
      'r18GWeekly': 'week_r18g',
    }[value] ??
    '$value';

/// Only reads the former storage format. No legacy source business is loaded.
Map<String, dynamic> legacySourcePreferences(
  SharedPreferences prefs,
  String id,
) {
  final defaults = <String, dynamic>{};
  void text(String name, String fallback, [String? legacy]) => defaults[name] =
      prefs.getString(legacy ?? 'wowgallery_${id}_$name') ?? fallback;
  void flag(String name, bool fallback, [String? legacy]) => defaults[name] =
      prefs.getBool(legacy ?? 'wowgallery_${id}_$name') ?? fallback;
  if (id == 'browse') {
    text('startTab', 'home', 'wowgallery_remote_start_tab');
    text('gridDensity', 'balanced', 'wowgallery_remote_grid_density');
    flag('includeRestricted', false, 'wowgallery_remote_include_restricted');
    defaults['searchHistory'] =
        prefs.getStringList('wowgallery_remote_search_history') ?? <String>[];
  } else if (id == 'pixiv') {
    text('previewQuality', 'medium', 'wowgallery_remote_preview_quality');
    text('detailQuality', 'large', 'wowgallery_pixiv_detail_quality');
    text(
      'fullscreenQuality',
      'original',
      'wowgallery_pixiv_fullscreen_quality',
    );
    text('detailLayout', 'vertical', 'wowgallery_pixiv_detail_layout');
    text('rankingMode', 'daily', 'wowgallery_remote_ranking_mode');
    flag('privateBookmark', false, 'wowgallery_pixiv_bookmark_private');
    for (final field in [
      'downloadAfterBookmark',
      'bookmarkAfterDownload',
      'followAfterBookmark',
    ]) {
      final key = field.replaceAllMapped(
        RegExp('[A-Z]'),
        (match) => '_${match[0]!.toLowerCase()}',
      );
      flag(field, false, 'wowgallery_pixiv_$key');
    }
  } else if (id == 'danbooru') {
    text('defaultRating', 'safe', 'wowgallery_danbooru_default_rating');
    text('defaultTags', '', 'wowgallery_danbooru_default_tags');
  } else if (id == 'x') {
    flag('mediaOnly', true, 'wowgallery_x_media_only');
  }
  final raw = prefs.getString('wowgallery_preferences_${id}_v1');
  if (raw != null) {
    try {
      final value = jsonDecode(raw);
      if (value is Map) {
        for (final key in defaults.keys.toList()) {
          final candidate = value[key];
          if (candidate != null &&
                  candidate.runtimeType == defaults[key].runtimeType ||
              candidate is List && defaults[key] is List) {
            defaults[key] = candidate;
          }
        }
      }
    } on FormatException {
      /* The legacy loaders also ignored invalid JSON. */
    }
  }
  return defaults;
}
