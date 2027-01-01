part of 'source_detail.dart';

// A catalog item can have a cover but no readable pages. Only a complete
// single work (or a chapter fetched via getWork) enters the manga reader.
typedef _Chapter = ({String id, String title, int? count});

List<_Chapter> _chapters(SourceWork work) {
  final items = work.extensions['chapters'];
  if (items == null && work.mediaComplete && isMangaWork(work)) {
    return [(id: work.id, title: work.title, count: work.assets.length)];
  }
  final seen = <String>{};
  final chapters = <_Chapter>[];
  for (final entry in jsonMaps(items)) {
    final id = entry['id'], title = entry['title'], count = entry['pageCount'];
    if (id is! String ||
        id.isEmpty ||
        id.length > 256 ||
        id == work.id ||
        title is! String ||
        title.trim().isEmpty ||
        !seen.add(id)) {
      continue;
    }
    chapters.add((
      id: id,
      title: title.trim(),
      count: count is int && count > 0 ? count : null,
    ));
  }
  return chapters;
}

// The preview and resolved chapter list must lay out the cover in the
// same slot. The route measures this box before getWork has finished.
// The back button floats cleanly over the top canvas with no pinned tab strip.
EdgeInsets _mangaInsets(bool hasTabs) =>
    const EdgeInsets.fromLTRB(18, 64, 18, 104);
const _mangaConstraints = BoxConstraints(maxWidth: 760);
Widget _mangaHeader(Widget image, Widget info) => LayoutBuilder(
  builder: (context, box) {
    final compact =
        box.maxWidth < 310 || MediaQuery.textScalerOf(context).scale(16) > 24;
    final cover = SizedBox(
      width: box.maxWidth < 460 ? 116 : 174,
      key: const ValueKey('manga-cover-slot'),
      child: image,
    );
    return compact
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(child: cover),
              const SizedBox(height: 16),
              info,
            ],
          )
        : Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              cover,
              const SizedBox(width: 18),
              Expanded(child: info),
            ],
          );
  },
);

int? _resolveWorkCommentCount(SourceWork? work) {
  if (work == null) return null;
  final stats = jsonMap(work.data['stats']);
  for (final raw in [
    stats['replies'],
    stats['comments'],
    work.data['commentsCount'],
    work.data['commentCount'],
  ]) {
    if (raw is num && raw > 0) return raw.toInt();
  }
  return null;
}

