import 'package:flutter/material.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

final _publicHandle = RegExp(r'^@[A-Za-z0-9_]{1,64}$');
final _bareHandle = RegExp(r'^[A-Za-z0-9_]{1,64}$');
final _digitsOnly = RegExp(r'^\d+$');

/// Public label only. Never parse this value back into an operation identity.
String galleryCreatorDisplayName(Map<String, dynamic> creator) {
  for (final key in ['displayName', 'name', 'lookupKey', 'id']) {
    final value = '${creator[key] ?? ''}';
    if (value.isNotEmpty) return value;
  }
  return '';
}

/// Public display text only, never a creator lookup or operation identity.
String? galleryCreatorHandle(Map<String, dynamic> creator) {
  for (final field in jsonMaps(creator['profileFields'])) {
    final value = field['value'];
    if (value is String && _publicHandle.hasMatch(value)) return value;
  }
  return null;
}

/// Formats a unique platform-scoped display badge for creator list cards
/// (e.g. `@handle` for X, `PID 12345` for Pixiv, `UID 12345` for Bilibili).
///
/// Returns `null` when no distinct identifier is available or when it duplicates
/// [galleryCreatorDisplayName].
String? galleryCreatorPublicIdentity(
  Map<String, dynamic> creator, {
  String? instanceId,
  String? pluginId,
}) {
  final displayName = galleryCreatorDisplayName(creator).trim();
  String? accept(String candidate) {
    final trimmed = candidate.trim();
    if (trimmed.isEmpty) return null;
    if (trimmed.toLowerCase() == displayName.toLowerCase()) return null;
    return trimmed;
  }

  final publicId = creator['displayIdentity'];
  if (publicId != null) {
    return publicId is String &&
            publicId.length <= 96 &&
            !publicId.contains(RegExp(r'[\x00-\x1f]'))
        ? accept(publicId)
        : null;
  }
  final handle = galleryCreatorHandle(creator);
  if (handle != null) {
    final accepted = accept(handle);
    if (accepted != null) return accepted;
  }

  final identity = jsonMap(creator['identity']);
  final namespace = '${identity['namespace'] ?? ''}'.trim().toLowerCase();
  final identityId = '${identity['id'] ?? ''}'.trim();
  final rawId = (identityId.isNotEmpty ? identityId : '${creator['id'] ?? ''}')
      .trim();
  final lookupKey = '${creator['lookupKey'] ?? ''}'.trim();
  final pageUrl = '${creator['pageUrl'] ?? ''}'.trim().toLowerCase();
  final sourceHint = '${pluginId ?? ''} ${instanceId ?? ''} $namespace $pageUrl'
      .toLowerCase();

  final isX =
      namespace.startsWith('x.') ||
      namespace.startsWith('twitter.') ||
      sourceHint.contains('x.com') ||
      sourceHint.contains('twitter.com') ||
      (pluginId ?? '').toLowerCase() == 'x' ||
      (pluginId ?? '').toLowerCase().endsWith('.x') ||
      (instanceId ?? '').toLowerCase() == 'x' ||
      (instanceId ?? '').toLowerCase().startsWith('x.');
  if (isX) {
    final username = '${creator['username'] ?? creator['screenName'] ?? ''}'
        .trim();
    final candidateHandle = username.isNotEmpty
        ? username
        : (_bareHandle.hasMatch(lookupKey) && !_digitsOnly.hasMatch(lookupKey))
        ? lookupKey
        : '';
    if (candidateHandle.isNotEmpty) {
      final prefixed = candidateHandle.startsWith('@')
          ? candidateHandle
          : '@$candidateHandle';
      final accepted = accept(prefixed);
      if (accepted != null) return accepted;
    }
    if (rawId.isNotEmpty) return accept('ID $rawId');
    return null;
  }

  final isPixiv =
      namespace.startsWith('pixiv.') ||
      sourceHint.contains('pixiv') ||
      pageUrl.contains('pixiv.net');
  if (isPixiv) {
    final id = rawId.isNotEmpty ? rawId : lookupKey;
    return id.isEmpty ? null : accept('PID $id');
  }

  final isBilibili =
      namespace.startsWith('bilibili.') ||
      sourceHint.contains('bilibili') ||
      pageUrl.contains('bilibili.com');
  if (isBilibili) {
    final id = rawId.isNotEmpty ? rawId : lookupKey;
    return id.isEmpty ? null : accept('UID $id');
  }

  final fallback = rawId.isNotEmpty ? rawId : lookupKey;
  if (fallback.isEmpty) return null;
  if (fallback.startsWith('@')) return accept(fallback);
  return accept('ID $fallback');
}

/// Concise statistic entry shown at the bottom of a universal creator card.
class GalleryCreatorMetric {
  const GalleryCreatorMetric({
    required this.label,
    required this.value,
    this.icon,
  });

  final String label;
  final String value;
  final IconData? icon;
}

