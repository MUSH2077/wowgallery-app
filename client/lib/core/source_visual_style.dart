import 'package:flutter/material.dart';

class SourceVisualStyle {
  const SourceVisualStyle({
    required this.id,
    required this.label,
    required this.color,
  });

  final String id;
  final String label;
  final Color color;

  Color container(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return color.withValues(alpha: dark ? 0.22 : 0.11);
  }
}

abstract final class SourceVisualStyleRegistry {
  static const unknown = SourceVisualStyle(
    id: 'unknown',
    label: '未知来源',
    color: Color(0xFF9CA3AF),
  );

  static const styles = <String, SourceVisualStyle>{
    'pixiv': SourceVisualStyle(
      id: 'pixiv',
      label: 'Pixiv',
      color: Color(0xFF0066FF),
    ),
    'danbooru': SourceVisualStyle(
      id: 'danbooru',
      label: 'Danbooru',
      color: Color(0xFFB45309),
    ),
    'x': SourceVisualStyle(id: 'x', label: 'X', color: Color(0xFF6B7280)),
    'iwara': SourceVisualStyle(
      id: 'iwara',
      label: 'Iwara',
      color: Color(0xFFEC4899),
    ),
    'pinterest': SourceVisualStyle(
      id: 'pinterest',
      label: 'Pinterest',
      color: Color(0xFFEF4444),
    ),
    'lofter': SourceVisualStyle(
      id: 'lofter',
      label: 'Lofter',
      color: Color(0xFF14B8A6),
    ),
    'weibo': SourceVisualStyle(
      id: 'weibo',
      label: 'Weibo',
      color: Color(0xFFF97316),
    ),
    'bilibili': SourceVisualStyle(
      id: 'bilibili',
      label: 'Bilibili',
      color: Color(0xFF06B6D4),
    ),
  };

  static SourceVisualStyle fromId(String? id) {
    final clean = id?.trim().toLowerCase();
    if (clean == 'twitter' || clean == 'twitter_x') return styles['x']!;
    return styles[clean] ?? unknown;
  }
}

class SourceBadge extends StatelessWidget {
  const SourceBadge({required this.sourceId, this.label, super.key});

  final String sourceId;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final style = SourceVisualStyleRegistry.fromId(sourceId);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: style.container(context),
        border: Border.all(color: style.color.withValues(alpha: 0.45)),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        child: Text(
          label ?? style.label,
          style: Theme.of(context).textTheme.labelMedium?.copyWith(
            color: style.color,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}
