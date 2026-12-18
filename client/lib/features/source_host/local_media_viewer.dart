import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../plugins/saved_download_files.dart';
import '../../plugins/source_downloads.dart';
import '../../shared/widgets/wow_toast.dart';
import 'source_widgets.dart';

/// In-app viewer for a published local MediaStore file.
/// Reads directly from local device storage without remote requests, and offers
/// external open, share, and jump-back to the bound local library work.
class LocalSavedMediaViewer extends StatefulWidget {
  const LocalSavedMediaViewer({
    super.key,
    required this.localUri,
    required this.title,
    required this.mimeType,
    this.workRef,
    this.task,
  });

  final String localUri;
  final String title;
  final String mimeType;
  final WorkRef? workRef;
  final SourceDownload? task;

  @override
  State<LocalSavedMediaViewer> createState() => _LocalSavedMediaViewerState();
}

class _LocalSavedMediaViewerState extends State<LocalSavedMediaViewer> {
  StagedSavedMedia? _staged;
  bool _loading = true;
  bool _busyAction = false;
  String? _error;

  bool get _isImage =>
      widget.mimeType.startsWith('image/') ||
      (_staged?.mimeType.startsWith('image/') ?? false);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final staged = await const SavedDownloadFiles().stageForInAppViewer(
      widget.localUri,
    );
    if (!mounted) {
      if (staged != null) {
        unawaited(const SavedDownloadFiles().releaseStaged(staged.token));
      }
      return;
    }
    if (staged == null) {
      setState(() {
        _loading = false;
        _error = ht('hDownloadFileUnavailable');
      });
      return;
    }
    setState(() {
      _staged = staged;
      _loading = false;
    });
  }

  @override
  void dispose() {
    final token = _staged?.token;
    if (token != null) {
      unawaited(const SavedDownloadFiles().releaseStaged(token));
    }
    super.dispose();
  }

  Future<void> _performFileIntent({required bool share}) async {
    final task = widget.task;
    if (task == null || _busyAction) return;
    setState(() => _busyAction = true);
    try {
      final box = context.findRenderObject() as RenderBox?;
      final result = await const SavedDownloadFiles().perform(
        task,
        share: share,
        current: () => mounted,
        origin: box == null ? null : box.localToGlobal(Offset.zero) & box.size,
      );
      if (!mounted) return;
      showWowToast(context, switch (result) {
        'opened' => ht('hDownloadOpenRequested'),
        'shared' => ht('hDownloadShareSelected'),
        'cancelled' => ht('hDownloadShareCancelled'),
        'unknown' => ht('hDownloadShareUnknown'),
        _ => ht('hDownloadTargetChanged'),
      });
    } catch (error) {
      if (mounted) {
        showWowToast(context, sourceError(error), tone: WowToastTone.error);
      }
    } finally {
      if (mounted) setState(() => _busyAction = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final isZh = HostStrings.locale.languageCode == 'zh';
    final tokens = WowDesignTokens.of(context);
    final workRef = widget.workRef;

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black.withValues(alpha: 0.72),
        foregroundColor: Colors.white,
        title: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          if (workRef != null)
            IconButton(
              key: const ValueKey('local-viewer-open-work'),
              tooltip: ht('hIngestionOpenLocalWork'),
              icon: const Icon(Icons.inventory_2_outlined),
              onPressed: () => context.push(workPath(workRef)),
            ),
          if (widget.task != null) ...[
            IconButton(
              key: const ValueKey('local-viewer-share'),
              tooltip: ht('hDownloadShareFile'),
              icon: const Icon(Icons.share_outlined),
              onPressed: _busyAction
                  ? null
                  : () => _performFileIntent(share: true),
            ),
            IconButton(
              key: const ValueKey('local-viewer-open-external'),
              tooltip: ht('hIngestionOpenExternalFile'),
              icon: const Icon(Icons.open_in_new_rounded),
              onPressed: _busyAction
                  ? null
                  : () => _performFileIntent(share: false),
            ),
          ],
        ],
      ),
      body: Center(
        child: _loading
            ? const CircularProgressIndicator(color: Colors.white)
            : _error != null
            ? Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.broken_image_outlined,
                      size: 44,
                      color: tokens.muted,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      _error!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white70),
                    ),
                    if (workRef != null) ...[
                      const SizedBox(height: 16),
                      FilledButton.icon(
                        onPressed: () => context.push(workPath(workRef)),
                        icon: const Icon(Icons.open_in_new_rounded, size: 18),
                        label: Text(ht('hIngestionOpenSourceWork')),
                      ),
                    ],
                  ],
                ),
              )
            : _isImage
            ? InteractiveViewer(
                minScale: 0.8,
                maxScale: 5.0,
                child: Image.file(
                  File(_staged!.path),
                  fit: BoxFit.contain,
                  errorBuilder: (_, __, ___) => Text(
                    ht('hDownloadFileUnavailable'),
                    style: const TextStyle(color: Colors.white70),
                  ),
                ),
              )
            : Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.movie_outlined,
                      size: 56,
                      color: Colors.white70,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      _staged?.fileName ?? widget.title,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      widget.mimeType,
                      style: const TextStyle(
                        color: Colors.white60,
                        fontSize: 12,
                      ),
                    ),
                    const SizedBox(height: 18),
                    if (widget.task != null)
                      FilledButton.icon(
                        onPressed: _busyAction
                            ? null
                            : () => _performFileIntent(share: false),
                        icon: const Icon(Icons.play_arrow_rounded),
                        label: Text(
                          isZh ? '用本机播放器打开' : 'Open in device player',
                        ),
                      ),
                  ],
                ),
              ),
      ),
    );
  }
}
