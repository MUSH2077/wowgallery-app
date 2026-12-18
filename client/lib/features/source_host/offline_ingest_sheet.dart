import 'package:wowgallery/plugins/source_media_policy.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../library/library_providers.dart';
import '../../plugins/ingestion_preferences.dart';
import '../../plugins/plugin_runtime.dart';
import '../../plugins/source_downloads.dart';
import '../../plugins/source_registry.dart';
import '../../shared/widgets/wow_toast.dart';
import 'download_enqueue_feedback.dart';
import 'host_library_actions.dart';
import 'source_widgets.dart';
import 'video_save_sheet.dart';

enum OfflineIngestTrigger { manualDownload, autoOnImport, autoOnStar }

enum OfflineIngestDecisionKind { enqueue, metadataOnly, launchVideoCatalog }

class OfflineIngestDecision {
  const OfflineIngestDecision({
    required this.kind,
    required this.work,
    this.assetIds = const <String>{},
    this.quality = 'original',
    this.format = 'original',
  });

  final OfflineIngestDecisionKind kind;
  final SourceWork work;
  final Set<String> assetIds;
  final String quality;
  final String format;
}

String _qualityLabel(String quality, bool isZh) => switch (quality) {
  'original' => isZh ? '原图' : 'Original',
  'large' => isZh ? '大图' : 'Large',
  'medium' => isZh ? '中图' : 'Medium',
  _ => quality,
};

/// Opens the unified instant configuration sheet for manual downloads or
/// automatic offline ingestion on import/star (Approach 2).
Future<OfflineIngestDecision?> showOfflineIngestSheet(
  BuildContext context,
  SourceRegistry registry,
  SourceWork work, {
  required OfflineIngestTrigger trigger,
  String? currentAssetId,
  String? initialQuality,
  String? initialFormat,
  Set<String>? initialAssetIds,
}) async {
  final session = registry.browseSessionContext(work.instanceId);
  return showModalBottomSheet<OfflineIngestDecision>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheetContext) => _OfflineIngestSheet(
      registry: registry,
      work: work,
      trigger: trigger,
      expectedSession: session,
      currentAssetId: currentAssetId,
      initialQuality: initialQuality,
      initialFormat: initialFormat,
      initialAssetIds: initialAssetIds,
    ),
  );
}

/// Executes the full import / star / offline-enqueue flow based on the user's
/// instant configuration sheet selection.
Future<void> runOfflineIngestFlow(
  BuildContext context,
  WidgetRef ref,
  SourceRegistry registry,
  SourceWork work, {
  required OfflineIngestTrigger trigger,
  String? currentAssetId,
  String? initialQuality,
  String? initialFormat,
  Set<String>? initialAssetIds,
  bool applyBookmark = true,
}) async {
  final session = registry.browseSessionContext(work.instanceId);
  final decision = await showOfflineIngestSheet(
    context,
    registry,
    work,
    trigger: trigger,
    currentAssetId: currentAssetId,
    initialQuality: initialQuality,
    initialFormat: initialFormat,
    initialAssetIds: initialAssetIds,
  );
  if (decision == null || !context.mounted) return;
  if (session != registry.browseSessionContext(work.instanceId)) {
    showWowToast(
      context,
      ht('hDownloadTargetChanged'),
      tone: WowToastTone.error,
    );
    return;
  }

  final shouldImportMetadata =
      trigger == OfflineIngestTrigger.autoOnImport ||
      trigger == OfflineIngestTrigger.autoOnStar ||
      decision.kind == OfflineIngestDecisionKind.enqueue ||
      decision.kind == OfflineIngestDecisionKind.launchVideoCatalog;
  final toggleStar = trigger == OfflineIngestTrigger.autoOnStar;

  try {
    if (shouldImportMetadata) {
      final library = await ref.read(localFavoritesProvider.future);
      if (library.find(decision.work.ref) == null || toggleStar) {
        await importLibraryWork(
          registry,
          decision.work,
          toggleStar: toggleStar,
          library: library,
        );
      }
    }
    if (decision.kind == OfflineIngestDecisionKind.metadataOnly) {
      return;
    }
    if (decision.kind == OfflineIngestDecisionKind.launchVideoCatalog) {
      if (!context.mounted) return;
      final targets = sourceVideoSaveParts(decision.work)
          .where(
            (t) =>
                decision.assetIds.isEmpty ||
                (t.assetId != null && decision.assetIds.contains(t.assetId)),
          )
          .toList();
      if (targets.isEmpty) {
        showWowToast(
          context,
          ht('hVideoSaveNoVideos'),
          tone: WowToastTone.error,
        );
        return;
      }
      await showSourceVideoSave(context, registry, targets);
      return;
    }
    final queue = await ref.read(sourceDownloadsProvider.future);
    final result = await queue.enqueue(
      decision.work,
      assetIds: decision.assetIds.isEmpty ? null : decision.assetIds,
      quality: decision.quality,
      format: decision.format,
      applyBookmark: applyBookmark,
    );
    if (context.mounted) {
      showDownloadEnqueueFeedback(
        context,
        result,
        resaveUnavailable: () async {
          final freshQueue = await ref.read(sourceDownloadsProvider.future);
          final retry = await freshQueue.enqueue(
            decision.work,
            assetIds: decision.assetIds.isEmpty ? null : decision.assetIds,
            quality: decision.quality,
            format: decision.format,
            applyBookmark: applyBookmark,
            resaveUnavailable: true,
          );
          if (context.mounted) {
            showDownloadEnqueueFeedback(
              context,
              retry,
              resaveUnavailable: () async {},
            );
          }
        },
      );
    }
  } catch (error) {
    if (context.mounted) {
      showWowToast(context, sourceError(error), tone: WowToastTone.error);
    }
  }
}

