import 'package:flutter/material.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import '../../core/host_strings.dart';

typedef GalleryVideoDetailHeader = ({
  String title,
  double aspectRatio,
  Listenable playback,
  bool Function() isPlaying,
  Widget thumbnail,
  VoidCallback expand,
  VoidCallback? play,
});

/// Detail regions own content; semantic types do not add a second detail layout.
class GalleryDetailLayout extends StatefulWidget {
  const GalleryDetailLayout({
    required this.work,
    required this.media,
    required this.information,
    this.panel,
    this.mediaScrollController,
    this.edgeToEdgeMedia = false,
    this.videoHeader,
    super.key,
  });
  final SourceWork work;
  final Widget media;
  final List<Widget> information;
  final Widget? panel;
  final ScrollController? mediaScrollController;
  final bool edgeToEdgeMedia;
  final GalleryVideoDetailHeader? videoHeader;

  static const wideBreakpoint = 850.0;

  static double? mediaViewportHeightOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<_DetailMediaViewport>()
      ?.height;

  @override
  State<GalleryDetailLayout> createState() => _GalleryDetailLayoutState();
}

class _GalleryDetailLayoutState extends State<GalleryDetailLayout> {
  // Rotation moves the media between the stacked and two-column layouts.
  // Graft the existing subtree so a fullscreen video keeps its owner alive.
  final _mediaKey = GlobalKey();

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, size) {
      final work = widget.work;
      final information = widget.information;
      final mediaScrollController = widget.mediaScrollController;
      final media = Semantics(
        key: _mediaKey,
        container: true,
        explicitChildNodes: true,
        child: widget.media,
      );
      if (widget.panel case final panel? when widget.videoHeader != null) {
        final header = widget.videoHeader!;
        final height = (size.maxWidth / header.aspectRatio).clamp(
          104.0,
          (size.maxHeight * .56).clamp(104.0, double.infinity),
        );
        return ListenableBuilder(
          listenable: header.playback,
          builder: (context, _) {
            final playing = header.isPlaying();
            return NestedScrollView(
              controller: mediaScrollController,
              headerSliverBuilder: (context, _) => [
                SliverOverlapAbsorber(
                  handle: NestedScrollView.sliverOverlapAbsorberHandleFor(
                    context,
                  ),
                  sliver: SliverPersistentHeader(
                    pinned: true,
                    delegate: _VideoDetailHeaderDelegate(
                      header,
                      media,
                      height,
                      playing,
                    ),
                  ),
                ),
              ],
              // Reserve the height that is always visible. The scroll view
              // consumes only the collapsible part of the header.
              body: Padding(
                padding: EdgeInsets.only(
                  top: playing ? height : _VideoDetailHeaderDelegate.barHeight,
                ),
                child: panel,
              ),
            );
          },
        );
      }
      if (widget.panel case final panel? when widget.edgeToEdgeMedia) {
        return NestedScrollView(
          controller: mediaScrollController,
          headerSliverBuilder: (_, _) => [SliverToBoxAdapter(child: media)],
          body: panel,
        );
      }
      final wide = size.maxWidth >= GalleryDetailLayout.wideBreakpoint;
      if (widget.panel case final panel?) {
        final padding = wide ? EdgeInsets.zero : const EdgeInsets.all(12);
        final viewport = LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            key: PageStorageKey(('detail-media', work.instanceId, work.id)),
            primary: false,
            controller: mediaScrollController,
            padding: padding,
            child: _DetailMediaViewport(
              height: (constraints.maxHeight - padding.vertical).clamp(
                0.0,
                double.infinity,
              ),
              child: media,
            ),
          ),
        );
        if (wide) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Flexible(flex: 3, child: viewport),
              Expanded(flex: 2, child: panel),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Short video or cover ratios leave the unused height to the tabs.
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: size.maxHeight * 5 / 11),
              child: viewport,
            ),
            Expanded(child: panel),
          ],
        );
      }
      if (wide) {
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              flex: 3,
              child: SingleChildScrollView(
                controller: mediaScrollController,
                child: media,
              ),
            ),
            Expanded(
              flex: 2,
              child: ListView(
                padding: const EdgeInsets.all(20),
                children: [...information, const SizedBox(height: 80)],
              ),
            ),
          ],
        );
      }
      return ListView(
        controller: mediaScrollController,
        key: PageStorageKey(
          mediaScrollController == null
              ? ('work-detail', work.instanceId, work.id)
              : (
                  'work-detail',
                  work.instanceId,
                  work.id,
                  mediaScrollController,
                ),
        ),
        padding: widget.edgeToEdgeMedia
            ? const EdgeInsets.only(bottom: 80)
            : const EdgeInsets.fromLTRB(12, 12, 12, 80),
        children: [
          media,
          const SizedBox(height: 16),
          for (final item in information)
            widget.edgeToEdgeMedia
                ? Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: item,
                  )
                : item,
        ],
      );
    },
  );
}

