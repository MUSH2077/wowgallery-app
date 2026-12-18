part of 'source_detail.dart';

/// The page view owns navigation only. Neighbours never load a detail,
/// acquire a playback session, write history or send a source interaction.
class GalleryVideoFlow extends ConsumerStatefulWidget {
  const GalleryVideoFlow(this.initial, this.data, {super.key});
  final WorkRef initial;
  final GalleryDetailRouteData data;

  @override
  ConsumerState<GalleryVideoFlow> createState() => _GalleryVideoFlowState();
}

class _GalleryVideoFlowState extends ConsumerState<GalleryVideoFlow> {
  GalleryWorkSequence? get sequence => widget.data.sequence;
  late WorkRef current = widget.initial;
  late bool portrait = widget.data.portraitOnly;
  bool initial = true, fetching = false;
  late PageController pages;
  final activeKey = GlobalKey();
  List<WorkRef> items = [];
  final summaries = <(String, String), SourceWork>{};
  final sessions = <String, String>{};
  SourceRegistry? registry;
  (String, String) key(WorkRef r) => (r.instanceId, r.id);
  bool same(WorkRef a, WorkRef b) => key(a) == key(b);
  int get index => items.indexWhere((item) => same(item, current));
  bool valid(WorkRef r) =>
      registry != null &&
      sessions[r.instanceId] == registry!.browseSessionContext(r.instanceId) &&
      (sequence?.isAllowed?.call(r) ?? true);
  void readSummaries() {
    summaries.clear();
    for (final work in sequence?.loadedWorks?.call() ?? const <SourceWork>[]) {
      if (registry != null &&
          !registry!.hidden(work) &&
          sessions[work.instanceId] ==
              registry!.browseSessionContext(work.instanceId)) {
        summaries[key(work.ref)] = work;
      }
    }
  }

  bool matches(WorkRef r, bool only) {
    final work = summaries[key(r)];
    return work != null && videoFeedCandidate(work, portraitOnly: only);
  }

  @override
  void initState() {
    super.initState();
    bindRegistry(ref.read(sourceRegistryProvider).asData?.value);
  }

  void bindRegistry(SourceRegistry? value) {
    registry = value;
    if (registry != null) {
      for (final id in {
        current.instanceId,
        ...?sequence?.refs.map((r) => r.instanceId),
      }) {
        sessions[id] = registry!.browseSessionContext(id);
      }
    }
    readSummaries();
    rebuildPages();
  }

  void rebuildPages() {
    final known = <(String, String)>{};
    items = [
      for (final item in sequence?.refs ?? [current])
        if (known.add(key(item)) &&
            (same(item, current) || matches(item, portrait)))
          item,
    ];
    if (index < 0) items.insert(0, current);
    pages = PageController(initialPage: index);
  }

  @override
  void dispose() {
    if (!initial && valid(current)) sequence?.returnAnchor?.call(key(current));
    pages.dispose();
    super.dispose();
  }

  bool get hasMore =>
      sequence?.loadMore != null &&
      sequence!.status.state != GalleryContinuationState.ended &&
      (sequence!.hasMore?.call() ?? true);

  Future<void> extend({bool switchToPortrait = false}) async {
    final list = sequence;
    if (list == null) {
      showWowToast(context, '当前没有其他视频');
      return;
    }
    if (fetching || !valid(current)) return;
    final origin = current;
    setState(() => fetching = true);
    try {
      if (list.status.state == GalleryContinuationState.paused ||
          list.status.state == GalleryContinuationState.failed) {
        await list.retryContinuation();
      }
      if (!mounted || !valid(origin) || !identical(origin, current)) return;
      final target = await list.move(
        origin,
        1,
        matches: (item) {
          if (!mounted) return false;
          if (!summaries.containsKey(key(item))) readSummaries();
          return matches(item, switchToPortrait || portrait);
        },
      );
      if (!mounted || !valid(origin) || !identical(origin, current)) return;
      readSummaries();
      if (target == null ||
          !valid(target) ||
          !matches(target, switchToPortrait || portrait)) {
        showWowToast(
          context,
          list.status.state == GalleryContinuationState.failed
              ? '列表加载失败，点按重试'
              : '后面没有找到匹配的视频',
        );
        return;
      }
      replace(target, switchToPortrait || portrait);
    } finally {
      if (mounted) setState(() => fetching = false);
    }
  }

  final timer = FlowSleep();

