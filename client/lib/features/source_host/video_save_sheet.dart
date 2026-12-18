import 'package:wowgallery/plugins/source_media_policy.dart';
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../core/host_strings.dart';
import '../../plugins/playback_capabilities.dart';
import '../../plugins/plugin_runtime.dart';
import '../../plugins/source_downloads.dart';
import '../../plugins/source_registry.dart';
import '../../plugins/video_save_selection.dart';
import 'download_enqueue_feedback.dart';
import 'record_selection_preview.dart';
import '../../shared/widgets/wow_selection_bar.dart';
import 'media_format_picker.dart';
import 'source_widgets.dart';
import '../../shared/widgets/wow_toast.dart';

/// A reference to an explicitly chosen loaded entry; never a source grant.
class SourceVideoSaveTarget {
  const SourceVideoSaveTarget(
    this.work, {
    this.assetId,
    this.label = '',
    this.remembered,
  });
  final WorkRef work;
  final String? assetId;
  final String label;

  /// A previous public format choice only; fresh offers are still required.
  final VideoSaveSelection? remembered;
}

class _VideoSaveResult {
  const _VideoSaveResult(this.result, this.targets);
  final DownloadEnqueueResult result;
  final List<SourceVideoSaveTarget> targets;
}

bool sourceVideoSavingOffered(SourceDescription? description) =>
    PlaybackCapabilities(description).offersSave;

Iterable<SourceVideoSaveTarget> sourceVideoSaveParts(SourceWork work) sync* {
  for (final asset in work.assets) {
    final media = SourceMediaItem.fromJson(asset);
    if (media.kind == SourceMediaKind.video && media.hasFormatCatalog) {
      yield SourceVideoSaveTarget(
        work.ref,
        assetId: media.id,
        label: '${asset['title'] ?? work.title}',
      );
    }
  }
}

String detailVideoSaveLabel(List<SourceVideoSaveTarget> targets) =>
    ht(targets.length > 1 ? 'hVideoSaveSelectParts' : 'hSaveCurrentVideo46');

Widget withDetailVideoSaveMenu(
  Widget child,
  List<SourceVideoSaveTarget> targets,
  VoidCallback save,
) {
  if (targets.isEmpty) return child;
  return Stack(
    fit: StackFit.expand,
    children: [
      child,
      Positioned(
        top: 4,
        right: 4,
        child: PopupMenuButton<String>(
          tooltip: ht('hPlaybackOptions79'),
          icon: const Icon(Icons.more_vert),
          style: IconButton.styleFrom(
            backgroundColor: Colors.black54,
            foregroundColor: Colors.white,
          ),
          itemBuilder: (_) => [
            PopupMenuItem(
              value: 'save',
              child: Text(detailVideoSaveLabel(targets)),
            ),
          ],
          onSelected: (_) => save(),
        ),
      ),
    ],
  );
}

Future<void> showSourceVideoSave(
  BuildContext context,
  SourceRegistry registry,
  Iterable<SourceVideoSaveTarget> targets, {
  SourceMediaSelection? initialSelection,
  bool resaveUnavailable = false,
}) async {
  try {
    if (!context.mounted) return;
    final detached = <SourceVideoSaveTarget>[];
    final seen = <(String, String, String?)>{};
    final contexts = <String, String>{};
    var inspected = 0;
    for (final target in targets) {
      if (++inspected > SourceDownloadQueue.maxVideoSelectionBatchSize) {
        throw FormatException(ht('hVideoSaveBatchLimit'));
      }
      final key = (target.work.instanceId, target.work.id, target.assetId);
      if (!seen.add(key)) continue;
      contexts.putIfAbsent(
        target.work.instanceId,
        () => registry.browseSessionContext(target.work.instanceId),
      );
      detached.add(
        SourceVideoSaveTarget(
          WorkRef(target.work.instanceId, target.work.id),
          assetId: target.assetId,
          label: target.label,
          remembered: target.remembered == null
              ? null
              : VideoSaveSelection.fromJson(target.remembered!.toJson()),
        ),
      );
      if (detached.length > SourceDownloadQueue.maxVideoSelectionBatchSize) {
        throw FormatException(ht('hVideoSaveBatchLimit'));
      }
    }
    if (detached.isEmpty) throw FormatException(ht('hVideoSaveNoVideos'));
    if (initialSelection != null && detached.length != 1) {
      throw const FormatException('One current selection requires one target');
    }
    final result = await showModalBottomSheet<_VideoSaveResult>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => SizedBox(
        height: MediaQuery.sizeOf(context).height * .85,
        child: SourceVideoSaveSheet(
          registry: registry,
          targets: List.unmodifiable(detached),
          initialSelection: initialSelection,
          resaveUnavailable: resaveUnavailable,
          expectedContexts: Map.unmodifiable(contexts),
        ),
      ),
    );
    if (result != null && context.mounted) {
      void current() {
        for (final entry in contexts.entries) {
          if (entry.value != registry.browseSessionContext(entry.key)) {
            throw PluginExecutionException(
              ht('hDownloadTargetChanged'),
              code: 'auth_changed',
            );
          }
        }
      }

      current();
      showDownloadEnqueueFeedback(
        context,
        result.result,
        resaveUnavailable: () async {
          current();
          await showSourceVideoSave(
            context,
            registry,
            result.targets,
            resaveUnavailable: true,
          );
        },
      );
    }
  } catch (error) {
    if (context.mounted) {
      showWowToast(context, sourceError(error), tone: WowToastTone.error);
    }
  }
}