extension _MangaPresentation on _WorkDetailPresentation {
  Widget _mangaScaffold(
    SourceRegistry registry,
    SourceWork work,
    bool loaded,
    TabController? tabs,
  ) {
    final hidden = registry.hidden(work);
    final description = _content.description;
    final commentCount = _resolveWorkCommentCount(work);
    final readOnlyComments =
        description != null && SourceComments(description, work.id).readOnly;
    final commentsPane = tabs == null
        ? null
        : _RetainedWorkDetailPane(
            active: tabs.index == 1,
            child: ExcludeFocus(
              excluding: tabs.index != 1,
              child: GalleryComments(
                registry,
                work.ref,
                key: ValueKey((
                  work.ref.instanceId,
                  work.ref.id,
                  readOnlyComments,
                )),
                embedded: true,
                shareScroll: true,
                readOnly: readOnlyComments,
                creatorId: '${work.creator['id'] ?? ''}',
              ),
            ),
          );

    Widget page;
    if (hidden) {
      page = Center(child: Text(ht('hOrderedEntryHidden')));
    } else if (!loaded || description == null) {
      page = _content.error == null
          ? Center(
              child: ConstrainedBox(
                constraints: _mangaConstraints,
                child: ListView(
                  padding: _mangaInsets(false),
                  children: [
                    _mangaHeader(
                      _bookCover(registry, work),
                      const SizedBox.shrink(),
                    ),
                  ],
                ),
              ),
            )
          : SourceFailure(_content.error!, retry: _content.load);
    } else {
      page = _MangaBook(
        key: ValueKey((
          work.instanceId,
          work.id,
          registry.browseSessionContext(work.instanceId),
        )),
        registry: registry,
        work: work,
        description: description,
        cover: _bookCover(registry, work),
        creator: _hasCreatorLabel(work) ? _creator(registry, work) : null,
        tags: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final tag in work.tags)
              GalleryDetailTag(
                tag,
                onTap: _actions.tagTap(tag),
                onLongPress: () => _actions.tagActions(work, tag),
              ),
          ],
        ),
        tabs: tabs,
        commentsPane: commentsPane,
        commentCount: commentCount,
        busy: _actions.busy,
        onFavoriteTap: _actions.busy
            ? null
            : () => _actions.run(_actions.favorite),
        onFavoriteLongPress:
            _actions.busy ||
                galleryLongPressAction(description, 'favorite') == null
            ? null
            : _actions.editFavorite,
      );
      if (tabs != null) {
        page = GalleryCommentTabScope(
          work: work.ref,
          showComments: () => tabs.animateTo(1),
          child: page,
        );
      }
    }
    final showDocks = loaded && !hidden && tabs?.index != 1;
    return SourceScaffold(
      instanceId: work.instanceId,
      description: description,
      resolveDescription: false,
      title: null,
      immersive: true,
      immersiveBottomLeft: showDocks && galleryLink(work.pageUrl ?? '') != null
          ? _linkDock(registry, work)
          : null,
      immersiveBottomRight: showDocks
          ? _libraryDock(
              registry,
              work.forLibrary(_content.transitionPreview),
              showStar: false,
            )
          : null,
      showNavigation: false,
      showBack: true,
      floatingActionButton: null,
      body: page,
    );
  }

  Widget _bookCover(SourceRegistry registry, SourceWork work) {
    final asset = work.detailCover(_content.transitionPreview);
    final visual = _content.transition();
    final selected =
        asset != null &&
        visual?.current == true &&
        visual!.isAsset(work, asset);
    Widget cover = asset == null
        ? const Icon(Icons.menu_book_outlined, size: 40)
        : SourceImage(
            registry: registry,
            ref: AssetRef(work.ref, '${asset['id']}', quality: 'thumbnail'),
            asset: asset,
            acceptedWork: _content.work,
            fadeSlowThumbnail: !selected,
            fit: BoxFit.contain,
            // The chapter list replaces the loading subtree. Keep using the
            // card's decoded cover until this route releases its preview.
            retainedThumbnail: visual?.placeholder(
              work,
              asset,
              fit: BoxFit.contain,
            ),
            onImageResult: _content.previewImageResult,
          );
    if (selected) {
      cover = GalleryPreviewFrame(
        target: visual.target,
        fit: BoxFit.contain,
        child: GalleryPreviewAnchor(
          media: cover,
          builder: (media, capture) {
            visual.captureDetail = capture;
            return Opacity(opacity: visual.entering ? 0 : 1, child: media);
          },
        ),
      );
    }
    final width = asset?['width'], height = asset?['height'];
    final ratio = selected
        ? visual.capturedAspectRatio
        : width is num &&
              height is num &&
              width.isFinite &&
              height.isFinite &&
              width > 0 &&
              height > 0
        ? width / height
        : 0.7;
    final jacket = AspectRatio(
      aspectRatio: ratio,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(
          GalleryDetailTransition.mangaCoverRadius,
        ),
        child: GalleryRestrictedPreview(
          registry,
          work,
          compact: true,
          child: cover,
        ),
      ),
    );
    // Limit the height of very tall covers by narrowing their actual frame.
    // The flight, clip and decoded image must all share the same rectangle.
    const minSlotRatio = .55;
    return ratio < minSlotRatio
        ? FractionallySizedBox(widthFactor: ratio / minSlotRatio, child: jacket)
        : jacket;
  }
}

class _MangaBook extends StatefulWidget {
  const _MangaBook({
    super.key,
    required this.registry,
    required this.work,
    required this.description,
    required this.cover,
    required this.creator,
    required this.tags,
    this.tabs,
    this.commentsPane,
    this.commentCount,
    this.busy = false,
    this.onFavoriteTap,
    this.onFavoriteLongPress,
  });
  final SourceRegistry registry;
  final SourceWork work;
  final SourceDescription description;
  final Widget cover, tags;
  final Widget? creator;
  final TabController? tabs;
  final Widget? commentsPane;
  final int? commentCount;
  final bool busy;
  final VoidCallback? onFavoriteTap;
  final VoidCallback? onFavoriteLongPress;
  @override
  State<_MangaBook> createState() => _MangaBookState();
}

