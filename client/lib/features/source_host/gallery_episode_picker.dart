import 'package:flutter/material.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../core/design_tokens.dart';
import '../../shared/widgets/gallery_panels.dart';
import '../../core/host_strings.dart';
import '../../plugins/source_registry.dart';
import '../../plugins/plugin_runtime.dart';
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
    return ListenableBuilder(
      listenable: Listenable.merge([registry.store, registry.gallery]),
      builder: (context, _) {
        final episodes =
            widget.directory?.visibleFor(registry, work.ref) ??
            const <SourceWork>[];
        final showParts = parts.contains(widget.index);
        final grouped = showParts && episodes.length > 1;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListTile(
              title: Text(
                ht('hVideoEpisodes'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            const Divider(height: 1),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  sourceError(_error!),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            Expanded(
              child: ListView.builder(
                itemCount:
                    (showParts ? parts.length : 0) +
                    (episodes.length > 1 ? episodes.length : 0) +
                    (grouped ? 2 : 0),
                itemBuilder: (context, position) {
                  if (grouped &&
                      (position == 0 || position == parts.length + 1)) {
                    final local = position == 0;
                    return Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                      child: Text(
                        '${ht(local ? 'hVideoParts' : 'hVideoEpisodes')}  ·  ${local ? parts.length : episodes.length}',
                        style: Theme.of(context).textTheme.labelMedium
                            ?.copyWith(color: Colors.white70),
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
                  return ListTile(
                    key: ValueKey((
                      isPart ? 'fullscreen-part' : 'fullscreen-episode',
                      isPart ? '${work.assets[index]['id']}' : episode!.id,
                    )),
                    selected: selected,
                    selectedTileColor: Colors.white10,
                    leading: Text(number),
                    title: Text(
                      title.isEmpty
                          ? (isPart ? ht('hVideoParts') : episode!.id)
                          : title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: episode != null && episode.id == _loading
                        ? const SizedBox.square(
                            dimension: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : selected
                        ? Icon(
                            grouped && !isPart
                                ? Icons.check_rounded
                                : Icons.equalizer_rounded,
                          )
                        : null,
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
                  );
                },
              ),
            ),
          ],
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
    final picked = await showModalBottomSheet<WorkRef>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => ListenableBuilder(
        listenable: Listenable.merge([registry.store, registry.gallery]),
        builder: (sheetContext, _) => FractionallySizedBox(
          heightFactor: .72,
          child: SafeArea(
            top: false,
            child: _allEpisodes(
              sheetContext,
              directory.visibleFor(registry, current),
              current,
            ),
          ),
        ),
      ),
    );
    if (mounted && picked != null && picked.id != current.id) {
      widget.onSelect(picked);
    }
  }

  Widget _allEpisodes(
    BuildContext sheetContext,
    List<SourceWork> episodes,
    WorkRef current,
  ) {
    final scheme = Theme.of(sheetContext).colorScheme;
    final tokens = WowDesignTokens.of(sheetContext);
    return Column(
      children: [
        ListTile(
          title: Text(
            ht('hVideoEpisodes'),
            style: Theme.of(
              sheetContext,
            ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
          ),
          trailing: Text(
            HostStrings.number(episodes.length),
            style: Theme.of(
              sheetContext,
            ).textTheme.labelMedium?.copyWith(color: tokens.muted),
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: ListView.builder(
            itemCount: episodes.length,
            itemBuilder: (itemContext, index) {
              final episode = episodes[index];
              final selected = episode.id == current.id;
              final duration = formatMediaDuration(
                episode.assets.firstOrNull?['durationMs'] as num?,
              );
              return ListTile(
                key: ValueKey(('detail-episode-sheet-item', episode.id)),
                selected: selected,
                selectedTileColor: scheme.primaryContainer.withValues(
                  alpha: 0.35,
                ),
                leading: selected
                    ? _PlayingEqualizerIcon(color: scheme.primary)
                    : Text(
                        '${index + 1}',
                        style: Theme.of(itemContext).textTheme.labelMedium
                            ?.copyWith(
                              color: tokens.muted,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                      ),
                title: Text(
                  sourcePlainText(episode.title),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: duration.isEmpty
                    ? null
                    : Text(
                        duration,
                        style: Theme.of(itemContext).textTheme.labelSmall
                            ?.copyWith(
                              color: tokens.muted,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                      ),
                onTap: () => Navigator.of(itemContext).pop(episode.ref),
              );
            },
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tokens = WowDesignTokens.of(context);
    final textScale = MediaQuery.textScalerOf(context).scale(1);
    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                Text(
                  ht('hVideoEpisodes'),
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  HostStrings.number(widget.episodes.length),
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: tokens.muted,
                  ),
                ),
                const Spacer(),
                TextButton(
                  key: const ValueKey('detail-episode-show-all'),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  onPressed: _showAll,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(ht('hVideoAllEpisodes')),
                      const Icon(Icons.chevron_right_rounded, size: 18),
                    ],
                  ),
                ),
              ],
            ),
          ),
          SizedBox(
            height: 62 + (textScale - 1).clamp(0, 1.5) * 24,
            child: ListView.builder(
              controller: _scroll,
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              itemExtent: _episodeWidth,
              itemCount: widget.episodes.length,
              itemBuilder: (context, index) {
                final episode = widget.episodes[index];
                final selected = episode.id == widget.current.id;
                final firstAsset = episode.assets.firstOrNull;
                final title = firstAsset?['title'];
                final duration = formatMediaDuration(
                  firstAsset?['durationMs'] as num?,
                );
                final displayTitle = sourcePlainText(
                  title is String && title.isNotEmpty ? title : episode.title,
                );
                return Padding(
                  padding: const EdgeInsetsDirectional.only(end: 8),
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Tooltip(
                      message: sourcePlainText(episode.title),
                      child: ChoiceChip(
                        key: ValueKey(('detail-episode', episode.id)),
                        selected: selected,
                        showCheckmark: false,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        side: BorderSide(
                          color: selected
                              ? scheme.primary
                              : tokens.border.withValues(alpha: 0.65),
                        ),
                        selectedColor: scheme.primaryContainer.withValues(
                          alpha: 0.55,
                        ),
                        backgroundColor: scheme.surfaceContainerLow,
                        label: SizedBox(
                          width: _episodeWidth - 32,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  if (selected) ...[
                                    _PlayingEqualizerIcon(
                                      color: scheme.primary,
                                      size: 13,
                                    ),
                                    const SizedBox(width: 4),
                                  ],
                                  Expanded(
                                    child: Text(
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
                                                : scheme.onSurface,
                                          ),
                                    ),
                                  ),
                                ],
                              ),
                              if (duration.isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.only(top: 2),
                                  child: Text(
                                    duration,
                                    maxLines: 1,
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      fontSize: 10,
                                      color: tokens.muted,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        onSelected: (value) {
                          if (value) widget.onSelect(episode.ref);
                        },
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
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
