import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../plugins/plugin_runtime.dart';
import '../../plugins/source_registry.dart';
import '../../shared/widgets/gallery_options_sheet.dart';
import '../../shared/widgets/gallery_panels.dart';
import '../../shared/widgets/wow_components.dart';
import '../../shared/widgets/wow_containers.dart';
import '../../shared/widgets/wow_hierarchy_rails.dart';
import '../../shared/widgets/wow_toast.dart';
import 'gallery_browse_display.dart';
import 'gallery_catalog.dart' show galleryDate;
import 'gallery_controls.dart' show GalleryDisplaySection;
import 'gallery_detail_preview.dart';
import 'gallery_episode_picker.dart';
import 'gallery_grid.dart';
import 'source_widgets.dart';

/// Bilibili-style slim horizontal entry bar for a series, pool, or collection.
/// Tapping opens [showGallerySeriesSheet] instead of navigating to a separate
/// standalone series page.
class GallerySeriesBannerBar extends StatelessWidget {
  const GallerySeriesBannerBar({
    required this.title,
    required this.onTap,
    this.badgeText,
    this.trailingLabel,
    this.icon = Icons.collections_bookmark_outlined,
    this.leadingKey,
    super.key,
  });

  final String title;
  final VoidCallback onTap;
  final String? badgeText;
  final String? trailingLabel;
  final IconData icon;
  final Key? leadingKey;

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tokens = WowDesignTokens.of(context);
    final isZh = HostStrings.locale.languageCode == 'zh';
    final effectiveTrailing = trailingLabel ?? (isZh ? '查看全部' : 'View all');
    final displayTitle = sourcePlainText(title).trim();

