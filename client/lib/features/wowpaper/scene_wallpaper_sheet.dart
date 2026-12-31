import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../shared/widgets/wow_components.dart';
import '../../shared/widgets/wow_containers.dart';
import '../../shared/widgets/wow_motion_kit.dart';
import '../../shared/widgets/wow_toast.dart';
import '../source_host/settings_template.dart';
import 'wallpaper_queue_state.dart';

/// Canonical management screen for Wallpaper Engine Scene packages (`scene.pkg`
/// → mobile `.mpkg` conversion, official Android client import, and export).
class SceneWallpaperSheet extends StatefulWidget {
  const SceneWallpaperSheet({super.key, this.initialId});

  final String? initialId;

  static Future<void> open(BuildContext context, {String? initialId}) =>
      Navigator.of(context).push<void>(
        wowBidirectionalRoute<void>(
          reducedMotion: MediaQuery.disableAnimationsOf(context),
          builder: (_) => SceneWallpaperSheet(initialId: initialId),
        ),
      );

  @override
  State<SceneWallpaperSheet> createState() => _SceneWallpaperSheetState();
}

class _SceneWallpaperSheetState extends State<SceneWallpaperSheet> {
  List<Map<String, dynamic>> _items = const [];
  int _reduction = 2;
  bool _loading = true;
  String? _busyId;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final raw = await wallpaperChannel.invokeMethod<String>('sceneList');
      final list = raw == null
          ? const <Map<String, dynamic>>[]
          : (jsonDecode(raw) as List<dynamic>)
                .whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList();
      if (mounted) setState(() => _items = list);
    } catch (_) {
      if (mounted) {
        showWowToast(
          context,
          ht('hWallpaperQueueUnavailable'),
          tone: WowToastTone.error,
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _convert(String id) async {
    final isZh = HostStrings.locale.languageCode == 'zh';
    setState(() => _busyId = id);
    try {
      await wallpaperChannel.invokeMethod<String>('sceneConvertMpkg', {
        'id': id,
        'reduction': _reduction,
      });
      if (!mounted) return;
      showWowToast(
        context,
        isZh ? '已转换为 .mpkg' : 'Converted to .mpkg',
        tone: WowToastTone.success,
      );
      await _load();
    } catch (error) {
      if (mounted) {
        showWowToast(
          context,
          isZh ? '转换失败：$error' : 'Conversion failed: $error',
          tone: WowToastTone.error,
        );
      }
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  Future<void> _importOfficial(String id) async {
    final isZh = HostStrings.locale.languageCode == 'zh';
    try {
      final direct = await wallpaperChannel.invokeMethod<bool>(
        'sceneImportOfficial',
        {'id': id},
      );
      if (!mounted) return;
      if (direct == false) {
        showWowToast(
          context,
          isZh
              ? '未检测到官方 Wallpaper Engine，已打开系统分享'
              : 'Official app not found; opened system share',
        );
      }
    } catch (error) {
      if (mounted) {
        showWowToast(
          context,
          isZh ? '导入失败：$error' : 'Import failed: $error',
          tone: WowToastTone.error,
        );
      }
    }
  }

  Future<void> _exportDownloads(String id) async {
    final isZh = HostStrings.locale.languageCode == 'zh';
    setState(() => _busyId = id);
    try {
      final path = await wallpaperChannel.invokeMethod<String>(
        'sceneExportDownloads',
        {'id': id},
      );
      if (!mounted) return;
      showWowToast(
        context,
        isZh ? '已导出到 $path' : 'Exported to $path',
        tone: WowToastTone.success,
      );
    } catch (error) {
      if (mounted) {
        showWowToast(
          context,
          isZh ? '导出失败：$error' : 'Export failed: $error',
          tone: WowToastTone.error,
        );
      }
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  Future<void> _delete(String id, String title) async {
    final isZh = HostStrings.locale.languageCode == 'zh';
    final confirmed = await showWowConfirmDialog(
      context: context,
      title: isZh ? '删除场景壁纸' : 'Delete scene wallpaper',
      message: isZh
          ? '确认删除「$title」及其转换结果？'
          : 'Delete "$title" and its converted .mpkg file?',
      confirmLabel: isZh ? '删除' : 'Delete',
      cancelLabel: MaterialLocalizations.of(context).cancelButtonLabel,
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    await wallpaperChannel.invokeMethod<bool>('sceneDelete', {'id': id});
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final isZh = HostStrings.locale.languageCode == 'zh';

    return Scaffold(
      appBar: AppBar(
        title: Text(isZh ? '场景壁纸 (.mpkg)' : 'Scene Wallpapers (.mpkg)'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _items.isEmpty
          ? Center(
              child: WowEmptyState(
                icon: Icons.layers_rounded,
                title: isZh ? '暂无已下载的场景壁纸' : 'No scene wallpapers yet',
                subtitle: isZh
                    ? '从 Wallpaper Engine 创意工坊下载含 scene.pkg 的场景后，可在手机端转换为 .mpkg 并导入官方应用。'
                    : 'Download scenes containing scene.pkg from the Workshop to convert to .mpkg here.',
              ),
            )
          : SettingsPageBody(
              children: [
                SettingsGroup(
                  isZh ? '贴图缩放档位' : 'Texture Reduction',
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                      child: SegmentedButton<int>(
                        showSelectedIcon: false,
                        segments: const [
                          ButtonSegment(value: 1, label: Text('1x')),
                          ButtonSegment(value: 2, label: Text('1/2')),
                          ButtonSegment(value: 4, label: Text('1/4')),
                          ButtonSegment(value: 8, label: Text('1/8')),
                        ],
                        selected: {_reduction},
                        onSelectionChanged: (s) =>
                            setState(() => _reduction = s.first),
                      ),
                    ),
                  ],
                ),
                SettingsGroup(
                  isZh ? '本地场景包' : 'Downloaded Scenes',
                  children: [
                    for (final item in _items) _buildSceneCard(item, isZh),
                  ],
                ),
              ],
            ),
    );
  }

  Widget _buildSceneCard(Map<String, dynamic> item, bool isZh) {
    final id = '${item['id']}';
    final title = '${item['title'] ?? id}';
    final converted = item['converted'] == true;
    final busy = _busyId == id;
    final previewPath = item['previewPath'] as String? ?? '';
    final previewFile = previewPath.isEmpty ? null : File(previewPath);
    final sizeBytes = converted
        ? (item['mpkgSize'] as num? ?? 0).toInt()
        : (item['pkgSize'] as num? ?? 0).toInt();

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  width: 52,
                  height: 52,
                  child: previewFile != null && previewFile.existsSync()
                      ? Image.file(
                          previewFile,
                          fit: BoxFit.cover,
                          cacheWidth: 128,
                          errorBuilder: (_, _, _) => ColoredBox(
                            color: WowDesignTokens.of(context).subtle,
                            child: const Icon(Icons.layers_rounded),
                          ),
                        )
                      : ColoredBox(
                          color: WowDesignTokens.of(context).subtle,
                          child: const Icon(Icons.layers_rounded),
                        ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'ID $id · ${converted ? ".mpkg" : "scene.pkg"} · ${HostStrings.bytes(sizeBytes)}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: isZh ? '删除' : 'Delete',
                onPressed: busy ? null : () => _delete(id, title),
                icon: const Icon(Icons.delete_outline_rounded),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.tonalIcon(
                onPressed: busy ? null : () => _convert(id),
                icon: busy
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.transform_rounded, size: 18),
                label: Text(
                  converted
                      ? (isZh ? '重新转换' : 'Reconvert')
                      : (isZh ? '转换为 .mpkg' : 'Convert .mpkg'),
                ),
              ),
              if (converted) ...[
                FilledButton.icon(
                  onPressed: busy ? null : () => _importOfficial(id),
                  icon: const Icon(Icons.open_in_new_rounded, size: 18),
                  label: Text(isZh ? '导入官方应用' : 'Import'),
                ),
                OutlinedButton.icon(
                  onPressed: busy ? null : () => _exportDownloads(id),
                  icon: const Icon(Icons.download_rounded, size: 18),
                  label: Text(isZh ? '导出' : 'Export'),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}
