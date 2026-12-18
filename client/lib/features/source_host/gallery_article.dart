import '../../core/host_strings.dart';
import 'package:flutter/material.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../plugins/source_registry.dart';
import 'gallery_catalog.dart';
import 'gallery_rich_text.dart';
import 'source_widgets.dart';
import '../../shared/widgets/wow_toast.dart';

class GalleryArticle extends StatelessWidget {
  const GalleryArticle(
    this.registry,
    this.instanceId,
    this.data, {
    this.onTap,
    super.key,
  });
  final SourceRegistry registry;
  final String instanceId;
  final Map<String, dynamic> data;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final data = registry.presentUi(instanceId, this.data);
    final url = galleryLink('${data['pageUrl'] ?? ''}');
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (data['coverUrl'] != null)
              SizedBox(
                height: 190,
                width: double.infinity,
                child: SourceImage(
                  registry: registry,
                  ref: AssetRef(
                    WorkRef(instanceId, 'article-${data['id']}'),
                    'cover',
                    quality: 'thumbnail',
                  ),
                  asset: {
                    'thumbnailUrl': data['coverUrl'],
                    'thumbnailResource': data['coverResource'],
                  },
                  fit: BoxFit.cover,
                ),
              ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    sourcePlainText('${data['title'] ?? hostLabel('特辑')}'),
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  if (data['updatedAt'] != null)
                    Text(
                      galleryDate(data['updatedAt']),
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                  if (data['description'] != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: GalleryRichText(
                        '${data['description']}',
                        htmlContent: data['htmlContent'] == true,
                      ),
                    ),
                  if (url != null)
                    TextButton.icon(
                      icon: const Icon(Icons.open_in_new),
                      label: Text(ht('hReadOriginalArticle610')),
                      onPressed: () async {
                        try {
                          if (!await launchUrl(
                            url,
                            mode: LaunchMode.externalApplication,
                          )) {
                            throw FormatException(
                              ht('hCouldNotOpenTheOriginalArticle520'),
                            );
                          }
                        } catch (error) {
                          if (context.mounted) {
                            showWowToast(
                              context,
                              sourceError(error),
                              tone: WowToastTone.error,
                            );
                          }
                        }
                      },
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
