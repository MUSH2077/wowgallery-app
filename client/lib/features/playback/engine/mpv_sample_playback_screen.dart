import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../../core/design_tokens.dart';
import '../../../plugins/playback_session.dart';
import '../../../plugins/video_playback.dart';
import 'mpv_video_engine.dart';

class _LocalFileVideoTransport implements VideoTransportHandle {
  _LocalFileVideoTransport(this.uri);

  @override
  final Uri uri;

  bool _closed = false;

  @override
  bool get isClosed => _closed;

  @override
  bool get seekable => true;

  @override
  String? get errorMessage => null;

  @override
  Future<void> close() async {
    _closed = true;
  }
}

/// Real-sample MKV + ASS playback acceptance screen routed through the host's
/// production [VideoPlaybackController] -> [DualVideoEngineRouter] ->
/// [MpvVideoEngine] pipeline (T-19).
class MpvSamplePlaybackScreen extends StatefulWidget {
  const MpvSamplePlaybackScreen({super.key, this.sampleFilePath});

  final String? sampleFilePath;

  @override
  State<MpvSamplePlaybackScreen> createState() =>
      _MpvSamplePlaybackScreenState();
}

class _MpvSamplePlaybackScreenState extends State<MpvSamplePlaybackScreen> {
  final _pool = VideoPlaybackPool();
  VideoPlaybackController? _controller;
  String? _resolvedPath;
  String? _statusNote;

  @override
  void initState() {
    super.initState();
    unawaited(_initPlayer());
  }

  Future<String?> _findSamplePath() async {
    final explicit = widget.sampleFilePath;
    if (explicit != null && File(explicit).existsSync()) return explicit;

    final candidates = <String>[];
    try {
      final ext = await getExternalStorageDirectory();
      if (ext != null) {
        candidates.add('${ext.path}/qa_sample.mkv');
      }
    } catch (_) {}
    try {
      final docs = await getApplicationDocumentsDirectory();
      candidates.add('${docs.path}/qa_sample.mkv');
    } catch (_) {}
    candidates.add('/sdcard/Download/wowgallery_qa_sample.mkv');

    for (final path in candidates) {
      if (File(path).existsSync()) return path;
    }
    return null;
  }

  Future<void> _initPlayer() async {
    final path = await _findSamplePath();
    if (!mounted) return;
    if (path == null) {
      setState(() {
        _statusNote = '未检测到测试样片 qa_sample.mkv，请通过 adb push 写入应用外部目录。';
      });
      return;
    }

    final controller = VideoPlaybackController(
      pool: _pool,
      reference: const AssetRef(WorkRef('qa.local', 'mkv-ass-sample'), 'v1'),
      open: (_, _) async => _LocalFileVideoTransport(Uri.file(path)),
      muted: false,
      loop: true,
      mimeTypeHint: 'video/x-matroska',
      subtitleFormatsHint: const ['ass'],
    );
    controller.addListener(_onChanged);
    setState(() {
      _resolvedPath = path;
      _controller = controller;
      _statusNote = '正在通过主播放控制器打开 MKV + ASS 样片…';
    });
    await controller.start();
    if (mounted) {
      setState(() {
        _statusNote = controller.error == null ? '回放已就绪' : null;
      });
    }
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _controller?.removeListener(_onChanged);
    _controller?.dispose();
    super.dispose();
  }

  String _fmt(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final tokens = WowDesignTokens.of(context);
    final controller = _controller;
    final val = controller?.value;
    final mpv = controller?.engine is MpvVideoEngine
        ? controller!.engine as MpvVideoEngine
        : null;

    return Scaffold(
      appBar: AppBar(title: const Text('MKV + ASS 主播放页实机验收')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: AspectRatio(
              aspectRatio: 16 / 9,
              child: ColoredBox(
                color: Colors.black,
                child: controller?.engine != null && val?.isInitialized == true
                    ? controller!.engine!.view
                    : Center(
                        child: controller?.error != null
                            ? Padding(
                                padding: const EdgeInsets.all(16),
                                child: Text(
                                  controller!.error!,
                                  style: const TextStyle(
                                    color: Colors.redAccent,
                                  ),
                                  textAlign: TextAlign.center,
                                ),
                              )
                            : const CircularProgressIndicator(),
                      ),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '引擎与字幕实测状态',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (_statusNote != null) Text('状态：$_statusNote'),
                  if (_resolvedPath != null)
                    Text(
                      '样片：${_resolvedPath!.split('/').last}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  if (controller != null) ...[
                    Text(
                      '激活内核：${controller.activeBackend.name}'
                      '${controller.didFallbackToMpv ? " (自动回退)" : " (自动路由)"}',
                      style: TextStyle(
                        color: tokens.success,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      '解码分辨率：${val == null ? "-" : "${val.size.width.round()}x${val.size.height.round()}"}',
                    ),
                    Text(
                      '播放进度：${val == null ? "-" : "${_fmt(val.position)} / ${_fmt(val.duration)}"}'
                      ' · ${val?.isPlaying == true ? "播放中" : "已暂停"}',
                    ),
                    Text(
                      '字幕轨：${mpv?.subtitleTrackCount ?? 0}（${mpv?.activeSubtitleLabel ?? "ASS 默认轨"}）',
                    ),
                    if (controller.error != null)
                      Text(
                        '错误：${controller.error}',
                        style: TextStyle(color: tokens.danger),
                      ),
                  ],
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        onPressed: controller == null
                            ? null
                            : () => controller.toggle(),
                        icon: Icon(
                          val?.isPlaying == true
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                        ),
                        label: Text(val?.isPlaying == true ? '暂停' : '播放'),
                      ),
                      FilledButton.tonalIcon(
                        onPressed: controller == null || val == null
                            ? null
                            : () async {
                                final target =
                                    val.position + const Duration(seconds: 2);
                                await controller.seek(
                                  target < val.duration
                                      ? target
                                      : const Duration(seconds: 1),
                                );
                              },
                        icon: const Icon(Icons.fast_forward_rounded),
                        label: const Text('Seek +2s'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