class _MangaBookState extends State<_MangaBook> {
  // A saved book without a native session may point only to a host-owned,
  // declared settings section. Never accept a plugin-supplied route or URL.
  String? get _readerSetup {
    final work = widget.work;
    final description = widget.description;
    if (work.mediaComplete ||
        work.assets.isNotEmpty ||
        work.extensions['chapters'] != null ||
        !description.capabilities.supports('beginAuth')) {
      return null;
    }
    switch (work.extensions['readerSetup']) {
      case 'account':
        return description.auth.kind == 'form' ? 'account' : null;
      case 'connection':
        return description.settings.fields.any(
              (f) => f['group'] == 'connection',
            )
            ? 'connection'
            : null;
    }
    return null;
  }

  bool _descending = false;
  String? _loading;
  String? _libraryTitle;
  PluginCancellation? _pending;
  PluginCancellation? _prefetchCancel;
  String? _prefetchedChapterId;
  SourceWork? _prefetchedChapter;
  String? _prefetchSession;
  Map<String, int> _positions = {};
  bool get _zh => HostStrings.locale.languageCode == 'zh';

  @override
  void initState() {
    super.initState();
    unawaited(_refreshProgress());
  }

  void _cancelPrefetch() {
    _prefetchCancel?.cancel();
    _prefetchCancel = null;
    _prefetchedChapterId = null;
    _prefetchedChapter = null;
    _prefetchSession = null;
  }

  void _scheduleChapterPrefetch(Map<String, int> positions) {
    if (!mounted ||
        ModalRoute.of(context)?.isCurrent == false ||
        _loading != null ||
        _readerSetup != null ||
        isWebManga(widget.description, widget.work)) {
      return;
    }
    final registry = widget.registry;
    final work = widget.work;
    final id = work.instanceId;
    if (isGlobalIncognitoEnabled(registry.store.preferences) ||
        registry.hidden(work) ||
        !widget.description.capabilities.supports('getWork') ||
        !SourceMediaPolicy(
          widget.description,
        ).allows('image', SourceMediaUse.preview)) {
      return;
    }
    final chapters = _chapters(work);
    final byId = {for (final chapter in chapters) chapter.id: chapter};
    final recent = positions.keys.where(byId.containsKey).firstOrNull;
    final target = byId[recent] ?? chapters.firstOrNull;
    if (target == null || target.id == work.id) return;
    final session = registry.browseSessionContext(id);
    if (_prefetchSession == session && _prefetchedChapterId == target.id) {
      return;
    }
    _cancelPrefetch();
    final cancel = _prefetchCancel = PluginCancellation();
    _prefetchSession = session;
    _prefetchedChapterId = target.id;
    unawaited(() async {
      try {
        final resolved = await registry.getWork(
          WorkRef(id, target.id),
          cancellation: cancel,
        );
        if (!mounted ||
            cancel.isCancelled ||
            !identical(_prefetchCancel, cancel) ||
            registry.browseSessionContext(id) != session ||
            registry.hidden(work) ||
            registry.hidden(resolved) ||
            resolved.instanceId != id ||
            resolved.id != target.id ||
            !resolved.mediaComplete ||
            !isMangaWork(resolved)) {
          if (identical(_prefetchCancel, cancel)) _cancelPrefetch();
          return;
        }
        _prefetchedChapter = resolved;
        _prefetchCancel = null;
      } catch (_) {
        if (identical(_prefetchCancel, cancel)) _cancelPrefetch();
      }
    }());
  }