    return Semantics(
      button: true,
      label: [
        displayTitle.isEmpty ? ht('hSeries522') : displayTitle,
        if (badgeText != null && badgeText!.isNotEmpty) badgeText!,
        effectiveTrailing,
      ].join(' · '),
      child: GalleryPanel(
        key: leadingKey,
        radius: WowDesignTokens.controlRadius,
        backgroundColor: tokens.subtle,
        borderColor: tokens.border.withValues(alpha: 0.65),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(WowDesignTokens.controlRadius),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                children: [
                  Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: scheme.primary.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(icon, size: 16, color: scheme.primary),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Row(
                      children: [
                        Flexible(
                          child: Text(
                            displayTitle.isEmpty
                                ? ht('hSeries522')
                                : displayTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: tokens.text,
                            ),
                          ),
                        ),
                        if (badgeText != null && badgeText!.isNotEmpty) ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: scheme.primaryContainer.withValues(
                                alpha: 0.52,
                              ),
                              borderRadius: BorderRadius.circular(
                                WowDesignTokens.pillRadius,
                              ),
                            ),
                            child: Text(
                              badgeText!,
                              maxLines: 1,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: scheme.primary,
                                fontWeight: FontWeight.w600,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        effectiveTrailing,
                        maxLines: 1,
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: tokens.muted,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(width: 2),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 18,
                        color: tokens.muted,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Opens a unified bottom sheet for a series / pool / ordered collection.
/// Reuses [SourceWorkSliver.mixed] (defaulting to `list` layout) and
/// [GalleryOptionsButton.declarative] bound to `hostDisplay('series')`.
Future<void> showGallerySeriesSheet(
  BuildContext context, {
  required SourceRegistry registry,
  required String instanceId,
  required String seriesId,
  String? title,
  SourceDescription? description,
  WorkRef? currentWorkRef,
  GalleryEpisodeDirectory? episodeDirectory,
  ValueChanged<SourceWork>? onSelectWork,
}) => showWowActionSheet<void>(
  context: context,
  showDragHandle: true,
  builder: (sheetContext) => FractionallySizedBox(
    heightFactor: 0.82,
    child: SafeArea(
      top: false,
      child: _GallerySeriesSheet(
        registry: registry,
        instanceId: instanceId,
        seriesId: seriesId,
        initialTitle: title,
        initialDescription: description,
        currentWorkRef: currentWorkRef,
        routeEpisodeDirectory: episodeDirectory,
        onSelectWork: onSelectWork,
      ),
    ),
  ),
);

class _GallerySeriesSheet extends StatefulWidget {
  const _GallerySeriesSheet({
    required this.registry,
    required this.instanceId,
    required this.seriesId,
    this.initialTitle,
    this.initialDescription,
    this.currentWorkRef,
    this.routeEpisodeDirectory,
    this.onSelectWork,
  });

  final SourceRegistry registry;
  final String instanceId;
  final String seriesId;
  final String? initialTitle;
  final SourceDescription? initialDescription;
  final WorkRef? currentWorkRef;
  final GalleryEpisodeDirectory? routeEpisodeDirectory;
  final ValueChanged<SourceWork>? onSelectWork;

  @override
  State<_GallerySeriesSheet> createState() => _GallerySeriesSheetState();
}

class _GallerySeriesSheetState extends State<_GallerySeriesSheet> {
  final _scroll = ScrollController();
  late final String _sessionContext = widget.registry.browseSessionContext(
    widget.instanceId,
  );
  PluginCancellation? _cancellation;
  SourceDescription? _description;
  Map<String, dynamic> _series = const {};
  final List<SourceWork> _works = [];
  final Set<String> _workIds = {};
  final List<Map<String, dynamic>> _rawRecords = [];
  List<Map<String, dynamic>> _sections = const [];
  String? _selectedSectionId;
  Map<String, dynamic> _activeSectionParams = const {};
  final List<Map<String, dynamic>> _fallbackEntries = [];
  dynamic _cursor;
  bool _loading = false;
  bool _loadingMore = false;
  bool _watching = false;
  Object? _error;

  GalleryEpisodeDirectory? get _effectiveDirectory {
    if (widget.routeEpisodeDirectory != null) {
      return widget.routeEpisodeDirectory;
    }
    if (_rawRecords.isEmpty) return null;
    final dir = GalleryEpisodeDirectory(
      widget.instanceId,
      _sessionContext,
      _rawRecords,
    );
    return dir;
  }

  @override
  void initState() {
    super.initState();
    _description =
        widget.initialDescription ??
        widget.registry.cachedDescription(widget.instanceId);
    _scroll.addListener(_onScroll);
    unawaited(_load());
  }

  @override
  void dispose() {
    _cancellation?.cancel(reason: PluginCancellationReason.disposed);
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scroll.hasClients || _loading || _loadingMore || _cursor == null) {
      return;
    }
    if (_scroll.position.extentAfter < 500) {
      unawaited(_load(more: true));
    }
  }

  bool get _sessionCurrent =>
      mounted &&
      widget.registry.browseSessionContext(widget.instanceId) ==
          _sessionContext;

  Future<void> _load({
    bool more = false,
    String? sectionId,
    Map<String, dynamic>? sectionParams,
  }) async {
    if (more && (_cursor == null || _loadingMore || _loading)) return;
    _cancellation?.cancel();
    final token = _cancellation = PluginCancellation();
    final effectiveParams = sectionParams ?? _activeSectionParams;
    setState(() {
      if (more) {
        _loadingMore = true;
      } else {
        _loading = true;
        _error = null;
        if (sectionId != null) {
          _selectedSectionId = sectionId;
          _activeSectionParams = Map<String, dynamic>.from(effectiveParams);
        }
      }
    });
    try {
      if (_description == null) {
        final instance = widget.registry.store.findOrNull(widget.instanceId);
        if (instance != null) {
          _description = await widget.registry.describe(instance);
          if (!_sessionCurrent) return;
        }
      }
      var result = await widget.registry.call(widget.instanceId, 'series', {
        'id': widget.seriesId,
        ...effectiveParams,
        if (more) 'cursor': _cursor,
      }, cancellation: token);
      if (!_sessionCurrent || !identical(_cancellation, token)) return;
      var presentedSeries = widget.registry.presentUi(
        widget.instanceId,
        jsonMap(result['series']),
      );
      var rawItems = jsonMaps(result['items']);
      var rawRecords = jsonMaps(result['records']);
      final sections = [
        for (final record in rawRecords)
          if (record['kind'] == 'orderedCollection')
            widget.registry.presentUi(widget.instanceId, record),
      ];
      final initialWorkRecords = rawRecords
          .where(
            (r) => r['kind'] == 'orderedEntry' && r['contentType'] == 'work',
          )
          .toList();
      Map<String, dynamic> header = presentedSeries;
      if (header.isEmpty) {
        final orderedHeader = rawRecords
            .where((r) => r['kind'] == 'orderedHeader')
            .firstOrNull;
        if (orderedHeader != null) {
          header = widget.registry.presentUi(widget.instanceId, orderedHeader);
        }
      }

      // Two-stage ordered collections (e.g. Bilibili UGC seasons) return
      // `orderedCollection` section descriptors on the initial call and only
      // return episode works when called again with the section's parameters.
      if (!more &&
          sectionParams == null &&
          rawItems.isEmpty &&
          initialWorkRecords.isEmpty &&
          sections.isNotEmpty) {
        final firstSection = sections.first;
        final nextSectionId = '${firstSection['id'] ?? ''}';
        final nextParams = jsonMap(firstSection['parameters']);
        _sections = sections;
        _selectedSectionId = nextSectionId;
        _activeSectionParams = Map<String, dynamic>.from(nextParams);
        if (header.isEmpty) {
          header = firstSection;
        }
        result = await widget.registry.call(widget.instanceId, 'series', {
          'id': widget.seriesId,
          ...nextParams,
        }, cancellation: token);
        if (!_sessionCurrent || !identical(_cancellation, token)) return;
        presentedSeries = widget.registry.presentUi(
          widget.instanceId,
          jsonMap(result['series']),
        );
        if (presentedSeries.isNotEmpty) header = presentedSeries;
        rawItems = jsonMaps(result['items']);
        rawRecords = jsonMaps(result['records']);
        if (header.isEmpty) {
          final nextHeader = rawRecords
              .where(
                (r) =>
                    r['kind'] == 'orderedHeader' ||
                    r['kind'] == 'orderedCollection',
              )
              .firstOrNull;
          if (nextHeader != null) {
            header = widget.registry.presentUi(widget.instanceId, nextHeader);
          }
        }
      } else if (!more && sectionParams == null && sections.isNotEmpty) {
        _sections = sections;
      }

      if (!more) {
        _works.clear();
        _workIds.clear();
        _rawRecords.clear();
        _fallbackEntries.clear();
      }
      _rawRecords.addAll(rawRecords);

      for (final item in rawItems) {
        final id = '${item['id'] ?? ''}';
        if (id.isNotEmpty && _workIds.add(id)) {
          _works.add(SourceWork.fromJson(widget.instanceId, item));
        }
      }
      for (final record in rawRecords) {
        if (record['kind'] == 'orderedEntry') {
          if (record['contentType'] == 'work') {
            final workMap = jsonMap(record['work']);
            final id = '${workMap['id'] ?? ''}';
            if (id.isNotEmpty && _workIds.add(id)) {
              _works.add(SourceWork.fromJson(widget.instanceId, workMap));
            }
          } else {
            _fallbackEntries.add(
              widget.registry.presentUi(widget.instanceId, record),
            );
          }
        }
      }

      setState(() {
        if (header.isNotEmpty) _series = header;
        _cursor = result['cursor'];
        _error = null;
      });
    } catch (error) {
      if (!_sessionCurrent || !identical(_cancellation, token)) return;
      setState(() => _error = error);
    } finally {
      if (mounted && identical(_cancellation, token)) {
        setState(() {
          _loading = false;
          _loadingMore = false;
        });
      }
    }
  }

  Future<void> _toggleWatch() async {
    if (_watching || _series['id'] == null) return;
    setState(() => _watching = true);
    try {
      await widget.registry.call(widget.instanceId, 'watchSeries', {
        'id': _series['id'],
        'value': _series['isWatched'] != true,
      });
      await _load();
    } catch (error) {
      if (mounted) {
        showWowToast(context, sourceError(error), tone: WowToastTone.error);
      }
    } finally {
      if (mounted) setState(() => _watching = false);
    }
  }

  void _openWork(
    BuildContext sheetContext,
    SourceWork work,
    GalleryDetailRouteData data,
  ) {
    final directory = _effectiveDirectory;
    final routeData = directory?.canOpen(widget.registry, work.ref) == true
        ? GalleryDetailRouteData(
            sequence: data.sequence,
            preview: data.preview,
            transition: data.transition,
            videoHandoff: data.videoHandoff,
            initialAssetId: data.initialAssetId,
            episodeDirectory: directory,
            playSelectedEpisode: work.type == 'video',
          )
        : data;
    if (widget.onSelectWork != null) {
      routeData.transition?.dispose();
      routeData.videoHandoff?.close();
      Navigator.of(sheetContext).pop();
      widget.onSelectWork!(work);
    } else {
      final router = GoRouter.of(sheetContext);
      Navigator.of(sheetContext).pop();
      router.push(workPath(work.ref), extra: routeData);
    }
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tokens = WowDesignTokens.of(context);
    final isZh = HostStrings.locale.languageCode == 'zh';
    final title = sourcePlainText(
      '${_series['title'] ?? widget.initialTitle ?? ht('hSeries522')}',
    ).trim();
    final coverUrl = _series['coverUrl'];
    final coverResource = _series['coverResource'];
    final count = _series['count'];
    final updatedAt = _series['updatedAt'];
    final canWatch =
        _description?.capabilities.supports('watchSeries') == true &&
        _series['id'] != null;

    return ListenableBuilder(
      listenable: Listenable.merge([
        widget.registry.gallery,
        widget.registry.store,
      ]),
      builder: (context, _) {
        final hostOverrides = widget.registry.gallery.hostDisplayOverrides(
          'series',
        );
        final seriesDisplay = {
          ...widget.registry.gallery.hostDisplay('series'),
          if (!hostOverrides.containsKey('layout')) 'layout': 'list',
        };
        final visibleWorks = _works
            .map(widget.registry.gallery.present)
            .where((w) => !widget.registry.hidden(w))
            .toList();

        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 8, 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  if (coverUrl != null) ...[
                    Container(
                      width: 48,
                      height: 62,
                      decoration: BoxDecoration(
                        color: tokens.subtle,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: tokens.border.withValues(alpha: 0.6),
                          width: 0.6,
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: SourceImage(
                        registry: widget.registry,
                        ref: AssetRef(
                          WorkRef(
                            widget.instanceId,
                            'series-${widget.seriesId}',
                          ),
                          'cover',
                          quality: 'thumbnail',
                        ),
                        asset: {
                          'thumbnailUrl': coverUrl,
                          'thumbnailResource': coverResource,
                        },
                        fit: BoxFit.cover,
                      ),
                    ),
                    const SizedBox(width: 12),
                  ] else ...[
                    Container(
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(
                        color: scheme.primary.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(9),
                      ),
                      child: Icon(
                        Icons.collections_bookmark_outlined,
                        size: 18,
                        color: scheme.primary,
                      ),
                    ),
                    const SizedBox(width: 10),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          title.isEmpty ? ht('hSeries522') : title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: tokens.text,
                          ),
                        ),
                        if (count != null ||
                            updatedAt != null ||
                            visibleWorks.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Wrap(
                              spacing: 6,
                              runSpacing: 4,
                              children: [
                                WowStatusBadge(
                                  label: ht('hWorks13', [
                                    count ?? visibleWorks.length,
                                  ]),
                                  color: scheme.primary,
                                ),
                                if (updatedAt != null)
                                  WowStatusBadge(
                                    label: ht('hUpdated219', [
                                      galleryDate(updatedAt),
                                    ]),
                                    color: tokens.muted,
                                  ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                  GalleryOptionsButton.declarative(
                    spec: GalleryOptionsSpec(
                      sections: [
                        GalleryOptionsSectionSpec(
                          id: 'display',
                          label: ht('rDisplay566'),
                          icon: Icons.palette_outlined,
                          builder: (_, _) => Column(
                            children: [
                              GalleryBrowseDisplay.host(
                                widget.registry,
                                'series',
                                sections: const [
                                  GalleryDisplaySection.layout,
                                  GalleryDisplaySection.cards,
                                ],
                              ),
                              ListTile(
                                subtitle: Text(
                                  isZh
                                      ? '系列弹窗默认列表视图，设置独立于站点浏览页保存'
                                      : 'Series sheets default to list view and save separately from browse pages.',
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: MaterialLocalizations.of(
                      context,
                    ).closeButtonTooltip,
                    constraints: const BoxConstraints(
                      minWidth: 48,
                      minHeight: 48,
                    ),
                    onPressed: () => Navigator.of(context).pop(),
                    icon: Icon(Icons.close_rounded, color: tokens.muted),
                  ),
                ],
              ),
            ),
            if (canWatch)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: FilledButton.tonalIcon(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(48, 40),
                      shape: const StadiumBorder(),
                    ),
                    onPressed: _watching ? null : _toggleWatch,
                    icon: Icon(
                      _series['isWatched'] == true
                          ? Icons.notifications_off_outlined
                          : Icons.notifications_active_outlined,
                      size: 16,
                    ),
                    label: Text(
                      _series['isWatched'] == true
                          ? ht('hStopFollowingUpdates399')
                          : ht('hFollowUpdates673'),
                    ),
                  ),
                ),
              ),
            if (_sections.length > 1)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: WowSubScopeRail(
                    key: const ValueKey('series-section-rail'),
                    compact: true,
                    padding: EdgeInsets.zero,
                    items: [
                      for (final section in _sections)
                        WowScopeItem(
                          id: '${section['id'] ?? ''}',
                          label: sourcePlainText(
                            '${section['title'] ?? section['id'] ?? ''}',
                          ).trim(),
                        ),
                    ],
                    selectedId: _selectedSectionId,
                    onSelected: (id) {
                      if (id == _selectedSectionId) return;
                      final target = _sections
                          .where((s) => '${s['id'] ?? ''}' == id)
                          .firstOrNull;
                      if (target == null) return;
                      unawaited(
                        _load(
                          sectionId: id,
                          sectionParams: jsonMap(target['parameters']),
                        ),
                      );
                    },
                  ),
                ),
              ),
            Divider(
              height: 0.6,
              thickness: 0.6,
              color: tokens.border.withValues(alpha: 0.55),
            ),
            Expanded(
              child: _loading && visibleWorks.isEmpty
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null &&
                        visibleWorks.isEmpty &&
                        _fallbackEntries.isEmpty
                  ? SourceFailure(_error!, retry: () => unawaited(_load()))
                  : visibleWorks.isEmpty && _fallbackEntries.isEmpty
                  ? WowEmptyState(
                      icon: Icons.collections_bookmark_outlined,
                      title: ht('hSeries522'),
                    )
                  : visibleWorks.isEmpty
                  ? ListView.separated(
                      controller: _scroll,
                      padding: EdgeInsets.fromLTRB(
                        12,
                        8,
                        12,
                        MediaQuery.paddingOf(context).bottom + 16,
                      ),
                      itemCount: _fallbackEntries.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 6),
                      itemBuilder: (context, index) {
                        final entry = _fallbackEntries[index];
                        final entryTitle = sourcePlainText(
                          '${entry['title'] ?? entry['id'] ?? ''}',
                        ).trim();
                        final notice = sourcePlainText(
                          '${entry['notice'] ?? ''}',
                        ).trim();
                        return GalleryPanel(
                          radius: WowDesignTokens.controlRadius,
                          child: ListTile(
                            title: Text(
                              entryTitle.isEmpty
                                  ? ht('hSeries522')
                                  : entryTitle,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: notice.isEmpty ? null : Text(notice),
                          ),
                        );
                      },
                    )
                  : CustomScrollView(
                      controller: _scroll,
                      slivers: [
                        SourceWorkSliver.mixed(
                          widget.registry,
                          visibleWorks,
                          previewContext: _sessionContext,
                          displayOverride: seriesDisplay,
                          loadedWorks: () => visibleWorks,
                          workNavigate: (work, data) =>
                              _openWork(context, work, data),
                          cardWrapper: (work, child) {
                            final isCurrent =
                                widget.currentWorkRef != null &&
                                work.ref == widget.currentWorkRef;
                            if (!isCurrent) return child;
                            return DecoratedBox(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(
                                  WowDesignTokens.controlRadius,
                                ),
                                border: Border.all(
                                  color: scheme.primary,
                                  width: 1.5,
                                ),
                              ),
                              position: DecorationPosition.foreground,
                              child: child,
                            );
                          },
                        ),
                        if (_loadingMore)
                          const SliverToBoxAdapter(
                            child: Padding(
                              padding: EdgeInsets.all(16),
                              child: Center(child: CircularProgressIndicator()),
                            ),
                          )
                        else if (_error != null)
                          SliverToBoxAdapter(
                            child: SourceFailure(
                              _error!,
                              retry: () => unawaited(_load(more: true)),
                            ),
                          ),
                        SliverToBoxAdapter(
                          child: SizedBox(
                            height: MediaQuery.paddingOf(context).bottom + 16,
                          ),
                        ),
                      ],
                    ),
            ),
          ],
        );
      },
    );
  }
}
