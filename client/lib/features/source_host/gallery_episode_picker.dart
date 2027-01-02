import '../../shared/widgets/wow_containers.dart';
import 'package:flutter/material.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../core/design_tokens.dart';
import '../../shared/widgets/gallery_panels.dart';
import '../../core/host_strings.dart';
import '../../plugins/source_registry.dart';
import '../../plugins/plugin_runtime.dart';
import '../../plugins/work_cover.dart';
import 'gallery_video.dart' show galleryVideoAvailable;
import 'gallery_declarative_layouts.dart' show formatMediaDuration;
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
  static const _episodeWidth = 156.0;
  late final _scroll = ScrollController(
    initialScrollOffset:
        widget.episodes.indexWhere(
          (episode) => episode.id == widget.current.id,
        ) *
        _episodeWidth,
  );

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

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
          heightFactor: .72,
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
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tokens = WowDesignTokens.of(context);
    final textScale = MediaQuery.textScalerOf(context).scale(1);
    final currentPos = widget.episodes.indexWhere(
      (episode) => episode.id == widget.current.id,
    );
    final isZh = HostStrings.locale.languageCode == 'zh';
    final cardWidth = _episodeWidth + (textScale - 1).clamp(0.0, 1.0) * 32;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: GalleryPanel(
        radius: WowDesignTokens.cardRadius,
        backgroundColor: tokens.surface,
        borderColor: tokens.border.withValues(alpha: 0.65),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 26,
                    height: 26,
                    decoration: BoxDecoration(
                      color: scheme.primary.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(
                      Icons.playlist_play_rounded,
                      size: 16,
                      color: scheme.primary,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      ht('hVideoEpisodes'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: scheme.primaryContainer.withValues(alpha: 0.45),
                      borderRadius: BorderRadius.circular(
                        WowDesignTokens.pillRadius,
                      ),
                    ),
                    child: Text(
                      currentPos >= 0
                          ? '${HostStrings.number(currentPos + 1)} / ${HostStrings.number(widget.episodes.length)}'
                          : HostStrings.number(widget.episodes.length),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.primary,
                        fontWeight: FontWeight.w600,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  const Spacer(),
                  TextButton(
                    key: const ValueKey('detail-episode-show-all'),
                    style: TextButton.styleFrom(
                      minimumSize: const Size(48, 44),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      tapTargetSize: MaterialTapTargetSize.padded,
                      backgroundColor: tokens.subtle,
                      shape: const StadiumBorder(),
                    ),
                    onPressed: _showAll,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          isZh
                              ? '全部 ${HostStrings.number(widget.episodes.length)}'
                              : ht('hVideoAllEpisodes'),
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: tokens.text,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Icon(
                          Icons.chevron_right_rounded,
                          size: 17,
                          color: tokens.muted,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: 60 + (textScale - 1).clamp(0, 1.5) * 26,
                child: ListView.separated(
                  controller: _scroll,
                  scrollDirection: Axis.horizontal,
                  itemCount: widget.episodes.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 8),
                  itemBuilder: (context, index) {
                    final episode = widget.episodes[index];
                    final selected = episode.id == widget.current.id;
                    final firstAsset = episode.assets.firstOrNull;
                    final title = firstAsset?['title'];
                    final duration = formatMediaDuration(
                      firstAsset?['durationMs'] as num?,
                    );
                    final displayTitle = sourcePlainText(
                      title is String && title.isNotEmpty
                          ? title
                          : episode.title,
                    );
                    final indexText = '${index + 1}'.padLeft(2, '0');
                    return SizedBox(
                      width: cardWidth,
                      child: Tooltip(
                        message: sourcePlainText(episode.title),
                        child: Material(
                          key: ValueKey(('detail-episode', episode.id)),
                          color: selected
                              ? scheme.primaryContainer.withValues(alpha: 0.48)
                              : tokens.subtle,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(
                              WowDesignTokens.controlRadius,
                            ),
                            side: BorderSide(
                              color: selected
                                  ? scheme.primary
                                  : tokens.border.withValues(alpha: 0.6),
                              width: selected ? 1.4 : 0.6,
                            ),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            onTap: () {
                              if (!selected) widget.onSelect(episode.ref);
                            },
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 8,
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Row(
                                    children: [
                                      if (selected) ...[
                                        _PlayingEqualizerIcon(
                                          color: scheme.primary,
                                          size: 12,
                                        ),
                                        const SizedBox(width: 4),
                                      ],
                                      Text(
                                        indexText,
                                        style: theme.textTheme.labelSmall
                                            ?.copyWith(
                                              color: selected
                                                  ? scheme.primary
                                                  : tokens.muted,
                                              fontWeight: FontWeight.w700,
                                              fontFeatures: const [
                                                FontFeature.tabularFigures(),
                                              ],
                                            ),
                                      ),
                                      const Spacer(),
                                      if (duration.isNotEmpty)
                                        Text(
                                          duration,
                                          maxLines: 1,
                                          style: theme.textTheme.labelSmall
                                              ?.copyWith(
                                                fontSize: 10,
                                                color: selected
                                                    ? scheme.primary.withValues(
                                                        alpha: 0.85,
                                                      )
                                                    : tokens.muted,
                                                fontFeatures: const [
                                                  FontFeature.tabularFigures(),
                                                ],
                                              ),
                                        ),
                                    ],
                                  ),
                                  Text(
                                    displayTitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.labelMedium
                                        ?.copyWith(
                                          fontWeight: selected
                                              ? FontWeight.w700
                                              : FontWeight.w500,
                                          color: selected
                                              ? scheme.primary
                                              : tokens.text,
                                        ),
                                  ),
                                ],
                              ),
                            ),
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
  late final ScrollController _scrollController = ScrollController(
    initialScrollOffset: () {
      final idx = widget.episodes.indexWhere((e) => e.id == widget.current.id);
      return idx > 2 ? (idx - 1) * 76.0 : 0.0;
    }(),
  );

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
          child: ListView.separated(
            controller: _scrollController,
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 16),
            itemCount: episodes.length,
            separatorBuilder: (_, __) => const SizedBox(height: 6),
            itemBuilder: (itemContext, index) {
              final episode = episodes[index];
              final selected = episode.id == widget.current.id;
              final cover = episode.displayCover;
              final duration = formatMediaDuration(
                episode.assets.firstOrNull?['durationMs'] as num?,
              );
              final indexText = '${index + 1}'.padLeft(2, '0');
              return Material(
                key: ValueKey(('detail-episode-sheet-item', episode.id)),
                color: selected
                    ? scheme.primaryContainer.withValues(alpha: 0.42)
                    : tokens.subtle.withValues(alpha: 0.55),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(
                    WowDesignTokens.controlRadius,
                  ),
                  side: BorderSide(
                    color: selected
                        ? scheme.primary.withValues(alpha: 0.72)
                        : tokens.border.withValues(alpha: 0.55),
                    width: selected ? 1.2 : 0.6,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => Navigator.of(itemContext).pop(episode.ref),
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: Row(
                      children: [
                        if (cover != null && cover.isNotEmpty)
                          SizedBox(
                            width: 92,
                            height: 56,
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(
                                    WowDesignTokens.tileRadius,
                                  ),
                                  child: SourceImage(
                                    registry: widget.registry,
                                    ref: AssetRef(
                                      episode.ref,
                                      '${cover['id'] ?? 'cover'}',
                                      quality: 'thumbnail',
                                    ),
                                    asset: cover,
                                    fit: BoxFit.cover,
                                  ),
                                ),
                                Positioned(
                                  left: 4,
                                  top: 4,
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      color: selected
                                          ? scheme.primary
                                          : const Color(0xBD121418),
                                      borderRadius: BorderRadius.circular(5),
                                    ),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 5,
                                        vertical: 1,
                                      ),
                                      child: Text(
                                        indexText,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.w700,
                                          fontFeatures: [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          )
                        else
                          Container(
                            width: 40,
                            height: 40,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: selected
                                  ? scheme.primary.withValues(alpha: 0.16)
                                  : tokens.surface,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: selected
                                    ? scheme.primary.withValues(alpha: 0.5)
                                    : tokens.border.withValues(alpha: 0.6),
                                width: 0.6,
                              ),
                            ),
                            child: selected
                                ? _PlayingEqualizerIcon(
                                    color: scheme.primary,
                                    size: 16,
                                  )
                                : Text(
                                    indexText,
                                    style: theme.textTheme.labelMedium
                                        ?.copyWith(
                                          color: tokens.muted,
                                          fontWeight: FontWeight.w700,
                                          fontFeatures: const [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                  ),
                          ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                sourcePlainText(episode.title),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: selected
                                      ? scheme.primary
                                      : tokens.text,
                                  fontWeight: selected
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  height: 1.3,
                                ),
                              ),
                              if (duration.isNotEmpty || selected)
                                Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: Row(
                                    children: [
                                      if (selected) ...[
                                        _PlayingEqualizerIcon(
                                          color: scheme.primary,
                                          size: 12,
                                        ),
                                        const SizedBox(width: 4),
                                        Text(
                                          isZh ? '播放中' : 'Playing',
                                          style: theme.textTheme.labelSmall
                                              ?.copyWith(
                                                color: scheme.primary,
                                                fontWeight: FontWeight.w600,
                                              ),
                                        ),
                                        if (duration.isNotEmpty)
                                          const SizedBox(width: 8),
                                      ],
                                      if (duration.isNotEmpty)
                                        Text(
                                          duration,
                                          style: theme.textTheme.labelSmall
                                              ?.copyWith(
                                                color: tokens.muted,
                                                fontFeatures: const [
                                                  FontFeature.tabularFigures(),
                                                ],
                                              ),
                                        ),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 6),
                        if (!selected)
                          Icon(
                            Icons.chevron_right_rounded,
                            size: 18,
                            color: tokens.muted,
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