  Future<void> _refreshProgress() async {
    final registry = widget.registry;
    final id = widget.work.instanceId;
    final session = registry.browseSessionContext(id);
    final positions = <String, int>{};
    String? title;
    try {
      if (_readerSetup != null || isWebManga(widget.description, widget.work)) {
        title = (await registry.localFavorites).find(widget.work.ref)?.title;
      }
      if (!isGlobalIncognitoEnabled(registry.store.preferences) &&
          registry.gallery.local(id)['recordHistory'] != false &&
          registry.gallery.display(id)['readerRememberProgress'] != false) {
        final account = await registry.readerAccount(id, widget.description);
        if (account != null) {
          final saved = ReaderProgressStore(registry.store.preferences);
          for (final row in saved.recent({id: account})) {
            positions[row.work] = row.index;
          }
        }
      }
    } catch (error) {
      if (mounted && session == registry.browseSessionContext(id)) {
        showWowToast(context, sourceError(error), tone: WowToastTone.error);
      }
    }
    if (mounted && session == registry.browseSessionContext(id)) {
      setState(() {
        _positions = positions;
        _libraryTitle = title;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && session == registry.browseSessionContext(id)) {
          _scheduleChapterPrefetch(positions);
        }
      });
    }
  }

  @override
  void deactivate() {
    _prefetchCancel?.cancel();
    super.deactivate();
  }

  @override
  void dispose() {
    _pending?.cancel();
    _cancelPrefetch();
    super.dispose();
  }

  Future<void> _readOnline() async {
    final registry = widget.registry;
    final work = widget.work;
    if (_loading != null || registry.hidden(work)) return;
    final session = registry.browseSessionContext(work.instanceId);
    setState(() => _loading = work.id);
    try {
      final auth = SourceAuthentication(registry);
      final flow = await auth.begin(
        work.instanceId,
        method: 'web',
        cancellation: _pending = PluginCancellation(),
      );
      if (!mounted ||
          ModalRoute.of(context)?.isCurrent != true ||
          registry.browseSessionContext(work.instanceId) != session ||
          registry.hidden(work)) {
        return;
      }
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) =>
              SourceLogin(work.instanceId, flow, workPage: work.pageUrl),
        ),
      );
      if (mounted &&
          registry.browseSessionContext(work.instanceId) == session) {
        await _refreshProgress();
      }
    } catch (error) {
      if (mounted) {
        showWowToast(context, sourceError(error), tone: WowToastTone.error);
      }
    } finally {
      _pending = null;
      if (mounted) setState(() => _loading = null);
    }
  }

  Future<void> _read(_Chapter chapter) async {
    if (_loading != null) return;
    final registry = widget.registry;
    final work = widget.work;
    final id = work.instanceId;
    final session = registry.browseSessionContext(id);
    final cancel = _pending = PluginCancellation();
    final route = ModalRoute.of(context);
    bool current() =>
        mounted &&
        route?.isCurrent != false &&
        registry.browseSessionContext(id) == session &&
        !registry.hidden(work);
    setState(() => _loading = chapter.id);
    MangaPerformanceTrace.record('manga_chapter_tap', sourceId: id);
    final chapterWatch = MangaPerformanceTrace.enabled
        ? (Stopwatch()..start())
        : null;
    try {
      final SourceWork resolved;
      final cached = _prefetchedChapter;
      if (chapter.id == work.id) {
        resolved = work;
      } else if (cached != null &&
          _prefetchedChapterId == chapter.id &&
          _prefetchSession == session) {
        resolved = cached;
        _prefetchedChapter = null;
        _prefetchedChapterId = null;
        _prefetchSession = null;
        MangaPerformanceTrace.record(
          'manga_chapter_prefetch_hit',
          sourceId: id,
          cacheHit: true,
        );
      } else {
        _cancelPrefetch();
        resolved = await registry.getWork(
          WorkRef(id, chapter.id),
          cancellation: cancel,
        );
      }
      if (!mounted || !current()) return;
      if (resolved.instanceId != id ||
          resolved.id != chapter.id ||
          !resolved.mediaComplete ||
          !isMangaWork(resolved) ||
          resolved.pageCount > resolved.assets.length ||
          registry.hidden(resolved) ||
          !resolved.mediaItems.every(
            (item) => SourceMediaPolicy(
              widget.description,
            ).forItem(item, SourceMediaUse.preview),
          )) {
        throw FormatException(_zh ? '该章节暂不可读' : 'Chapter unavailable');
      }
      if (chapterWatch != null) {
        MangaPerformanceTrace.record(
          'manga_chapter_ready',
          sourceId: id,
          count: resolved.assets.length,
          extraMs: chapterWatch.elapsedMilliseconds,
        );
      }
      await openGalleryViewer(context, registry, resolved, 0, resume: true);
      if (current()) await _refreshProgress();
    } catch (error) {
      if (mounted && current()) {
        showWowToast(context, sourceError(error), tone: WowToastTone.error);
      }
    } finally {
      if (mounted) setState(() => _loading = null);
      _pending = null;
    }
  }

  String _pages(int count) => _zh ? '$count 页' : '$count pages';

  @override
  Widget build(BuildContext context) {
    final registry = widget.registry;
    final work = widget.work;
    final theme = Theme.of(context);
    final chapters = _chapters(work);
    final setup = _readerSetup;
    final webBook = setup == null && isWebManga(widget.description, work);
    final byId = {for (final chapter in chapters) chapter.id: chapter};
    final recent = _positions.keys.where(byId.containsKey).firstOrNull;
    final next = byId[recent] ?? chapters.firstOrNull;
    final resume = recent == null
        ? (_zh ? '开始阅读' : 'Start reading')
        : (_zh ? '继续阅读' : 'Continue reading');
    final body = work.descriptionHtml ?? work.description ?? '';
    final canRead =
        widget.description.capabilities.supports('getWork') &&
        SourceMediaPolicy(
          widget.description,
        ).allows('image', SourceMediaUse.preview);
    final info = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          _libraryTitle ?? work.title,
          style: theme.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          [
            if (registry.store.metadata(work.instanceId)?.name case final name?)
              name,
            if (work.pageCount > 0) _pages(work.pageCount),
          ].join(' · '),
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
    final heroContent = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _mangaHeader(widget.cover, info),
        if (widget.creator case final author?) ...[
          const SizedBox(height: 12),
          author,
        ],
        const SizedBox(height: 12),
        GalleryRemoteActionBox(
          registry: registry,
          work: work,
          description: widget.description,
          busy: widget.busy,
          onFavoriteTap: widget.onFavoriteTap,
          onFavoriteLongPress: widget.onFavoriteLongPress,
          onActionCompleted: () => unawaited(_refreshProgress()),
        ),
        const SizedBox(height: 12),
        if (setup != null)
          FilledButton.icon(
            key: const ValueKey('manga-reader-setup'),
            onPressed: () =>
                context.push('${sourcePath(work.instanceId)}/settings/$setup'),
            icon: Icon(
              setup == 'connection' ? Icons.settings_outlined : Icons.login,
            ),
            label: Text(
              setup == 'connection'
                  ? (_zh ? '配置原生连接' : 'Configure native access')
                  : (_zh ? '登录后阅读' : 'Sign in to read'),
            ),
          )
        else if (webBook)
          FilledButton.icon(
            key: const ValueKey('manga-read-web'),
            onPressed: _loading == null && canRead ? _readOnline : null,
            icon: const Icon(Icons.menu_book_outlined),
            label: Text(_zh ? '打开网页版阅读' : 'Read on website'),
          )
        else
          FilledButton.icon(
            key: const ValueKey('manga-read'),
            style: FilledButton.styleFrom(minimumSize: const Size(48, 52)),
            onPressed: !canRead || next == null || _loading != null
                ? null
                : () => _read(next),
            icon: const Icon(Icons.auto_stories_outlined),
            label: Text(
              next == null || !canRead
                  ? (_zh ? '暂无可读章节' : 'No chapters available')
                  : resume,
            ),
          ),
        if (recent != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              '${next!.title} · ${_zh ? "第" : "Page "}${_positions[recent]! + 1}${_zh ? " 页" : ""}',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall,
            ),
          ),
        if (body.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 18),
            child: GalleryWorkBody(
              body,
              registry: registry,
              reference: work.ref,
              baseUrl: work.pageUrl,
            ),
          ),
        if (work.tags.isNotEmpty)
          Padding(padding: const EdgeInsets.only(top: 14), child: widget.tags),
      ],
    );

    Widget buildChapterTile(int zeroIndex) {
      final number = _descending ? chapters.length - zeroIndex : zeroIndex + 1;
      final chapter = chapters[number - 1];
      final lastPage = _positions[chapter.id];
      final label = [
        if (lastPage != null)
          _zh ? '读至第 ${lastPage + 1} 页' : 'Page ${lastPage + 1}',
        if (chapter.count != null) _pages(chapter.count!),
      ].join(' · ');
      return ListTile(
        key: ValueKey('manga-chapter-${chapter.id}'),
        contentPadding: EdgeInsets.zero,
        selected: chapter.id == recent,
        leading: Text(
          number.toString().padLeft(2, '0'),
          style: theme.textTheme.labelLarge,
        ),
        title: Text(chapter.title),
        subtitle: label.isEmpty ? null : Text(label),
        trailing: chapter.id == _loading
            ? const SizedBox.square(
                dimension: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.chevron_right),
        onTap: !canRead || _loading != null ? null : () => _read(chapter),
      );
    }

    Widget buildSetupNotice() => Text(
      setup == 'connection'
          ? (_zh
                ? '此来源需要应用授权。配置连接后，请在账号与授权中登录。'
                : 'This source requires app authorization. Configure the connection, then sign in.')
          : (_zh
                ? '登录后即可加载目录，在本机继续阅读。'
                : 'Sign in to load chapters and continue reading here.'),
    );

    Widget buildWebNotice() => Text(
      _zh
          ? '进度由网页保存。登录后可点右上角的书本图标返回本书。'
          : 'The website saves your place. After signing in, tap the book icon to return here.',
    );

    final tabs = widget.tabs;
    final commentsPane = widget.commentsPane;
    if (tabs != null && commentsPane != null) {
      final chaptersPane = Center(
        child: ConstrainedBox(
          constraints: _mangaConstraints,
          child: setup != null || webBook
              ? ListView(
                  key: const ValueKey('manga-detail'),
                  padding: const EdgeInsets.fromLTRB(18, 12, 18, 104),
                  children: [
                    if (setup != null) buildSetupNotice() else buildWebNotice(),
                  ],
                )
              : ListView.builder(
                  key: const ValueKey('manga-detail'),
                  padding: const EdgeInsets.fromLTRB(18, 6, 18, 104),
                  itemCount: chapters.length,
                  itemBuilder: (context, index) => buildChapterTile(index),
                ),
        ),
      );
      final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
      return NestedScrollView(
        headerSliverBuilder: (context, innerBoxIsScrolled) => [
          SliverToBoxAdapter(
            child: Center(
              child: ConstrainedBox(
                constraints: _mangaConstraints,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 64, 18, 12),
                  child: heroContent,
                ),
              ),
            ),
          ),
          SliverPersistentHeader(
            pinned: true,
            delegate: _MangaSectionTabHeader(
              tabs: tabs,
              chapterCount: chapters.length,
              commentCount: widget.commentCount,
              isZh: _zh,
              showSort: setup == null && !webBook && chapters.length > 1,
              descending: _descending,
              onToggleSort: () => setState(() => _descending = !_descending),
              textScale: textScale,
              tokens: WowDesignTokens.of(context),
              disableAnimations: MediaQuery.disableAnimationsOf(context),
            ),
          ),
        ],
        body: TabBarView(
          controller: tabs,
          children: [
            _RetainedWorkDetailPane(child: chaptersPane),
            commentsPane,
          ],
        ),
      );
    }

    return Center(
      child: ConstrainedBox(
        constraints: _mangaConstraints,
        child: ListView.builder(
          key: const ValueKey('manga-detail'),
          padding: _mangaInsets(false),
          itemCount: chapters.length + 1,
          itemBuilder: (context, index) {
            if (index == 0) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  heroContent,
                  const SizedBox(height: 20),
                  if (setup != null)
                    buildSetupNotice()
                  else if (webBook)
                    buildWebNotice()
                  else
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            _zh
                                ? '章节 · ${chapters.length}'
                                : 'Chapters · ${chapters.length}',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        if (chapters.length > 1)
                          IconButton(
                            key: const ValueKey('manga-sort'),
                            tooltip: _descending
                                ? (_zh ? '正序' : 'Oldest first')
                                : (_zh ? '倒序' : 'Newest first'),
                            onPressed: () =>
                                setState(() => _descending = !_descending),
                            icon: Icon(
                              _descending
                                  ? Icons.arrow_upward
                                  : Icons.arrow_downward,
                            ),
                          ),
                      ],
                    ),
                  const Divider(),
                ],
              );
            }
            return buildChapterTile(index - 1);
          },
        ),
      ),
    );
  }
}