/// Preliminary format/condition preview. Actual integrity, encryption and
/// fresh source permission remain the execution pipeline's responsibility.
class SourceVideoSaveSheet extends ConsumerStatefulWidget {
  const SourceVideoSaveSheet({
    required this.registry,
    required this.targets,
    this.initialSelection,
    this.resaveUnavailable = false,
    this.expectedContexts,
    super.key,
  });
  final SourceRegistry registry;
  final List<SourceVideoSaveTarget> targets;
  final SourceMediaSelection? initialSelection;
  final bool resaveUnavailable;

  /// The click's original contexts, captured before the modal's first await.
  final Map<String, String>? expectedContexts;
  @override
  ConsumerState<SourceVideoSaveSheet> createState() => _VideoSaveSheetState();
}

class _SaveRow {
  _SaveRow(this.target);
  final SourceVideoSaveTarget target;
  SourceWork? work;
  SourceMediaCatalog? catalog;
  SourceMediaSelection? selection;
  Object? error;
  bool selected = false;
  String get title {
    final fresh = work;
    if (fresh == null) {
      return target.label.isNotEmpty ? target.label : target.work.id;
    }
    final asset = fresh.assets
        .where((asset) => '${asset['id']}' == catalog?.ref.id)
        .firstOrNull;
    final part = '${asset?['title'] ?? ''}';
    return [
      fresh.title,
      if (part.isNotEmpty && part != fresh.title) part,
    ].join(' · ');
  }
}

class _VideoSaveSheetState extends ConsumerState<SourceVideoSaveSheet> {
  final _read = PluginCancellation();
  final _capsuleKey = GlobalKey();
  final _contexts = <String, String>{};
  final _rows = <_SaveRow>[];
  bool _busy = false, _submitting = false;
  Object? _error, _revoked;
  late final SourceRegistry registry;
  final _targets = <(String, String, String?, String?)>[];

  @override
  void initState() {
    super.initState();
    registry = widget.registry;
    if (widget.targets.length >
        SourceDownloadQueue.maxVideoSelectionBatchSize) {
      _error = _revoked = FormatException(ht('hVideoSaveBatchLimit'));
      return;
    }
    for (final target in widget.targets) {
      if (_rows.length >= SourceDownloadQueue.maxVideoSelectionBatchSize) {
        _error = FormatException(ht('hVideoSaveBatchLimit'));
        break;
      }
      _contexts.putIfAbsent(target.work.instanceId, () {
        final expected = widget.expectedContexts;
        if (expected != null && !expected.containsKey(target.work.instanceId)) {
          _error = _revoked = PluginExecutionException(
            ht('hDownloadTargetChanged'),
            code: 'auth_changed',
          );
          return '';
        }
        return expected?[target.work.instanceId] ??
            registry.browseSessionContext(target.work.instanceId);
      });
      _targets.add((
        target.work.instanceId,
        target.work.id,
        target.assetId,
        target.remembered?.variantId,
      ));
      _rows.add(
        _SaveRow(
          SourceVideoSaveTarget(
            WorkRef(target.work.instanceId, target.work.id),
            assetId: target.assetId,
            label: target.label,
            remembered: target.remembered,
          ),
        ),
      );
    }
    if (widget.initialSelection != null &&
        _rows.length == 1 &&
        _error == null) {
      unawaited(_select(_rows.single, initial: widget.initialSelection));
    }
  }