class _OfflineIngestSheet extends StatefulWidget {
  const _OfflineIngestSheet({
    required this.registry,
    required this.work,
    required this.trigger,
    required this.expectedSession,
    this.currentAssetId,
    this.initialQuality,
    this.initialFormat,
    this.initialAssetIds,
  });

  final SourceRegistry registry;
  final SourceWork work;
  final OfflineIngestTrigger trigger;
  final String expectedSession;
  final String? currentAssetId;
  final String? initialQuality;
  final String? initialFormat;
  final Set<String>? initialAssetIds;

  @override
  State<_OfflineIngestSheet> createState() => _OfflineIngestSheetState();
}

class _OfflineIngestSheetState extends State<_OfflineIngestSheet> {
  late SourceWork _work = widget.work;
  SourceDescription? _description;
  bool _loading = false;
  Object? _error;
  late String _quality;
  late String _format;
  final Set<String> _selectedIds = {};

  bool get _sessionCurrent =>
      mounted &&
      widget.registry.browseSessionContext(_work.instanceId) ==
          widget.expectedSession;

  bool get _isAnimation => jsonMap(_work.data['animation']).isNotEmpty;

  bool _allowed(SourceMediaItem item) {
    final use = widget.trigger == OfflineIngestTrigger.manualDownload
        ? SourceMediaUse.download
        : SourceMediaUse.offline;
    return SourceMediaPolicy(
      _description,
    ).forItem(item, use, frames: _isAnimation);
  }

  List<SourceMediaItem> get _imageItems => _work.mediaItems
      .where((item) => item.imageSupported && _allowed(item))
      .toList();

  List<SourceVideoSaveTarget> get _videoCatalogTargets =>
      sourceVideoSaveParts(_work)
          .where(
            (target) => _work.mediaItems.any(
              (v) => v.id == target.assetId && _allowed(v),
            ),
          )
          .toList();

  bool get _isVideoCatalogWork =>
      !_isAnimation &&
      _videoCatalogTargets.isNotEmpty &&
      sourceVideoSavingOffered(_description);

  List<String> get _qualities => declaredDownloadImageQualities(_description);

  @override
  void initState() {
    super.initState();
    _description = widget.registry.cachedDescription(_work.instanceId);
    final qualities = _qualities;
    _quality =
        widget.initialQuality != null &&
            qualities.contains(widget.initialQuality)
        ? widget.initialQuality!
        : qualities.first;
    _format = widget.initialFormat == 'gif' ? 'gif' : 'original';
    _seedSelection();
    unawaited(_prepare());
  }

  void _seedSelection() {
    _selectedIds.clear();
    if (_isAnimation) return;
    if (_videoCatalogTargets.isNotEmpty) {
      final all = _videoCatalogTargets
          .map((t) => t.assetId)
          .whereType<String>()
          .toList();
      if (widget.initialAssetIds != null &&
          widget.initialAssetIds!.isNotEmpty) {
        _selectedIds.addAll(all.where(widget.initialAssetIds!.contains));
      } else {
        _selectedIds.addAll(all);
      }
      return;
    }
    final all = _imageItems.map((item) => item.id).toList();
    if (widget.initialAssetIds != null && widget.initialAssetIds!.isNotEmpty) {
      _selectedIds.addAll(all.where(widget.initialAssetIds!.contains));
    } else {
      // Multi-P works default to all pages selected per finalized spec.
      _selectedIds.addAll(all);
    }
  }

