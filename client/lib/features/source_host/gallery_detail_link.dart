import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../plugins/source_registry.dart';
import '../../plugins/work_cover.dart';
import 'gallery_detail_preview.dart';
import 'gallery_sequence.dart';
import 'gallery_preview_origin.dart';
import 'gallery_video.dart' show GalleryVideoHandoff;
import 'source_widgets.dart';
import 'work_selection_overlay.dart';
import 'work_multipage_prefetcher.dart';

/// Compact search/catalog/history entries share the same detail handoff as cards.
/// Only the media subtree is sampled, so avatars and neighboring works cannot fly.
class GalleryDetailLink extends StatefulWidget {
  const GalleryDetailLink({
    required this.registry,
    required this.work,
    required this.media,
    required this.builder,
    this.selectable = false,
    this.siblings,
    super.key,
  });
  final SourceRegistry registry;
  final SourceWork work;
  final Widget media;
  final bool selectable;
  final Iterable<SourceWork> Function()? siblings;
  final Widget Function(Widget media, VoidCallback open) builder;

  @override
  State<GalleryDetailLink> createState() => _GalleryDetailLinkState();
}

class _GalleryDetailLinkState extends State<GalleryDetailLink> {
  late String _context;
  GalleryDetailPreview? _preview;

  void _captureMetadata() {
    _preview = GalleryDetailPreview.capture(
      widget.registry,
      widget.work,
      _context,
    );
  }

  @override
  void initState() {
    super.initState();
    _context = widget.registry.browseSessionContext(widget.work.instanceId);
    _captureMetadata();
  }

  @override
  void didUpdateWidget(GalleryDetailLink oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.registry, widget.registry) ||
        oldWidget.work.instanceId != widget.work.instanceId ||
        oldWidget.work.id != widget.work.id) {
      _context = widget.registry.browseSessionContext(widget.work.instanceId);
    }
    _captureMetadata();
  }

  @override
  Widget build(BuildContext context) => GalleryPreviewAnchor.withBounds(
    key: ValueKey((
      widget.work.instanceId,
      widget.work.id,
      widget.work.displayCover?['id'],
    )),
    media: widget.media,
    builder: (media, capture, captureBounds) {
      void open(
        GalleryPreviewOrigin? origin, {
        WorkMultiPagePrefetcher? prefetcher,
        SourceWork? work,
        String? assetId,
        int pageIndex = 0,
        GalleryVideoHandoff? videoHandoff,
      }) {
        if (!mounted ||
            (work == null && ModalRoute.isCurrentOf(context) == false) ||
            (work != null &&
                _context !=
                    widget.registry.browseSessionContext(
                      widget.work.instanceId,
                    ))) {
          origin?.dispose();
          videoHandoff?.close();
          return;
        }
        final target = work ?? widget.work;
        final works = widget.siblings
            ?.call()
            .where(
              (w) =>
                  w.instanceId == target.instanceId &&
                  !widget.registry.hidden(w),
            )
            .toList();
        final sequence = works == null || !works.any((w) => w.id == target.id)
            ? null
            : GalleryWorkSequence(
                target.instanceId,
                works.map((w) => w.ref),
                loadedWorks: () => works,
                isAllowed: (ref) => works.any(
                  (w) => w.id == ref.id && !widget.registry.hidden(w),
                ),
              );
        final data = GalleryDetailRouteData.fromCard(
          widget.registry,
          target,
          sequence: sequence,
          preview: work == null
              ? _preview
              : GalleryDetailPreview.capture(
                  widget.registry,
                  target,
                  _context,
                  prefetcher: prefetcher,
                ),
          origin: origin ?? (pageIndex == 0 ? capture() : null),
          assetId: assetId,
          videoHandoff: videoHandoff,
          returnCapture: (id) =>
              widget.work.displayCover?['id']?.toString() == id
              ? capture()
              : null,
        );
        try {
          context.push(workPath(target.ref), extra: data);
        } catch (_) {
          data.transition?.dispose();
          data.videoHandoff?.close();
          rethrow;
        }
      }

      final link = widget.builder(media, () => open(null));
      if (!widget.selectable) return link;
      return WorkSelectionCardWrapper(
        work: widget.work,
        onOpenDetail: open,
        captureOrigin: capture,
        captureMediaRect: captureBounds,
        child: link,
      );
    },
  );
}
