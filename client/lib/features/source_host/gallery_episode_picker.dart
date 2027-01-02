import '../../shared/widgets/gallery_options_sheet.dart';
import '../../shared/widgets/wow_containers.dart';
import 'package:flutter/material.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../core/design_tokens.dart';
import '../../shared/widgets/gallery_panels.dart';
import '../../core/host_strings.dart';
import '../../plugins/source_registry.dart';
import '../../plugins/plugin_runtime.dart';
import 'gallery_browse_display.dart';
import 'gallery_controls.dart' show GalleryDisplaySection;
import 'gallery_grid.dart';
import 'gallery_series_sheet.dart' show GallerySeriesBannerBar;
import 'gallery_video.dart' show galleryVideoAvailable;
import 'source_widgets.dart';

/// The accepted entries of one ordered season or section, bound to its source
/// session. Opening an entry still loads the full work with getWork.
class GalleryEpisodeDirectory {
  GalleryEpisodeDirectory(
    this.instanceId,
    this._session,
    Iterable<Map<String, dynamic>> records,
  ) : _episodes = _episodeWorks(instanceId, records);

  final String instanceId, _session;
  final List<SourceWork> _episodes;

  static List<SourceWork> _episodeWorks(
    String instanceId,
    Iterable<Map<String, dynamic>> records,
  ) {
    final seen = <String>{};
    final episodes = <SourceWork>[];
    for (final record in records) {
      if (record['kind'] != 'orderedEntry' || record['contentType'] != 'work') {
        continue;
      }
      final data = jsonMap(record['work']);
      final id = data['id'];
      if (data['type'] == 'video' &&
          id is String &&
          id.isNotEmpty &&
          seen.add(id)) {
        episodes.add(SourceWork.fromJson(instanceId, data));
      }
    }
    return episodes;
  }

  bool _current(SourceRegistry registry, String instance) =>
      instanceId == instance &&
      !registry.accountNeedsLogin(instanceId) &&
      registry.browseSessionContext(instanceId) == _session;

  bool canOpen(SourceRegistry registry, WorkRef ref) =>
      _current(registry, ref.instanceId) &&
      _episodes.any(
        (episode) =>
            episode.id == ref.id &&
            !registry.hidden(registry.gallery.present(episode)),
      );

  List<SourceWork> visibleFor(SourceRegistry registry, WorkRef current) =>
      canOpen(registry, current)
      ? _episodes
            .map(registry.gallery.present)
            .where((episode) => !registry.hidden(episode))
            .toList()
      : const [];
}

/// Resolve only declared parts, in source order. A gallery of unrelated
/// attachments must never become a playlist just because it contains videos.
List<int> galleryVideoParts(SourceWork work) {
  try {
    final sequence = work.playbackSequence;
    if (sequence == null || sequence.assetIds.length < 2) return const [];
    final assets = work.assets;
    final indexes = {
      for (var i = 0; i < assets.length; i++)
        SourceMediaItem.fromJson(assets[i]).id: i,
    };
    return [for (final id in sequence.assetIds) indexes[id]!];
  } on FormatException {
    return const [];
  }
}

typedef FullscreenVideoChoice = ({SourceWork work, int index});

/// Keeps the current video mounted until a valid choice is ready. Outside
/// taps, Back and tapping the current item dismiss without a selection.
Future<FullscreenVideoChoice?> showFullscreenEpisodes(
  BuildContext context, {
  required SourceRegistry registry,
  required SourceWork work,
  required int index,
  GalleryEpisodeDirectory? directory,
}) => Navigator.of(context).push(
  galleryPlayerPanel<FullscreenVideoChoice>(
    context,
    (_) => _FullscreenEpisodes(registry, work, index, directory),
  ),
);

class _FullscreenEpisodes extends StatefulWidget {
  const _FullscreenEpisodes(
    this.registry,
    this.work,
    this.index,
    this.directory,
  );
  final SourceRegistry registry;
  final SourceWork work;
  final int index;
  final GalleryEpisodeDirectory? directory;
  @override
  State<_FullscreenEpisodes> createState() => _FullscreenEpisodesState();
}

class _FullscreenEpisodesState extends State<_FullscreenEpisodes> {
  PluginCancellation? _read;
  String? _loading;
  Object? _error;
  @override
  void dispose() {
    _read?.cancel(reason: PluginCancellationReason.disposed);
    super.dispose();
  }