  @override
  void didUpdateWidget(SourceVideoSaveSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    final sameTargets =
        widget.targets.length == _targets.length &&
        Iterable.generate(_targets.length, (i) => i).every((i) {
          final target = widget.targets[i];
          return _targets[i] ==
              (
                target.work.instanceId,
                target.work.id,
                target.assetId,
                target.remembered?.variantId,
              );
        });
    if (!identical(registry, widget.registry) ||
        !sameTargets ||
        (oldWidget.expectedContexts == null) !=
            (widget.expectedContexts == null) ||
        widget.expectedContexts != null &&
            (_contexts.length != widget.expectedContexts!.length ||
                _contexts.entries.any(
                  (entry) => widget.expectedContexts![entry.key] != entry.value,
                )) ||
        oldWidget.initialSelection != widget.initialSelection ||
        oldWidget.resaveUnavailable != widget.resaveUnavailable) {
      _error = _revoked ??= PluginExecutionException(
        ht('hDownloadTargetChanged'),
        code: 'auth_changed',
      );
      _read.cancel(reason: PluginCancellationReason.selectionChanged);
    }
  }

  void _check() {
    if (_revoked != null) throw _revoked!;
    try {
      _read.check();
      if (!mounted) {
        throw const PluginExecutionException('请求已取消', code: 'cancelled');
      }
      for (final entry in _contexts.entries) {
        if (entry.value != registry.browseSessionContext(entry.key)) {
          throw PluginExecutionException(
            ht('hDownloadTargetChanged'),
            code: 'auth_changed',
          );
        }
      }
      for (final row in _rows) {
        if (row.catalog case final catalog?) {
          registry.checkMediaCatalogCurrent(catalog);
        }
        if (row.work case final work? when row.selected) {
          if (registry.hidden(registry.gallery.present(work))) {
            throw FormatException(ht('hOrderedEntryHidden'));
          }
        }
      }
    } catch (error) {
      _revoked = error;
      rethrow;
    }
  }

  String? _restriction(SourceMediaCatalog catalog) {
    if (catalog.sourceEncrypted == true) return ht('hVideoSaveEncrypted');
    if (catalog.sourcePreview == true ||
        catalog.saving?.previewExcluded == false) {
      return ht('hVideoSavePreviewDenied');
    }
    if (catalog.saving?.downloadAllowed == false) {
      return ht('hVideoSaveDownloadDenied');
    }
    if (catalog.saving?.previewExcluded != true) {
      return ht('hVideoSavePreviewUnknown');
    }
    if (catalog.duration == null) return ht('hVideoSaveDurationUnknown');
    return catalog.savingInspectionAvailable
        ? null
        : ht('hVideoSaveCatalogUnknown');
  }

