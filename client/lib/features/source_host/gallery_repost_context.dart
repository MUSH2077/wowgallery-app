import 'package:flutter/material.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/host_strings.dart';
import 'gallery_rich_text.dart';

/// Attribution belongs to the list occurrence; media and actions retain the work ref.
class GalleryRepostContext extends StatelessWidget {
  const GalleryRepostContext(this.work, {this.compact = false, super.key});
  final SourceWork work;
  final bool compact;
  @override
  Widget build(BuildContext context) {
    final actor = jsonMap(work.data['repostedBy']);
    if (actor.isEmpty) return const SizedBox.shrink();
    final label = ht('hReposts30', [
      actor['name'] ?? actor['displayName'] ?? ht('rUser608'),
    ]);
    final text = work.data['repostText'] as String? ?? '';
    final link = galleryLink('${work.data['repostPageUrl'] ?? ''}');
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: link == null
                ? null
                : () => launchUrl(link, mode: LaunchMode.externalApplication),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelSmall,
            ),
          ),
          if (text.isNotEmpty)
            Text(
              text,
              maxLines: compact ? 1 : 3,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall,
            ),
        ],
      ),
    );
  }
}