class _VideoDetailHeaderDelegate extends SliverPersistentHeaderDelegate {
  const _VideoDetailHeaderDelegate(
    this.header,
    this.media,
    this.maxExtent,
    this.playing,
  );

  final GalleryVideoDetailHeader header;
  final Widget media;
  final bool playing;
  @override
  final double maxExtent;
  static const barHeight = 56.0;
  @override
  double get minExtent => playing ? maxExtent : barHeight;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    final progress = playing
        ? 0.0
        : (shrinkOffset / (maxExtent - barHeight)).clamp(0.0, 1.0);
    // The texture keeps its original layout and owner while the header clips.
    // A resized or reparented Android SurfaceView can require a new first frame.
    return ClipRect(
      child: Stack(
        fit: StackFit.expand,
        children: [
          Offstage(
            offstage: progress >= 1,
            child: OverflowBox(
              alignment: Alignment.topCenter,
              minHeight: maxExtent,
              maxHeight: maxExtent,
              child: _DetailMediaViewport(height: maxExtent, child: media),
            ),
          ),
          if (progress > .45)
            Align(
              alignment: Alignment.bottomCenter,
              child: IgnorePointer(
                ignoring: progress < .9,
                child: ExcludeSemantics(
                  excluding: progress < .9,
                  child: Opacity(
                    opacity: ((progress - .45) / .55).clamp(0.0, 1.0),
                    child: SizedBox(
                      height: barHeight,
                      child: Material(
                        color: Theme.of(context).colorScheme.surfaceContainer,
                        child: Row(
                          children: [
                            if (ModalRoute.canPopOf(context) == true)
                              const SizedBox(width: 60),
                            Expanded(
                              child: InkWell(
                                onTap: header.expand,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                  ),
                                  child: Row(
                                    spacing: 10,
                                    children: [
                                      SizedBox(
                                        width: 56,
                                        height: 36,
                                        child: header.thumbnail,
                                      ),
                                      Expanded(
                                        child: Text(
                                          header.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                      Tooltip(
                                        message: ht('hPlayerExpandVideo'),
                                        child: const Icon(Icons.expand_more),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            if (header.play case final play?)
                              IconButton(
                                tooltip: ht('hPlay75'),
                                onPressed: play,
                                icon: const Icon(Icons.play_arrow_rounded),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  bool shouldRebuild(covariant _VideoDetailHeaderDelegate oldDelegate) =>
      header != oldDelegate.header ||
      media != oldDelegate.media ||
      maxExtent != oldDelegate.maxExtent ||
      playing != oldDelegate.playing;
}

class _DetailMediaViewport extends InheritedWidget {
  const _DetailMediaViewport({required this.height, required super.child});

  final double height;

  @override
  bool updateShouldNotify(_DetailMediaViewport oldWidget) =>
      height != oldWidget.height;
}
