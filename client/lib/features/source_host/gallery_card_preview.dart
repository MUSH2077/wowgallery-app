import 'package:flutter/material.dart';
import '../../core/host_strings.dart';
import '../../shared/images/app_icon.dart';
import '../../shared/widgets/gallery_card_color.dart';
import '../../shared/widgets/gallery_card_view.dart';
import '../../shared/widgets/gallery_source_label.dart';
import '../../shared/widgets/wow_components.dart';

/// Fixed visual samples; deliberately not SourceWork records.
class GalleryCardSample {
  const GalleryCardSample(
    this.ratio,
    this.pages, {
    this.ai = false,
    this.imported = false,
    this.starred = false,
    this.saved = false,
  });
  final double ratio;
  final int pages;
  final bool ai, imported, starred, saved;
}

const galleryCardSamples = [
  GalleryCardSample(1.5, 3, imported: true, starred: true),
  GalleryCardSample(.65, 1, ai: true, saved: true),
  GalleryCardSample(1, 12, imported: true),
  GalleryCardSample(2, 2),
  GalleryCardSample(.8, 1, saved: true),
  GalleryCardSample(1.2, 6, ai: true),
  GalleryCardSample(.5, 4, imported: true, saved: true),
  GalleryCardSample(1.8, 1, starred: true),
  GalleryCardSample(1, 8),
  GalleryCardSample(.75, 1, ai: true, imported: true),
  GalleryCardSample(1.6, 2, saved: true),
  GalleryCardSample(.9, 10, imported: true, starred: true, saved: true),
];

class GalleryCardPreview extends StatefulWidget {
  const GalleryCardPreview({required this.values, super.key});
  final Map<String, dynamic> values;
  @override
  State<GalleryCardPreview> createState() => _GalleryCardPreviewState();
}

class _GalleryCardPreviewState extends State<GalleryCardPreview> {
  bool _expanded = true;
  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final colors = Theme.of(context).colorScheme;
    final settings = widget.values;
    return Material(
      color: colors.surfaceContainerLow,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            key: const ValueKey('gallery-preview-toggle'),
            minTileHeight: 48,
            title: Text(ht('hCardPreviewTitle')),
            trailing: Icon(_expanded ? Icons.expand_less : Icons.expand_more),
            onTap: () => setState(() => _expanded = !_expanded),
          ),
          if (_expanded)
            SizedBox(
              key: const ValueKey('gallery-preview-content'),
              height: MediaQuery.orientationOf(context) == Orientation.landscape
                  ? 140
                  : 220,
              child: CustomScrollView(
                key: const PageStorageKey('gallery-preview-scroll'),
                slivers: [
                  GalleryCardSliver(
                    settings: settings,
                    itemCount: galleryCardSamples.length,
                    cardBuilder: (context, index, fixed) {
                      final sample = galleryCardSamples[index];
                      final seedColor = sampleCardSeedColor(index);
                      return GalleryCardView(
                        key: ValueKey('gallery-sample:$index'),
                        settings: settings,
                        badgeColor: colors.primary,
                        dynamicColor: seedColor,
                        media: AspectRatio(
                          aspectRatio: fixed ? 1 : sample.ratio,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: [
                                  seedColor.withValues(alpha: 0.72),
                                  seedColor.withValues(alpha: 0.28),
                                ],
                              ),
                            ),
                            child: Center(
                              child: Opacity(
                                opacity: 0.85,
                                child: Image.asset(
                                  galleryAppIconAsset,
                                  cacheWidth: 160,
                                  width: 54,
                                  height: 54,
                                  fit: BoxFit.contain,
                                ),
                              ),
                            ),
                          ),
                        ),
                        title: ht(
                          index.isEven
                              ? 'hCardPreviewLongTitle'
                              : 'hCardPreviewShortTitle',
                          [index + 1],
                        ),
                        creatorName: ht(
                          index % 3 == 0
                              ? 'hCardPreviewLongCreator'
                              : 'hCardPreviewCreator',
                        ),
                        sourceBadge: GallerySourceLabel(
                          ht('hCardPreviewSource'),
                          foreground: colors.primary,
                          background: colors.primaryContainer,
                        ),
                        pageCount: sample.pages,
                        timestamps: [
                          if (settings['showTime'] == true)
                            Text(
                              HostStrings.dateValue(
                                '2026-01-${(index + 1).toString().padLeft(2, '0')}T12:00:00Z',
                              ),
                              style: Theme.of(context).textTheme.labelSmall,
                            ),
                        ],
                        localStates: [
                          if (settings['showLocalStatus'] != false) ...[
                            if (sample.imported)
                              const WowCardStatusIcon(Icons.photo_library),
                            if (sample.starred)
                              const WowCardStatusIcon(Icons.star),
                            if (sample.saved)
                              const WowCardStatusIcon(Icons.download_done),
                          ],
                        ],
                        statuses: [
                          if (sample.ai && settings['showMediaBadges'] != false)
                            const WowStatusBadge(label: 'AI'),
                        ],
                      );
                    },
                  ),
                ],
              ),
            ),
          const Divider(height: 1),
        ],
      ),
    );
  }
}
