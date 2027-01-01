import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../../shared/widgets/gallery_card_view.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import '../../plugins/source_registry.dart';
import '../../plugins/gallery_continuation.dart';
import 'source_widgets.dart';
import 'gallery_declarative_layouts.dart';
import 'gallery_sequence.dart';
import 'gallery_detail_preview.dart';

class SourceWorkSliver extends StatelessWidget {
  const SourceWorkSliver(
    this.registry,
    this.instanceId,
    this.items, {
    this.previewContext,
    this.previewContextForWork,
    this.loadMore,
    this.isAllowed,
    this.hasMore,
    this.continuation,
    this.resume,
    this.loadedRefs,
    this.loadedWorks,
    this.displayOverride,
    super.key,
  }) : mixedWorks = null,
       creatorTap = null,
       imageBuilder = null,
       cardWrapper = null,
       workTap = null,
       workNavigate = null,
       onOpening = null,
       isSeen = null,
       sequenceChanges = null,
       preserveReadingPosition = false,
       chronological = false;
  const SourceWorkSliver.mixed(
    this.registry,
    List<SourceWork> works, {
    this.previewContext,
    this.previewContextForWork,
    this.loadMore,
    this.isAllowed,
    this.hasMore,
    this.sequenceChanges,
    this.continuation,
    this.resume,
    this.loadedRefs,
    this.loadedWorks,
    this.displayOverride,
    this.creatorTap,
    this.imageBuilder,
    this.cardWrapper,
    this.workTap,
    this.workNavigate,
    this.onOpening,
    this.isSeen,
    this.preserveReadingPosition = false,
    this.chronological = false,
    super.key,
  }) : mixedWorks = works,
       instanceId = '',
       items = const [];
  final String? previewContext;
  final String? Function(WorkRef)? previewContextForWork;
  final SourceRegistry registry;
  final String instanceId;
  final bool Function(WorkRef)? isAllowed;
  final bool Function()? hasMore;
  final Listenable? sequenceChanges;
  final GalleryContinuation Function()? continuation;
  final Future<void> Function()? resume;
  final Iterable<SourceWork> Function()? loadedWorks;
  final Iterable<WorkRef> Function()? loadedRefs;
  final Future<List<WorkRef>> Function()? loadMore;
  final List<Map<String, dynamic>> items;
  final List<SourceWork>? mixedWorks;
  final Map<String, dynamic>? displayOverride;
  final void Function(SourceWork)? creatorTap;
  final Widget Function(SourceWork, bool)? imageBuilder;
  final Widget Function(SourceWork, Widget)? cardWrapper;
  final void Function(SourceWork)? workTap;
  final void Function(SourceWork, GalleryDetailRouteData)? workNavigate;
  final VoidCallback? onOpening;
  final bool Function(SourceWork)? isSeen;
  final bool preserveReadingPosition, chronological;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: registry.gallery.presentation,
    builder: (context, _) {
      final settings = displayOverride ?? registry.gallery.display(instanceId);
      final works =
          (mixedWorks ??
                  items.map((item) => SourceWork.fromJson(instanceId, item)))
              .map(registry.gallery.forDisplay)
              .where((work) => !registry.hidden(work))
              .toList();
      final sequence = mixedWorks != null
          ? GalleryWorkSequence.mixed(
              works.map((w) => w.ref),
              loadMore: loadMore,
              isAllowed: isAllowed,
              hasMore: hasMore,
              changes: sequenceChanges,
              continuation: continuation,
              resume: resume,
              loadedRefs: loadedRefs,
              loadedWorks: loadedWorks ?? () => works,
            )
          : GalleryWorkSequence(
              instanceId,
              works.map((w) => w.ref),
              loadMore: loadMore,
              hasMore: hasMore,
              continuation: continuation,
              resume: resume,
              loadedRefs: loadedRefs,
              loadedWorks: loadedWorks ?? () => works,
              isAllowed:
                  isAllowed ??
                  (ref) => (loadedWorks?.call() ?? works).any(
                    (w) =>
                        w.id == ref.id &&
                        w.instanceId == ref.instanceId &&
                        !registry.hidden(w),
                  ),
            );
      if (settings['layout'] == 'timeline') {
        final columns =
            TimelineColumnsScope.maybeOf(context) ??
            resolveTimelineColumns(context, 4);
        Widget timeline(
          BuildContext context, [
          Widget Function(Object, Widget)? wrap,
        ]) => buildWorkTimelineSliver(
          context: context,
          registry: registry,
          works: works,
          sequence: sequence,
          columns: columns,
          groupBy: chronological ? 'day' : inferTimelineGroupBy(works),
          showDurationBadge:
              settings['showMediaBadges'] != false &&
              settings['showVideoDuration'] != false,
          previewContextForWork:
              previewContextForWork ??
              (previewContext == null ? null : (_) => previewContext),
          imageBuilder: imageBuilder,
          cardWrapper: wrap == null
              ? cardWrapper
              : (work, tile) => wrap((
                  work.instanceId,
                  work.id,
                ), cardWrapper?.call(work, tile) ?? tile),
          workTap: workTap,
          workNavigate: workNavigate,
          onOpening: onOpening,
          isSeen: isSeen,
          creatorTap: creatorTap,
        );
        if (!preserveReadingPosition) return timeline(context);
        return GalleryCardSliver.custom(
          settings: settings,
          itemCount: works.length,
          itemKey: (index) => (works[index].instanceId, works[index].id),
          preserveOnReorder: true,
          sliverBuilder: timeline,
        );
      }
      return GalleryCardSliver(
        settings: settings,
        itemCount: works.length,
        preserveOnReorder: preserveReadingPosition,
        itemKey: (index) => (works[index].instanceId, works[index].id),
        cardBuilder: (context, index, fixed) {
          final origin =
              previewContextForWork?.call(works[index].ref) ?? previewContext;
          final card = SourceWorkCard(
            registry,
            works[index],
            key: ValueKey((works[index].instanceId, works[index].id, origin)),
            fixed: fixed,
            seen: isSeen?.call(works[index]),
            sequence: sequence,
            onMediaOpening: onOpening,
            previewContext: origin,
            displayOverride: displayOverride,
            imageOverride: imageBuilder?.call(works[index], fixed),
            onOpen: workTap == null
                ? null
                : () {
                    onOpening?.call();
                    workTap!(works[index]);
                  },
            onCreatorTap: creatorTap == null
                ? null
                : () => creatorTap!(works[index]),
            onDetailNavigate: workTap != null
                ? null
                : (data) {
                    onOpening?.call();
                    sequence.returnAnchor = GalleryCardSliver.returnAnchor(
                      context,
                    );
                    if (workNavigate != null) {
                      workNavigate!(works[index], data);
                    } else {
                      context.push(workPath(works[index].ref), extra: data);
                    }
                  },
          );
          return cardWrapper?.call(works[index], card) ?? card;
        },
      );
    },
  );
}
