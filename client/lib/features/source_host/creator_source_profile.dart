import 'package:flutter/material.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import 'gallery_creator_display.dart';
import 'gallery_rich_text.dart';
import 'source_branding.dart';
import 'source_identity_icon.dart';

class CreatorSourceProfileCard extends StatelessWidget {
  const CreatorSourceProfileCard({
    super.key,
    required this.instanceId,
    required this.name,
    required this.sourceName,
    required this.profileUrl,
    required this.child,
  });

  final String instanceId;
  final String name;
  final String? sourceName;
  final String profileUrl;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final theme = Theme.of(context);
    final tokens = WowDesignTokens.of(context);
    final sourceName = this.sourceName;
    final url = galleryLink(profileUrl);
    return Material(
      color: tokens.surface,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: tokens.border),
        borderRadius: BorderRadius.circular(WowDesignTokens.controlRadius),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                SourceIdentityIcon(instanceId),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SourceBrandHeading(instanceId, name),
                      if (sourceName != null && sourceName.isNotEmpty)
                        Text(
                          sourceName,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ),
                if (url != null)
                  IconButton(
                    tooltip: ht('hOpenOriginalWebpage144'),
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.open_in_new_rounded, size: 18),
                    onPressed: () =>
                        launchUrl(url, mode: LaunchMode.externalApplication),
                  ),
              ],
            ),
            child,
          ],
        ),
      ),
    );
  }
}

// Keep the two sections addressable by a source's creator.profile layout.
Map<String, Widget> creatorProfileSections(
  BuildContext context,
  Map<String, dynamic> profile,
  String profileUrl,
) {
  final theme = Theme.of(context);
  // An explicit list (including an empty one) belongs to the source. Older
  // sources return individual counts, not necessarily a four-field art profile.
  final stats = profile.containsKey('statistics')
      ? creatorStatistics(profile)
      : [
          for (final metric in galleryCreatorCardMetrics(
            profile,
            isZh: HostStrings.locale.languageCode == 'zh',
          ))
            {'label': metric.label, 'value': metric.value},
          if (profile['totalManga'] != null)
            {'label': ht('rManga285'), 'value': profile['totalManga']},
          if (profile['totalBookmarks'] != null)
            {'label': ht('hFavorite449'), 'value': profile['totalBookmarks']},
        ];
  final description = '${profile['description'] ?? ''}'.trim();
  return {
    if (stats.isNotEmpty)
      'statistics': Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final v in stats)
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: theme.colorScheme.outlineVariant.withValues(
                      alpha: 0.4,
                    ),
                  ),
                ),
                child: Wrap(
                  spacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      '${v['label']}',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    Text(
                      HostStrings.value(v['value']),
                      style: theme.textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    'body': Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 8),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(10),
        ),
        child: description.isEmpty
            ? Text(
                ht('rExtraNoDescriptionYet30'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              )
            : GalleryRichText(
                description,
                baseUrl: galleryLink(profileUrl)?.toString(),
              ),
      ),
    ),
  };
}