  void replace(WorkRef next, bool only) {
    final previous = pages;
    setState(() {
      if (!same(next, current)) initial = false;
      current = next;
      portrait = only;
      rebuildPages();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => previous.dispose());
  }

  void changeMode() {
    if (fetching) return;
    readSummaries();
    if (!portrait && !matches(current, true)) {
      unawaited(extend(switchToPortrait: true));
    } else {
      replace(current, !portrait);
    }
  }

  void step(int delta) {
    if (!pages.hasClients || fetching) return;
    final target = index + delta;
    if (target < 0) return;
    if (target >= items.length) {
      if (hasMore) unawaited(extend());
      return;
    }
    if (MediaQuery.disableAnimationsOf(context)) {
      pages.jumpToPage(target);
    } else {
      unawaited(
        pages.animateToPage(
          target,
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
        ),
      );
    }
  }

  void settle() {
    if (!mounted ||
        !pages.hasClients ||
        pages.position.isScrollingNotifier.value) {
      return;
    }
    final page = pages.page?.round() ?? -1;
    if (page < 0 || page == index) return;
    if (page >= items.length || !valid(items[page])) {
      pages.jumpToPage(index);
      if (page >= items.length && hasMore) unawaited(extend());
      return;
    }
    setState(() {
      initial = false;
      current = items[page];
    });
  }

  @override
  Widget build(BuildContext context) {
    final activeRegistry = ref.watch(sourceRegistryProvider).asData?.value;
    if (registry == null && activeRegistry != null) {
      pages.dispose();
      bindRegistry(activeRegistry);
    }
    if (registry == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final data = widget.data;
    return Scaffold(
      backgroundColor: Colors.black,
      body: NotificationListener<ScrollEndNotification>(
        onNotification: (notice) {
          if (notice.depth == 0) {
            WidgetsBinding.instance.addPostFrameCallback((_) => settle());
          }
          return false;
        },
        child: PageView.builder(
          key: ObjectKey(pages),
          controller: pages,
          scrollDirection: Axis.vertical,
          itemCount: items.length + (hasMore ? 1 : 0),
          itemBuilder: (context, i) {
            if (i == items.length) {
              return const Center(child: CircularProgressIndicator());
            }
            final item = items[i];
            if (i != index) {
              final summary = summaries[key(item)];
              return summary == null ||
                      !valid(item) ||
                      registry!.hidden(summary)
                  ? const SizedBox.shrink()
                  : GalleryRestrictedPreview(
                      registry!,
                      summary,
                      child: Center(
                        child: GalleryVideoPoster(
                          registry!,
                          summary,
                          summary.assets.first,
                          onPlay: () {},
                          showPlayControl: false,
                        ),
                      ),
                    );
            }
            return KeyedSubtree(
              key: activeKey,
              child: SourceWorkDetail(
                item,
                key: ValueKey(key(item)),
                sequence: sequence,
                initialAssetId: initial ? data.initialAssetId : null,
                videoHandoff: initial ? data.videoHandoff : null,
                preview: initial ? data.preview : null,
                transition: initial ? data.transition : null,
                flow: VideoFlowChrome(
                  portrait: portrait,
                  changeMode: changeMode,
                  timer: timer,
                  loading: fetching,
                  previous: i > 0 ? () => step(-1) : null,
                  next: i + 1 < items.length || hasMore ? () => step(1) : null,
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _FlowWork extends StatefulWidget {
  const _FlowWork(
    this.registry,
    this.description,
    this.work,
    this.asset,
    this.flow,
    this.content,
    this.sequence,
  );
  final SourceRegistry registry;
  final SourceDescription description;
  final SourceWork work;
  final Map<String, dynamic> asset;
  final VideoFlowChrome flow;
  final _WorkDetailContent content;
  final GalleryWorkSequence? sequence;
  @override
  State<_FlowWork> createState() => _FlowWorkState();
}

class _FlowWorkState extends State<_FlowWork> {
  late final handle = GalleryVideoHandle(restore: () => mounted);
  final actionsKey = GlobalKey<GalleryActionBarState>();
  SourceWork get work => widget.work;
  SourceMediaItem get media => SourceMediaItem.fromJson(widget.asset);
  SourceRegistry get registry => widget.registry;
  Future<void> details() async {
    final loan = handle.capture(forFullscreen: true);
    if (loan == null) await handle.pause();
    if (!mounted) return;
    await context.push(
      workPath(work.ref),
      extra: GalleryDetailRouteData(
        sequence: widget.sequence,
        initialAssetId: media.id,
        videoHandoff: loan,
      ),
    );
  }

  Future<void> parts() async {
    final selected = await showFullscreenEpisodes(
      context,
      registry: registry,
      work: work,
      index: work.assets.indexWhere((a) => a['id'] == media.id),
      directory: widget.content.episodeDirectory,
    );
    if (!mounted ||
        selected == null ||
        selected.work.instanceId != work.instanceId) {
      return;
    }
    final id = '${selected.work.assets[selected.index]['id']}';
    if (selected.work.id == work.id) {
      widget.content.videoPartSelected(
        widget.content.work!,
        id,
        startPlayback: true,
      );
    } else if (widget.content.episodeDirectory?.canOpen(
          registry,
          selected.work.ref,
        ) ==
        true) {
      await handle.pause();
      if (!mounted) return;
      await context.push(
        workPath(selected.work.ref),
        extra: GalleryDetailRouteData(
          initialAssetId: id,
          episodeDirectory: widget.content.episodeDirectory,
          playSelectedEpisode: true,
        ),
      );
    }
  }

  Future<void> comments() async {
    final description = widget.description;
    final duration = media.durationMs;
    final id = media.id;
    final target = await showModalBottomSheet<Duration>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheet) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: .62,
        minChildSize: .36,
        maxChildSize: 1,
        builder: (context, controller) => PrimaryScrollController(
          controller: controller,
          child: GalleryComments(
            registry,
            work.ref,
            embedded: true,
            shareScroll: true,
            readOnly: bodyCommentsAction(description)?['readOnly'] == true,
            creatorId: '${work.creator['id'] ?? ''}',
            videoDuration: duration != null && duration.isFinite && duration > 0
                ? Duration(milliseconds: duration.toInt())
                : null,
            onVideoTimestamp: description.playback.commentTimeLinks
                ? (position) => Navigator.pop(sheet, position)
                : null,
          ),
        ),
      ),
    );
    if (mounted && target != null && id == media.id) {
      handle.requestCommentSeek(
        target,
        current: () => mounted && id == media.id,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final description = widget.description;
    final creatorId =
        '${work.creator['lookupKey'] ?? work.creator['id'] ?? ''}';
    final canComment = SourceComments(description, work.id).read != null;
    final actions = <Map<String, dynamic>>[
      for (final block
          in description.presentation.region('work.information').blocks)
        if (block.type == 'actions' && block.data['layout'] == 'iconBar')
          for (final action in jsonMaps(
            block.value(registry.presentUi(work.instanceId, work.data)) ??
                block.data['actions'],
          ))
            if (sourceActionAvailable(
              description,
              action,
              entity: work.data,
              workId: work.id,
              scope: 'work',
            ))
              action,
    ];
    return GalleryRestrictedPreview(
      registry,
      work,
      child: GalleryVideo(
        registry,
        work,
        widget.asset,
        key: ValueKey(media.id),
        active: true,
        autoPlay: true,
        detailControls: true,
        compact: true,
        handle: handle,
        loadedDetail: widget.content.work,
        handoff:
            widget.content.videoHandoff()?.matches(
                  registry,
                  work,
                  widget.asset,
                ) ==
                true
            ? widget.content.videoHandoff()
            : null,
        episodeDirectory: widget.content.episodeDirectory,
        onEpisodes:
            galleryVideoParts(work).isNotEmpty ||
                (widget.content.episodeDirectory
                            ?.visibleFor(registry, work.ref)
                            .length ??
                        0) >
                    1
            ? parts
            : null,
        flow: widget.flow,
        flowActions: GalleryActionBar(
          key: actionsKey,
          registry: registry,
          reference: work.ref,
          actions: actions,
          entity: work.data,
          vertical: true,
        ),
        onLike: () => actionsKey.currentState?.likeOnce(),
        onComments: canComment ? comments : null,
        onDetails: details,
        creator: galleryCreatorDisplayName(work.creator),
        avatar: work.creator['avatarUrl'] == null
            ? null
            : SizedBox.square(
                dimension: 34,
                child: ClipOval(
                  child: SourceImage(
                    registry: registry,
                    ref: AssetRef(work.ref, 'avatar', quality: 'thumbnail'),
                    asset: {
                      'thumbnailUrl': work.creator['avatarUrl'],
                      'thumbnailResource': work.creator['avatarResource'],
                    },
                    fit: BoxFit.cover,
                  ),
                ),
              ),
        onCreator: creatorId.isEmpty
            ? null
            : () async {
                await handle.pause();
                if (context.mounted) {
                  await context.push(creatorPath(work.instanceId, creatorId));
                }
              },
      ),
    );
  }
}