  Future<void> _open(WorkRef ref) async {
    final registry = widget.registry;
    final directory = widget.directory!;
    if (_read != null || !directory.canOpen(registry, ref)) return;
    final read = _read = PluginCancellation();
    setState(() {
      _loading = ref.id;
      _error = null;
    });
    bool current() =>
        mounted &&
        ModalRoute.of(context)?.isCurrent == true &&
        identical(_read, read);
    try {
      var work = await registry.getWork(ref, cancellation: read);
      if (!current()) return;
      void validate(SourceWork work) {
        if (work.instanceId != ref.instanceId ||
            work.id != ref.id ||
            !directory.canOpen(registry, ref) ||
            registry.hidden(registry.gallery.present(work))) {
          throw PluginExecutionException(
            ht('rSourceOrAccountChangedReopenTheVideo264'),
            code: 'auth_changed',
          );
        }
      }

      validate(work);
      if (!work.mediaComplete) {
        work = await registry.completeMedia(work);
        if (!mounted || !current()) return;
        validate(work);
      }
      if (!mounted) return;
      final parts = galleryVideoParts(work);
      final index = parts.isEmpty
          ? work.assets.indexWhere(
              (a) =>
                  galleryVideoAvailable(registry, a) &&
                  !SourceMediaItem.fromJson(a).loop,
            )
          : parts.first;
      if (index < 0 || !galleryVideoAvailable(registry, work.assets[index])) {
        throw PluginExecutionException(
          ht('rThisVideoFormatCannotBePlayedYet120'),
          code: 'unsupported',
        );
      }
      Navigator.pop(context, (work: work, index: index));
    } catch (error) {
      if (current()) setState(() => _error = error);
    } finally {
      if (mounted) {
        setState(() {
          _read = null;
          _loading = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final registry = widget.registry;
    final work = widget.work;
    final parts = galleryVideoParts(work);
    final scheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: Listenable.merge([registry.store, registry.gallery]),
      builder: (context, _) {
        final episodes =
            widget.directory?.visibleFor(registry, work.ref) ??
            const <SourceWork>[];
        final showParts = parts.contains(widget.index);
        final grouped = showParts && episodes.length > 1;
        return DecoratedBox(
          decoration: BoxDecoration(
            color: const Color(0xEB13161D),
            border: Border(
              left: BorderSide(
                color: Colors.white.withValues(alpha: 0.14),
                width: 0.8,
              ),
            ),
          ),
          child: SafeArea(
            left: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 8, 10),
                  child: Row(
                    children: [
                      Container(
                        width: 28,
                        height: 28,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Icon(
                          Icons.playlist_play_rounded,
                          size: 18,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          ht('hVideoEpisodes'),
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(
                                color: Colors.white,
                                fontWeight: FontWeight.w700,
                              ),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(
                            WowDesignTokens.pillRadius,
                          ),
                        ),
                        child: Text(
                          HostStrings.number(
                            (showParts ? parts.length : 0) +
                                (episodes.length > 1 ? episodes.length : 0),
                          ),
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(
                                color: Colors.white70,
                                fontWeight: FontWeight.w600,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                        ),
                      ),
                      IconButton(
                        tooltip: MaterialLocalizations.of(
                          context,
                        ).closeButtonTooltip,
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(
                          Icons.close_rounded,
                          color: Colors.white70,
                        ),
                      ),
                    ],
                  ),
                ),
                Divider(
                  height: 0.6,
                  thickness: 0.6,
                  color: Colors.white.withValues(alpha: 0.12),
                ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(
                      sourceError(_error!),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: scheme.error),
                    ),
                  ),
                Expanded(
                  child: ListView.separated(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    itemCount:
                        (showParts ? parts.length : 0) +
                        (episodes.length > 1 ? episodes.length : 0) +
                        (grouped ? 2 : 0),
                    separatorBuilder: (_, __) => const SizedBox(height: 4),
                    itemBuilder: (context, position) {
                      if (grouped &&
                          (position == 0 || position == parts.length + 1)) {
                        final local = position == 0;
                        return Padding(
                          padding: const EdgeInsets.fromLTRB(6, 10, 6, 4),
                          child: Text(
                            '${ht(local ? 'hVideoParts' : 'hVideoEpisodes')} · ${local ? parts.length : episodes.length}',
                            style: Theme.of(context).textTheme.labelMedium
                                ?.copyWith(
                                  color: Colors.white70,
                                  fontWeight: FontWeight.w600,
                                ),
                          ),
                        );
                      }
                      final row = !grouped
                          ? position
                          : position - (position <= parts.length ? 1 : 2);
                      final isPart = showParts && row < parts.length;
                      final index = isPart
                          ? parts[row]
                          : row - (showParts ? parts.length : 0);
                      final episode = isPart ? null : episodes[index];
                      final selected = isPart
                          ? index == widget.index
                          : episode!.id == work.id;
                      final title = isPart
                          ? '${work.assets[index]['title'] ?? ''}'
                          : sourcePlainText(episode!.title);
                      final number = isPart ? 'P${row + 1}' : '${index + 1}';
                      return Material(
                        color: selected
                            ? scheme.primary.withValues(alpha: 0.22)
                            : Colors.white.withValues(alpha: 0.05),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                          side: BorderSide(
                            color: selected
                                ? scheme.primary.withValues(alpha: 0.72)
                                : Colors.white.withValues(alpha: 0.08),
                            width: selected ? 1.0 : 0.6,
                          ),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          key: ValueKey((
                            isPart ? 'fullscreen-part' : 'fullscreen-episode',
                            isPart
                                ? '${work.assets[index]['id']}'
                                : episode!.id,
                          )),
                          onTap: _read != null
                              ? null
                              : () {
                                  if (selected) {
                                    Navigator.pop(context);
                                  } else if (isPart) {
                                    Navigator.pop(context, (
                                      work: work,
                                      index: index,
                                    ));
                                  } else {
                                    _open(episode!.ref);
                                  }
                                },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 10,
                            ),
                            child: Row(
                              children: [
                                Container(
                                  constraints: const BoxConstraints(
                                    minWidth: 34,
                                    minHeight: 28,
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                  ),
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: selected
                                        ? scheme.primary.withValues(alpha: 0.28)
                                        : Colors.white.withValues(alpha: 0.1),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Text(
                                    number,
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelSmall
                                        ?.copyWith(
                                          color: selected
                                              ? Colors.white
                                              : Colors.white70,
                                          fontWeight: FontWeight.w700,
                                          fontFeatures: const [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    title.isEmpty
                                        ? (isPart
                                              ? ht('hVideoParts')
                                              : episode!.id)
                                        : title,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodyMedium
                                        ?.copyWith(
                                          color: selected
                                              ? Colors.white
                                              : Colors.white.withValues(
                                                  alpha: 0.9,
                                                ),
                                          fontWeight: selected
                                              ? FontWeight.w600
                                              : FontWeight.w400,
                                        ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                if (episode != null && episode.id == _loading)
                                  const SizedBox.square(
                                    dimension: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                else if (selected)
                                  grouped && !isPart
                                      ? Icon(
                                          Icons.check_rounded,
                                          size: 18,
                                          color: scheme.primary,
                                        )
                                      : _PlayingEqualizerIcon(
                                          color: scheme.primary,
                                          size: 16,
                                        ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class GalleryEpisodePicker extends StatefulWidget {
  const GalleryEpisodePicker({
    super.key,
    required this.registry,
    required this.directory,
    required this.episodes,
    required this.current,
    required this.onSelect,
  });

  final SourceRegistry registry;
  final GalleryEpisodeDirectory directory;
  final List<SourceWork> episodes;
  final WorkRef current;
  final ValueChanged<WorkRef> onSelect;

  @override
  State<GalleryEpisodePicker> createState() => _GalleryEpisodePickerState();
}

class _GalleryEpisodePickerState extends State<GalleryEpisodePicker> {
  Future<void> _showAll() async {
    final registry = widget.registry;
    final directory = widget.directory;
    final current = widget.current;
    final picked = await showWowActionSheet<WorkRef>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => ListenableBuilder(
        listenable: Listenable.merge([registry.store, registry.gallery]),
        builder: (sheetContext, _) => FractionallySizedBox(
          heightFactor: .78,
          child: SafeArea(
            top: false,
            child: _EpisodeSheetBody(
              registry: registry,
              episodes: directory.visibleFor(registry, current),
              current: current,
            ),
          ),
        ),
      ),
    );
    if (mounted && picked != null && picked.id != current.id) {
      widget.onSelect(picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    final currentPos = widget.episodes.indexWhere(
      (episode) => episode.id == widget.current.id,
    );
    final isZh = HostStrings.locale.languageCode == 'zh';
    final badge = currentPos >= 0
        ? '${HostStrings.number(currentPos + 1)} / ${HostStrings.number(widget.episodes.length)}'
        : HostStrings.number(widget.episodes.length);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: GallerySeriesBannerBar(
        leadingKey: const ValueKey('detail-episode-show-all'),
        title: ht('hVideoEpisodes'),
        badgeText: badge,
        icon: Icons.playlist_play_rounded,
        trailingLabel: isZh
            ? '全部 ${HostStrings.number(widget.episodes.length)}'
            : ht('hVideoAllEpisodes'),
        onTap: _showAll,
      ),
    );
  }
}

class _EpisodeSheetBody extends StatefulWidget {
  const _EpisodeSheetBody({
    required this.registry,
    required this.episodes,
    required this.current,
  });

  final SourceRegistry registry;
  final List<SourceWork> episodes;
  final WorkRef current;

  @override
  State<_EpisodeSheetBody> createState() => _EpisodeSheetBodyState();
}

class _EpisodeSheetBodyState extends State<_EpisodeSheetBody> {
  final ScrollController _scrollController = ScrollController();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tokens = WowDesignTokens.of(context);
    final isZh = HostStrings.locale.languageCode == 'zh';
    final episodes = widget.episodes;
    final currentIndex = episodes.indexWhere((e) => e.id == widget.current.id);
    final hostOverrides = widget.registry.gallery.hostDisplayOverrides(
      'series',
    );
    final seriesDisplay = {
      ...widget.registry.gallery.hostDisplay('series'),
      if (!hostOverrides.containsKey('layout')) 'layout': 'list',
    };
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 2, 8, 10),
          child: Row(
            children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(
                  Icons.playlist_play_rounded,
                  size: 19,
                  color: scheme.primary,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        ht('hVideoEpisodes'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: tokens.subtle,
                        borderRadius: BorderRadius.circular(
                          WowDesignTokens.pillRadius,
                        ),
                        border: Border.all(
                          color: tokens.border.withValues(alpha: 0.6),
                          width: 0.6,
                        ),
                      ),
                      child: Text(
                        currentIndex >= 0
                            ? '${HostStrings.number(currentIndex + 1)} / ${HostStrings.number(episodes.length)}'
                            : HostStrings.number(episodes.length),
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: tokens.muted,
                          fontWeight: FontWeight.w600,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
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
                                  ? '合集与选集弹窗共用同一套布局偏好，默认列表模式'
                                  : 'Episode and series sheets share the same layout preference (default list).',
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                onPressed: () => Navigator.of(context).pop(),
                icon: Icon(Icons.close_rounded, color: tokens.muted),
              ),
            ],
          ),
        ),
        Divider(
          height: 0.6,
          thickness: 0.6,
          color: tokens.border.withValues(alpha: 0.55),
        ),
        Expanded(
          child: CustomScrollView(
            controller: _scrollController,
            slivers: [
              SourceWorkSliver.mixed(
                widget.registry,
                episodes,
                displayOverride: seriesDisplay,
                loadedWorks: () => episodes,
                workTap: (episode) => Navigator.of(context).pop(episode.ref),
                cardWrapper: (episode, child) {
                  final selected = episode.id == widget.current.id;
                  return KeyedSubtree(
                    key: ValueKey(('detail-episode-sheet-item', episode.id)),
                    child: selected
                        ? DecoratedBox(
                            position: DecorationPosition.foreground,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(
                                WowDesignTokens.controlRadius,
                              ),
                              border: Border.all(
                                color: scheme.primary,
                                width: 1.5,
                              ),
                            ),
                            child: child,
                          )
                        : child,
                  );
                },
              ),
              SliverToBoxAdapter(
                child: SizedBox(
                  height: MediaQuery.paddingOf(context).bottom + 12,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _PlayingEqualizerIcon extends StatelessWidget {
  const _PlayingEqualizerIcon({required this.color, this.size = 16});

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.4, end: 1.0),
      duration: disableAnim ? Duration.zero : WowDesignTokens.standardMotion,
      curve: WowDesignTokens.emphasizedDecelerate,
      builder: (context, progress, _) => SizedBox.square(
        dimension: size,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (final factor in const [0.55, 1.0, 0.72])
              Container(
                width: (size * 0.18).clamp(2.0, 3.0),
                height: size * (0.25 + 0.75 * factor * progress),
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(1.5),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