/// Formats large integer counts concisely for creator card footers.
String formatCompactCreatorCount(num value, {required bool isZh}) {
  final abs = value.abs();
  String trimZero(String text) =>
      text.endsWith('.0') ? text.substring(0, text.length - 2) : text;
  if (isZh) {
    if (abs >= 100000000) {
      return '${trimZero((value / 100000000).toStringAsFixed(1))}亿';
    }
    if (abs >= 10000) {
      return '${trimZero((value / 10000).toStringAsFixed(1))}万';
    }
    return value.round().toString();
  }
  if (abs >= 1000000) {
    return '${trimZero((value / 1000000).toStringAsFixed(1))}M';
  }
  if (abs >= 1000) {
    return '${trimZero((value / 1000).toStringAsFixed(1))}K';
  }
  return value.round().toString();
}

num? _parseMetricNum(dynamic raw) {
  if (raw is num) return raw;
  if (raw is String) return num.tryParse(raw.trim());
  return null;
}

IconData _iconForMetricLabel(String label) {
  final lower = label.toLowerCase();
  if (lower.contains('粉丝') ||
      lower.contains('follower') ||
      lower.contains('fan')) {
    return Icons.people_outline_rounded;
  }
  if (lower.contains('作品') ||
      lower.contains('投稿') ||
      lower.contains('帖子') ||
      lower.contains('work') ||
      lower.contains('post') ||
      lower.contains('video')) {
    return Icons.collections_outlined;
  }
  if (lower.contains('关注') || lower.contains('follow')) {
    return Icons.person_outline_rounded;
  }
  if (lower.contains('赞') || lower.contains('like')) {
    return Icons.thumb_up_outlined;
  }
  return Icons.bar_chart_rounded;
}

String _metricCategory(String label) {
  final lower = label.toLowerCase();
  if (lower.contains('粉丝') ||
      lower.contains('follower') ||
      lower.contains('fan')) {
    return 'followers';
  }
  if (lower.contains('作品') ||
      lower.contains('投稿') ||
      lower.contains('帖子') ||
      lower.contains('work') ||
      lower.contains('post') ||
      lower.contains('video')) {
    return 'works';
  }
  if (lower.contains('关注') || lower.contains('following')) {
    return 'following';
  }
  if (lower.contains('赞') || lower.contains('like')) {
    return 'likes';
  }
  return lower;
}

/// Normalizes creator card footer statistics (followers, works, following, likes)
/// from either `creator['statistics']` or top-level numeric fields.
List<GalleryCreatorMetric> galleryCreatorCardMetrics(
  Map<String, dynamic> creator, {
  required bool isZh,
  int maxItems = 4,
}) {
  final result = <GalleryCreatorMetric>[];
  final seenCategories = <String>{};

  void addMetric(
    String label,
    dynamic rawValue, {
    IconData? icon,
    String? kind,
  }) {
    if (result.length >= maxItems || rawValue == null) return;
    final cleanLabel = label.trim();
    if (cleanLabel.isEmpty) return;
    final category = kind ?? _metricCategory(cleanLabel);
    if (kind != null) {
      icon = switch (kind) {
        'works' => Icons.collections_outlined,
        'followers' => Icons.people_outline_rounded,
        'following' => Icons.person_add_alt_1_outlined,
        'likes' => Icons.favorite_border_rounded,
        _ => Icons.bar_chart_rounded,
      };
    }
    if (!seenCategories.add(category)) return;
    final parsed = _parseMetricNum(rawValue);
    final formatted = parsed != null
        ? formatCompactCreatorCount(parsed, isZh: isZh)
        : '$rawValue'.trim();
    if (formatted.isEmpty) return;
    result.add(
      GalleryCreatorMetric(
        label: cleanLabel,
        value: formatted,
        icon: icon ?? _iconForMetricLabel(cleanLabel),
      ),
    );
  }

  for (final stat in jsonMaps(creator['statistics'])) {
    final label = '${stat['label'] ?? ''}'.trim();
    if (label.isNotEmpty && stat['value'] != null) {
      addMetric(
        label,
        stat['value'],
        kind: stat['kind'] is String ? stat['kind'] as String : null,
      );
    }
  }

  final followers =
      creator['totalFollowers'] ??
      creator['followers'] ??
      creator['fans'] ??
      creator['followerCount'];
  if (followers != null) {
    addMetric(
      isZh ? '粉丝' : 'Followers',
      followers,
      icon: Icons.people_outline_rounded,
    );
  }

  final works =
      creator['totalWorks'] ??
      creator['worksCount'] ??
      creator['videos'] ??
      creator['postCount'];
  if (works != null) {
    addMetric(isZh ? '作品' : 'Works', works, icon: Icons.collections_outlined);
  }

  final following =
      creator['totalFollowing'] ??
      creator['following'] ??
      creator['attention'] ??
      creator['followingCount'];
  if (following != null) {
    addMetric(
      isZh ? '关注' : 'Following',
      following,
      icon: Icons.person_outline_rounded,
    );
  }

  final likes =
      creator['totalLikes'] ?? creator['likes'] ?? creator['likeCount'];
  if (likes != null) {
    addMetric(isZh ? '获赞' : 'Likes', likes, icon: Icons.thumb_up_outlined);
  }

  return result;
}