class _MangaSectionTabHeader extends SliverPersistentHeaderDelegate {
  const _MangaSectionTabHeader({
    required this.tabs,
    required this.chapterCount,
    required this.commentCount,
    required this.isZh,
    required this.showSort,
    required this.descending,
    required this.onToggleSort,
    required this.textScale,
    required this.tokens,
    required this.disableAnimations,
  });

  final TabController tabs;
  final int chapterCount;
  final int? commentCount;
  final bool isZh;
  final bool showSort;
  final bool descending;
  final VoidCallback onToggleSort;
  final double textScale;
  final WowDesignTokens tokens;
  final bool disableAnimations;

  double get _height {
    final scaled = 26.0 + 18.0 * textScale.clamp(1.0, 2.0);
    return scaled > 46.0 ? scaled : 46.0;
  }

  @override
  double get minExtent => _height;

  @override
  double get maxExtent => _height;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    final pinned = overlapsContent || shrinkOffset > 0;
    final commentLabel = commentCount == null
        ? hostLabel('评论')
        : '${hostLabel('评论')} ${HostStrings.value(commentCount!)}';
    return DecoratedBox(
      decoration: BoxDecoration(
        color: tokens.canvas,
        border: Border(
          bottom: BorderSide(
            color: tokens.border.withValues(alpha: pinned ? 0.50 : 0.28),
            width: 0.6,
          ),
        ),
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: _mangaConstraints,
          child: AnimatedPadding(
            duration: disableAnimations
                ? Duration.zero
                : WowDesignTokens.fastMotion,
            curve: WowDesignTokens.outQuintEnter,
            padding: EdgeInsets.fromLTRB(pinned ? 64 : 18, 0, 12, 0),
            child: ListenableBuilder(
              listenable: tabs,
              builder: (context, _) => Row(
                children: [
                  Expanded(
                    child: WowEditorialTabStrip(
                      key: const ValueKey('manga-section-tabs'),
                      compact: true,
                      padding: EdgeInsets.zero,
                      items: [
                        WowScopeItem(
                          id: 'chapters',
                          label: isZh
                              ? '章节 · $chapterCount'
                              : 'Chapters · $chapterCount',
                        ),
                        WowScopeItem(id: 'comments', label: commentLabel),
                      ],
                      selectedId: tabs.index == 1 ? 'comments' : 'chapters',
                      onSelected: (id) =>
                          tabs.animateTo(id == 'comments' ? 1 : 0),
                    ),
                  ),
                  if (showSort && tabs.index == 0)
                    IconButton(
                      key: const ValueKey('manga-sort'),
                      visualDensity: VisualDensity.compact,
                      tooltip: descending
                          ? (isZh ? '正序' : 'Oldest first')
                          : (isZh ? '倒序' : 'Newest first'),
                      onPressed: onToggleSort,
                      icon: Icon(
                        descending ? Icons.arrow_upward : Icons.arrow_downward,
                        size: 20,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  bool shouldRebuild(covariant _MangaSectionTabHeader oldDelegate) =>
      oldDelegate.tabs != tabs ||
      oldDelegate.chapterCount != chapterCount ||
      oldDelegate.commentCount != commentCount ||
      oldDelegate.isZh != isZh ||
      oldDelegate.showSort != showSort ||
      oldDelegate.descending != descending ||
      oldDelegate.textScale != textScale ||
      oldDelegate.tokens != tokens ||
      oldDelegate.disableAnimations != disableAnimations;
}