  Future<void> _select(_SaveRow row, {SourceMediaSelection? initial}) async {
    if (_busy || _submitting) return;
    setState(() {
      _busy = true;
      row.error = null;
      _error = null;
    });
    try {
      _check();
      if (initial != null) registry.checkMediaCatalogCurrent(initial.catalog);
      final description = await registry.descriptionFor(
        row.target.work.instanceId,
        cancellation: _read,
      );
      _check();
      if (initial != null) registry.checkMediaCatalogCurrent(initial.catalog);
      if (!sourceVideoSavingOffered(description)) {
        throw FormatException(ht('hVideoSaveCapabilityUnsupported'));
      }
      final fetched = await registry.getWork(
        row.target.work,
        cancellation: _read,
      );
      _check();
      final work = SourceWork.fromJson(
        fetched.instanceId,
        jsonMap(jsonDecode(jsonEncode(fetched.data))),
      );
      if (initial != null) registry.checkMediaCatalogCurrent(initial.catalog);
      if (work.ref.instanceId != row.target.work.instanceId ||
          work.id != row.target.work.id ||
          !work.mediaComplete) {
        throw FormatException(ht('hVideoSaveCatalogUnknown'));
      }
      final policy = SourceMediaPolicy(
        registry.cachedDescription(work.instanceId),
      );
      final assets = work.assets
          .where(
            (asset) =>
                SourceMediaItem.fromJson(asset).hasFormatCatalog &&
                policy.forItem(
                  SourceMediaItem.fromJson(asset),
                  SourceMediaUse.download,
                ),
          )
          .toList();
      if (row.target.assetId == null && assets.length > 1) {
        if (_rows.length - 1 + assets.length >
            SourceDownloadQueue.maxVideoSelectionBatchSize) {
          throw FormatException(ht('hVideoSaveBatchLimit'));
        }
        final index = _rows.indexOf(row);
        setState(() {
          _rows.removeAt(index);
          _rows.insertAll(index, [
            for (final asset in assets)
              _SaveRow(
                SourceVideoSaveTarget(
                  work.ref,
                  assetId: '${asset['id']}',
                  label: '${asset['title'] ?? work.title}',
                ),
              ),
          ]);
        });
        return; // Multiple P entries remain unchecked; never select a whole work.
      }
      final matches = assets
          .where(
            (asset) =>
                row.target.assetId == null ||
                '${asset['id']}' == row.target.assetId,
          )
          .toList();
      if (matches.length != 1) throw FormatException(ht('hVideoSaveNoVideos'));
      final id = '${matches.single['id']}';
      final catalog = await registry.mediaCatalog(
        AssetRef(work.ref, id),
        profileId:
            initial?.video.profileId ?? row.target.remembered?.video.profileId,
        cancellation: _read,
      );
      _check();
      if (initial != null) registry.checkMediaCatalogCurrent(initial.catalog);
      registry.checkMediaCatalogCurrent(catalog);
      row.work = work;
      row.catalog = catalog;
      row.selected = true;
      final restriction = _restriction(catalog);
      if (restriction != null) throw FormatException(restriction);
      if (initial != null || row.target.remembered != null) {
        try {
          row.selection =
              (initial == null
                      ? row.target.remembered!
                      : VideoSaveSelection.fromSelection(initial))
                  .choose(catalog);
        } on FormatException {
          throw FormatException(ht('hVideoSaveFormatsChanged'));
        }
      } else {
        await _formats(row);
        _check();
      }
    } catch (error) {
      if (mounted) setState(() => row.error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _formats(_SaveRow row) async {
    _check();
    final previous = row.catalog!;
    final selected = await showModalBottomSheet<SourceMediaSelection>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) => SizedBox(
        height: MediaQuery.sizeOf(context).height * .8,
        child: SourceMediaFormatPicker(
          registry: registry,
          catalog: previous,
          initialSelection: row.selection,
          forSaving: true,
          ownerCancellation: _read,
          onSelected: (selection) => Navigator.pop(context, selection),
        ),
      ),
    );
    _check();
    registry.checkMediaCatalogCurrent(previous);
    if (selected != null) {
      registry.checkMediaCatalogCurrent(selected.catalog);
      final restriction = _restriction(selected.catalog);
      if (restriction != null) throw FormatException(restriction);
      VideoSaveSelection.fromSelection(
        selected,
      ); // Exact stream-copy container policy.
      setState(() {
        row.catalog = selected.catalog;
        row.selection = selected;
        row.error = null;
      });
    }
  }

  Future<void> _edit(_SaveRow row) async {
    if (_busy || _submitting) return;
    setState(() {
      _busy = true;
      row.error = null;
    });
    try {
      await _formats(row);
    } catch (error) {
      if (mounted) setState(() => row.error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submit() async {
    if (_busy || _submitting) return;
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      _check();
      final selected = _rows.where((row) => row.selected).toList();
      if (selected.isEmpty ||
          selected.any((row) => row.selection == null || row.error != null)) {
        throw FormatException(ht('hVideoSaveCatalogUnknown'));
      }
      for (final row in selected) {
        final restriction = _restriction(row.selection!.catalog);
        if (restriction != null) throw FormatException(restriction);
        VideoSaveSelection.fromSelection(row.selection!);
      }
      final queue = await ref.read(sourceDownloadsProvider.future);
      _check();
      if (!identical(queue.registry, registry)) {
        throw PluginExecutionException(
          ht('hDownloadTargetChanged'),
          code: 'auth_changed',
        );
      }
      final result = await queue.enqueueVideoSelections([
        for (final row in selected)
          (work: row.work!, selection: row.selection!),
      ], resaveUnavailable: widget.resaveUnavailable);
      _check();
      if (!mounted) return;
      Navigator.pop(
        context,
        _VideoSaveResult(
          result,
          List.unmodifiable([
            for (final row in selected)
              SourceVideoSaveTarget(
                row.work!.ref,
                assetId: row.selection!.catalog.ref.id,
                label: row.title,
                remembered: VideoSaveSelection.fromSelection(row.selection!),
              ),
          ]),
        ),
      );
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Widget _preview(_SaveRow row) {
    final selected = row.selection;
    if (selected == null) return const SizedBox.shrink();
    final choice = VideoSaveSelection.fromSelection(selected);
    String track(SourceMediaFormat format) => [
      format.codecs ?? '',
      if (format.height != null) '${format.height}p',
      if (format.hdrType != null) format.hdrType!,
      if (format.sampleRate != null) '${format.sampleRate} Hz',
      if (format.channels != null) '${format.channels} ch',
      if (format.bitRate != null)
        '${HostStrings.decimal(format.bitRate! / 1000, 0)} kb/s',
    ].join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          ht('hVideoSaveFormatReview'),
          style: Theme.of(context).textTheme.titleSmall,
        ),
        Text('${ht('hMediaVideoTrack')}: ${track(choice.video)}'),
        Text(
          choice.audio == null
              ? ht('hMediaNoAudio')
              : '${ht('hMediaAudioTrack')}: ${track(choice.audio!)}',
        ),
        Text(
          '${choice.container.toUpperCase()} · ${ht('hVideoSaveSizeUnknown')}',
        ),
      ],
    );
  }

  void _deselect(_SaveRow row) {
    setState(() {
      row.selected = false;
      row.catalog = null;
      row.selection = null;
      row.error = null;
    });
  }

  Widget _picture(_SaveRow row, {int cacheWidth = 84}) {
    final work = row.work;
    final asset = work?.assets.firstOrNull;
    if (asset == null) return const Center(child: Icon(Icons.movie_outlined));
    return SourceImage(
      registry: registry,
      ref: AssetRef(work!.ref, '${asset['id']}', quality: 'thumbnail'),
      asset: asset,
      fit: BoxFit.cover,
      cacheWidth: cacheWidth,
    );
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final selected = _rows.where((row) => row.selected).toList();
    final canSave =
        !_busy &&
        !_submitting &&
        _revoked == null &&
        selected.isNotEmpty &&
        selected.every((row) => row.selection != null && row.error == null);
    final canChange = !_busy && !_submitting && _revoked == null;
    final confirm = FilledButton(
      key: const ValueKey('video-save-confirm'),
      onPressed: canSave ? _submit : null,
      child: Text(ht('hVideoSaveConfirm')),
    );
    return PopScope(
      canPop: !_submitting,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Text(
              ht('hVideoSaveCheckTitle'),
              style: Theme.of(context).textTheme.titleLarge,
            ),
          ),
          if (_busy || _submitting) const LinearProgressIndicator(),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(ht('hVideoSavePickVideo')),
                Text(ht('hVideoSaveCheckNotice')),
                for (final row in _rows)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          ListTile(
                            key: ValueKey((
                              'save-item',
                              row.target.work.instanceId,
                              row.target.work.id,
                              row.target.assetId ?? '',
                            )),
                            title: Text(sourcePlainText(row.title)),
                            leading: const Icon(Icons.movie_outlined),
                            selected: row.selected,
                            enabled: canChange,
                            onTap: !canChange
                                ? null
                                : row.selected
                                ? () => _deselect(row)
                                : () => unawaited(_select(row)),
                          ),
                          if (row.error != null) Text(sourceError(row.error!)),
                          if (row.selected && row.selection != null)
                            _preview(row),
                          if (row.selected && row.catalog != null)
                            TextButton(
                              key: ValueKey((
                                'save-formats',
                                row.target.work.instanceId,
                                row.target.work.id,
                                row.target.assetId ?? '',
                              )),
                              onPressed:
                                  _busy || _submitting || _revoked != null
                                  ? null
                                  : () => _edit(row),
                              child: Text(ht('hVideoSaveChooseFormats')),
                            ),
                        ],
                      ),
                    ),
                  ),
                if (_error != null) Text(sourceError(_error!)),
              ],
            ),
          ),
          SafeArea(
            top: false,
            minimum: const EdgeInsets.fromLTRB(12, 4, 12, 10),
            child: _rows.length > 1
                ? WowSelectionBar(
                    previewKey: const ValueKey('video-save-capsule'),
                    closeKey: const ValueKey('video-save-close'),
                    capsuleKey: _capsuleKey,
                    capsule: WowSelectionCards(
                      count: selected.length,
                      thumbnailBuilder: (_, index) => _picture(selected[index]),
                    ),
                    previewLabel: ht('hSelectionSelectedCount', [
                      selected.length,
                    ]),
                    onOpenPreview: !canChange || selected.isEmpty
                        ? null
                        : () => showRecordSelectionPreview(
                            context,
                            capsuleKey: _capsuleKey,
                            items: selected,
                            title: (row) => sourcePlainText(row.title),
                            media: (row) => _picture(row, cacheWidth: 480),
                            onDeselect: _deselect,
                          ),
                    actions: const [],
                    primaryAction: confirm,
                    onClear: _submitting ? null : () => Navigator.pop(context),
                  )
                : Row(
                    children: [
                      TextButton(
                        onPressed: _submitting
                            ? null
                            : () => Navigator.pop(context),
                        child: Text(ht('hCancel393')),
                      ),
                      const SizedBox(width: 8),
                      Expanded(child: confirm),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _read.cancel(reason: PluginCancellationReason.disposed);
    super.dispose();
  }
}