  Future<void> _prepare() async {
    final needsDescription = _description == null;
    final needsMedia = !_work.mediaComplete;
    if (!needsDescription && !needsMedia) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      SourceDescription? desc = _description;
      if (needsDescription) {
        desc = await widget.registry.localSpecification(_work.instanceId);
      }
      if (!_sessionCurrent) {
        throw const PluginExecutionException(
          '来源或账号已变化，请重新操作',
          code: 'auth_changed',
        );
      }
      var work = _work;
      if (needsMedia) {
        work = await widget.registry.completeMedia(work);
      }
      if (!_sessionCurrent) {
        throw const PluginExecutionException(
          '来源或账号已变化，请重新操作',
          code: 'auth_changed',
        );
      }
      setState(() {
        _description = desc;
        _work = work;
        final qualities = _qualities;
        if (!qualities.contains(_quality)) {
          _quality = qualities.first;
        }
        _seedSelection();
        _loading = false;
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = error;
        });
      }
    }
  }

  void _submitOffline() {
    if (!_sessionCurrent) {
      Navigator.of(context).pop();
      return;
    }
    if (_isVideoCatalogWork) {
      Navigator.of(context).pop(
        OfflineIngestDecision(
          kind: OfflineIngestDecisionKind.launchVideoCatalog,
          work: _work,
          assetIds: Set<String>.of(_selectedIds),
        ),
      );
      return;
    }
    Navigator.of(context).pop(
      OfflineIngestDecision(
        kind: OfflineIngestDecisionKind.enqueue,
        work: _work,
        assetIds: _isAnimation ? const {} : Set<String>.of(_selectedIds),
        quality: _quality,
        format: _isAnimation ? _format : 'original',
      ),
    );
  }

  void _submitMetadataOnly() {
    Navigator.of(context).pop(
      OfflineIngestDecision(
        kind: OfflineIngestDecisionKind.metadataOnly,
        work: _work,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final isZh = HostStrings.locale.languageCode == 'zh';
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tokens = WowDesignTokens.of(context);
    final isAuto = widget.trigger != OfflineIngestTrigger.manualDownload;
    final images = _imageItems;
    final videoParts = _videoCatalogTargets;
    final hasMultiItems = _isVideoCatalogWork
        ? videoParts.length > 1
        : (!_isAnimation && images.length > 1);
    final canEnqueue =
        !_loading &&
        _error == null &&
        (_isAnimation
            ? _work.mediaItems.any(_allowed)
            : _selectedIds.isNotEmpty);

    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.78,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    isAuto
                        ? (isZh ? '入库并离线配置' : 'Import & offline options')
                        : (isZh ? '离线入库配置' : 'Offline save options'),
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    sourcePlainText(_work.title).isEmpty
                        ? _work.id
                        : sourcePlainText(_work.title),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: tokens.muted,
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (_loading) ...[
                      Row(
                        children: [
                          const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                          const SizedBox(width: 10),
                          Text(
                            isZh
                                ? '正在读取可用分 P 与清晰度…'
                                : 'Loading parts and qualities…',
                            style: theme.textTheme.bodyMedium,
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                    ] else if (_error != null) ...[
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: tokens.danger.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              sourceError(_error!),
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: tokens.danger,
                              ),
                            ),
                            const SizedBox(height: 6),
                            TextButton(
                              onPressed: _prepare,
                              child: Text(ht('hRetry662')),
                            ),
                          ],
                        ),
                      ),
                    ] else if (_isAnimation) ...[
                      Text(
                        isZh ? '导出格式' : 'Export format',
                        style: theme.textTheme.labelLarge?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          ChoiceChip(
                            key: const ValueKey('offline-format-gif'),
                            label: Text(ht('hExportGif161')),
                            selected: _format == 'gif',
                            onSelected: (_) => setState(() => _format = 'gif'),
                          ),
                          ChoiceChip(
                            key: const ValueKey('offline-format-original'),
                            label: Text(ht('hOriginalZipFrameArchive605')),
                            selected: _format == 'original',
                            onSelected: (_) =>
                                setState(() => _format = 'original'),
                          ),
                        ],
                      ),
                    ] else if (_isVideoCatalogWork) ...[
                      Text(
                        isZh
                            ? '清晰度将在下一步按站点真实可用规格选择'
                            : 'Video resolution & codec will be chosen from live available formats next',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: tokens.muted,
                        ),
                      ),
                      if (hasMultiItems) ...[
                        const SizedBox(height: 12),
                        _buildSelectionHeader(
                          context,
                          isZh: isZh,
                          selectedCount: _selectedIds.length,
                          totalCount: videoParts.length,
                          onSelectAll: () => setState(() {
                            _selectedIds
                              ..clear()
                              ..addAll(
                                videoParts
                                    .map((t) => t.assetId)
                                    .whereType<String>(),
                              );
                          }),
                          onSelectCurrent: widget.currentAssetId == null
                              ? null
                              : () => setState(() {
                                  _selectedIds
                                    ..clear()
                                    ..add(widget.currentAssetId!);
                                }),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (var i = 0; i < videoParts.length; i++)
                              if (videoParts[i].assetId case final id?)
                                FilterChip(
                                  key: ValueKey('offline-part-$id'),
                                  label: Text(
                                    'P${HostStrings.number(i + 1)} ${videoParts[i].label}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  selected: _selectedIds.contains(id),
                                  onSelected: (checked) => setState(() {
                                    if (checked) {
                                      _selectedIds.add(id);
                                    } else {
                                      _selectedIds.remove(id);
                                    }
                                  }),
                                ),
                          ],
                        ),
                      ],
                    ] else ...[
                      Text(
                        isZh ? '清晰度' : 'Quality',
                        style: theme.textTheme.labelLarge?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final quality in _qualities)
                            ChoiceChip(
                              key: ValueKey('offline-quality-$quality'),
                              label: Text(_qualityLabel(quality, isZh)),
                              selected: _quality == quality,
                              onSelected: (_) =>
                                  setState(() => _quality = quality),
                            ),
                        ],
                      ),
                      if (hasMultiItems) ...[
                        const SizedBox(height: 16),
                        _buildSelectionHeader(
                          context,
                          isZh: isZh,
                          selectedCount: _selectedIds.length,
                          totalCount: images.length,
                          onSelectAll: () => setState(() {
                            _selectedIds
                              ..clear()
                              ..addAll(images.map((item) => item.id));
                          }),
                          onSelectCurrent:
                              widget.currentAssetId != null &&
                                  images.any(
                                    (item) => item.id == widget.currentAssetId,
                                  )
                              ? () => setState(() {
                                  _selectedIds
                                    ..clear()
                                    ..add(widget.currentAssetId!);
                                })
                              : null,
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (var i = 0; i < images.length; i++)
                              FilterChip(
                                key: ValueKey('offline-page-${images[i].id}'),
                                label: Text('P${HostStrings.number(i + 1)}'),
                                selected: _selectedIds.contains(images[i].id),
                                onSelected: (checked) => setState(() {
                                  if (checked) {
                                    _selectedIds.add(images[i].id);
                                  } else {
                                    _selectedIds.remove(images[i].id);
                                  }
                                }),
                              ),
                          ],
                        ),
                      ],
                    ],
                  ],
                ),
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
              child: Row(
                children: [
                  if (isAuto)
                    Expanded(
                      child: OutlinedButton(
                        key: const ValueKey('offline-sheet-metadata-only'),
                        onPressed: _submitMetadataOnly,
                        child: Text(isZh ? '仅入库元数据' : 'Metadata only'),
                      ),
                    )
                  else
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: Text(ht('hCancel393')),
                    ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: isAuto ? 1 : 2,
                    child: FilledButton(
                      key: const ValueKey('offline-sheet-confirm'),
                      style: FilledButton.styleFrom(
                        backgroundColor: scheme.primary,
                      ),
                      onPressed: canEnqueue ? _submitOffline : null,
                      child: Text(
                        _isVideoCatalogWork
                            ? (isZh ? '选择视频规格' : 'Choose video format')
                            : isAuto
                            ? (isZh ? '入库并离线' : 'Import & save offline')
                            : (isZh ? '加入入库队列' : 'Add to queue'),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSelectionHeader(
    BuildContext context, {
    required bool isZh,
    required int selectedCount,
    required int totalCount,
    required VoidCallback onSelectAll,
    VoidCallback? onSelectCurrent,
  }) {
    final theme = Theme.of(context);
    final tokens = WowDesignTokens.of(context);
    return Row(
      children: [
        Expanded(
          child: Text(
            isZh
                ? '选择分 P（已选 $selectedCount / $totalCount）'
                : 'Select parts ($selectedCount / $totalCount)',
            style: theme.textTheme.labelLarge?.copyWith(
              fontWeight: FontWeight.w600,
              color: theme.colorScheme.onSurface,
            ),
          ),
        ),
        if (onSelectCurrent != null)
          TextButton(
            onPressed: onSelectCurrent,
            child: Text(
              isZh ? '仅当前页' : 'Current',
              style: theme.textTheme.labelMedium?.copyWith(color: tokens.muted),
            ),
          ),
        TextButton(onPressed: onSelectAll, child: Text(isZh ? '全选' : 'All')),
      ],
    );
  }
}
