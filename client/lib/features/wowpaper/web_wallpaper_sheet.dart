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

/// Canonical management screen for downloaded Wallpaper Engine Web wallpapers
/// hosted inside `WowPaperVideoService` via an isolated VirtualDisplay WebView.
class WebWallpaperSheet extends StatefulWidget {
  const WebWallpaperSheet({super.key, this.initialId});

  final String? initialId;

  static Future<void> open(BuildContext context, {String? initialId}) =>
      Navigator.of(context).push<void>(
        wowBidirectionalRoute<void>(
          reducedMotion: MediaQuery.disableAnimationsOf(context),
          builder: (_) => WebWallpaperSheet(initialId: initialId),
        ),
      );

  @override
  State<WebWallpaperSheet> createState() => _WebWallpaperSheetState();
}

class _WebWallpaperSheetState extends State<WebWallpaperSheet> {
  List<Map<String, dynamic>> _items = const [];
  String? _selectedId;
  Map<String, dynamic>? _config;
  bool _loading = true;
  bool _busy = false;
  int _selectGeneration = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({String? focusId}) async {
    _selectGeneration++;
    setState(() => _loading = true);
    try {
      final raw = await wallpaperChannel.invokeMethod<String>('webList');
      final list = raw == null
          ? const <Map<String, dynamic>>[]
          : (jsonDecode(raw) as List<dynamic>)
                .whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList();
      final nextId =
          focusId ??
          _selectedId ??
          widget.initialId ??
          (list.isNotEmpty ? '${list.first['id']}' : null);
      final validId = list.any((e) => '${e['id']}' == nextId)
          ? nextId
          : (list.isNotEmpty ? '${list.first['id']}' : null);
      Map<String, dynamic>? cfg;
      if (validId != null) {
        final cfgRaw = await wallpaperChannel.invokeMethod<String>(
          'webGetConfig',
          {'id': validId},
        );
        if (cfgRaw != null) {
          cfg = jsonDecode(cfgRaw) as Map<String, dynamic>;
        }
      }
      if (!mounted) return;
      setState(() {
        _items = list;
        _selectedId = validId;
        _config = cfg;
      });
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

  Future<void> _select(String id) async {
    final gen = ++_selectGeneration;
    setState(() {
      _selectedId = id;
      _config = null;
      _busy = true;
    });
    try {
      final cfgRaw = await wallpaperChannel.invokeMethod<String>(
        'webGetConfig',
        {'id': id},
      );
      if (mounted && gen == _selectGeneration && cfgRaw != null) {
        setState(() => _config = jsonDecode(cfgRaw) as Map<String, dynamic>);
      }
    } finally {
      if (mounted && gen == _selectGeneration) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _patch(Map<String, Object?> changes) async {
    final id = _selectedId;
    final cur = _config;
    if (id == null || cur == null) return;
    final next = <String, dynamic>{...cur, ...changes};
    setState(() => _config = next);
    try {
      await wallpaperChannel.invokeMethod<bool>('webUpdateConfig', {
        'id': id,
        ...changes,
      });
    } catch (_) {
      if (mounted) {
        showWowToast(context, ht('hWallpaperFailed'), tone: WowToastTone.error);
      }
    }
  }

  Future<void> _apply() async {
    final id = _selectedId;
    final isZh = HostStrings.locale.languageCode == 'zh';
    if (id == null || _busy) return;
    setState(() => _busy = true);
    try {
      final result = await wallpaperChannel.invokeMethod<String>('webApply', {
        'id': id,
      });
      if (!mounted) return;
      final message = switch (result) {
        'hot_reloaded' => isZh ? '已热切换为网页动态壁纸' : 'Switched to web wallpaper',
        'confirmed' => ht('hWallpaperApplied'),
        'cancelled' => null,
        _ => ht('hWallpaperUnknown'),
      };
      if (message != null) {
        showWowToast(
          context,
          message,
          tone: result == 'hot_reloaded' || result == 'confirmed'
              ? WowToastTone.success
              : WowToastTone.neutral,
        );
      }
    } catch (_) {
      if (mounted) {
        showWowToast(context, ht('hWallpaperFailed'), tone: WowToastTone.error);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete(String id, String title) async {
    final isZh = HostStrings.locale.languageCode == 'zh';
    final confirmed = await showWowConfirmDialog(
      context: context,
      title: isZh ? '删除网页壁纸' : 'Delete web wallpaper',
      message: isZh
          ? '确认删除「$title」？此操作会移除本地网页文件。'
          : 'Delete "$title"? This removes its local files.',
      confirmLabel: isZh ? '删除' : 'Delete',
      cancelLabel: MaterialLocalizations.of(context).cancelButtonLabel,
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    await wallpaperChannel.invokeMethod<bool>('webDelete', {'id': id});
    if (mounted) {
      await _load(focusId: _selectedId == id ? null : _selectedId);
    }
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final isZh = HostStrings.locale.languageCode == 'zh';
    final cfg = _config;
    final tokens = WowDesignTokens.of(context);
    final selected = _items
        .where((e) => '${e['id']}' == _selectedId)
        .firstOrNull;
    final props =
        (cfg?['properties'] as Map?)?.cast<String, dynamic>() ?? const {};
    final projectProps =
        (cfg?['projectProperties'] as Map?)?.cast<String, dynamic>() ??
        const {};

    return Scaffold(
      appBar: AppBar(title: Text(isZh ? '网页动态壁纸' : 'Web Live Wallpapers')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _items.isEmpty
          ? Center(
              child: WowEmptyState(
                icon: Icons.public_rounded,
                title: isZh ? '暂无已下载的网页壁纸' : 'No web wallpapers yet',
                subtitle: isZh
                    ? '从 Wallpaper Engine 创意工坊下载 Web 类型作品后，可在此隔离运行并应用到桌面。'
                    : 'Download Web items from the Wallpaper Engine Workshop to configure and apply them here.',
              ),
            )
          : SettingsPageBody(
              children: [
                SettingsGroup(
                  isZh ? '本地网页壁纸' : 'Downloaded Web Wallpapers',
                  children: [
                    for (final item in _items)
                      ListTile(
                        leading: _PreviewThumb(
                          path: item['previewPath'] as String? ?? '',
                          icon: Icons.public_rounded,
                        ),
                        title: Text(
                          '${item['title'] ?? item['id']}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          'ID ${item['id']} · ${HostStrings.bytes((item['size'] as num? ?? 0).toInt())}',
                        ),
                        selected: '${item['id']}' == _selectedId,
                        trailing: IconButton(
                          tooltip: isZh ? '删除' : 'Delete',
                          icon: const Icon(Icons.delete_outline_rounded),
                          onPressed: _busy
                              ? null
                              : () => _delete(
                                  '${item['id']}',
                                  '${item['title'] ?? item['id']}',
                                ),
                        ),
                        onTap: () => _select('${item['id']}'),
                      ),
                  ],
                ),
                if (cfg != null && selected != null) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                    child: FilledButton.icon(
                      onPressed: _busy ? null : _apply,
                      icon: const Icon(Icons.wallpaper_rounded),
                      label: Text(
                        isZh
                            ? '应用「${selected['title']}」到桌面'
                            : 'Apply "${selected['title']}"',
                      ),
                    ),
                  ),
                  SettingsGroup(
                    isZh ? '性能与画面' : 'Performance & Framing',
                    children: [
                      ListTile(
                        title: Text(isZh ? '帧率上限' : 'Frame rate'),
                        subtitle: Text(
                          isZh
                              ? '省电模式下自动限制为 30 fps'
                              : 'Capped at 30 fps in power save mode',
                        ),
                        trailing: SegmentedButton<int>(
                          showSelectedIcon: false,
                          segments: const [
                            ButtonSegment(value: 30, label: Text('30')),
                            ButtonSegment(value: 60, label: Text('60')),
                          ],
                          selected: {
                            (cfg['fps'] as num?)?.toInt() == 60 ? 60 : 30,
                          },
                          onSelectionChanged: (s) => _patch({'fps': s.first}),
                        ),
                      ),
                      ListTile(
                        title: Text(isZh ? '渲染分辨率' : 'Render scale'),
                        trailing: SegmentedButton<double>(
                          showSelectedIcon: false,
                          segments: const [
                            ButtonSegment(value: 0.5, label: Text('50%')),
                            ButtonSegment(value: 0.75, label: Text('75%')),
                            ButtonSegment(value: 1.0, label: Text('100%')),
                          ],
                          selected: {
                            switch ((cfg['scale'] as num?)?.toDouble()) {
                              0.5 => 0.5,
                              1.0 => 1.0,
                              _ => 0.75,
                            },
                          },
                          onSelectionChanged: (s) => _patch({'scale': s.first}),
                        ),
                      ),
                      ListTile(
                        title: Text(isZh ? '画面旋转' : 'Rotation'),
                        trailing: SegmentedButton<int>(
                          showSelectedIcon: false,
                          segments: const [
                            ButtonSegment(value: 0, label: Text('0°')),
                            ButtonSegment(value: 90, label: Text('90°')),
                            ButtonSegment(value: 180, label: Text('180°')),
                            ButtonSegment(value: 270, label: Text('270°')),
                          ],
                          selected: {(cfg['rotation'] as num?)?.toInt() ?? 0},
                          onSelectionChanged: (s) =>
                              _patch({'rotation': s.first}),
                        ),
                      ),
                      SwitchListTile.adaptive(
                        title: Text(isZh ? '静音运行' : 'Muted'),
                        value: cfg['muted'] == true,
                        onChanged: (v) => _patch({'muted': v}),
                      ),
                    ],
                  ),
                  SettingsGroup(
                    isZh ? '沙箱与联网' : 'Sandbox & Network',
                    children: [
                      ListTile(
                        title: Text(isZh ? '公网访问策略' : 'Network access'),
                        subtitle: Text(switch (cfg['networkMode']) {
                          'trusted' =>
                            isZh
                                ? '仅允许可信歌词/天气/字体 HTTPS 443 域名'
                                : 'Trusted HTTPS:443 hosts only',
                          'all' =>
                            isZh
                                ? '允许全部公网 HTTPS 443（仍拦截私网/回环）'
                                : 'All public HTTPS:443 (private IPs blocked)',
                          _ =>
                            isZh
                                ? '默认纯离线，禁用 Cookie 与本地存储'
                                : 'Offline only (no cookies/storage)',
                        }),
                        trailing: DropdownButton<String>(
                          value: '${cfg['networkMode'] ?? 'off'}',
                          underline: const SizedBox.shrink(),
                          items: [
                            DropdownMenuItem(
                              value: 'off',
                              child: Text(isZh ? '离线' : 'Offline'),
                            ),
                            DropdownMenuItem(
                              value: 'trusted',
                              child: Text(isZh ? '可信域名' : 'Trusted'),
                            ),
                            DropdownMenuItem(
                              value: 'all',
                              child: Text(isZh ? '全部公网' : 'Public'),
                            ),
                          ],
                          onChanged: (v) {
                            if (v != null) _patch({'networkMode': v});
                          },
                        ),
                      ),
                    ],
                  ),
                  SettingsGroup(
                    isZh ? '互动与媒体桥接' : 'Interaction & Media Bridge',
                    children: [
                      SwitchListTile.adaptive(
                        title: Text(isZh ? '陀螺仪视差' : 'Gyro parallax'),
                        subtitle: cfg['gyroAvailable'] == false
                            ? Text(
                                isZh
                                    ? '当前设备缺少旋转矢量传感器'
                                    : 'Rotation sensor unavailable',
                              )
                            : null,
                        value: cfg['gyroParallax'] == true,
                        onChanged: cfg['gyroAvailable'] == false
                            ? null
                            : (v) => _patch({'gyroParallax': v}),
                      ),
                      SwitchListTile.adaptive(
                        title: Text(
                          isZh ? '模拟音频频谱' : 'Simulated audio spectrum',
                        ),
                        subtitle: Text(
                          isZh
                              ? '零麦克风权限的轻量模拟频谱数据'
                              : 'Lightweight simulated spectrum without mic permission',
                        ),
                        value: cfg['audioSpectrum'] == true,
                        onChanged: (v) => _patch({'audioSpectrum': v}),
                      ),
                      ListTile(
                        leading: Icon(
                          cfg['mediaBridgeEnabled'] == true
                              ? Icons.music_note_rounded
                              : Icons.music_off_rounded,
                          color: cfg['mediaBridgeEnabled'] == true
                              ? tokens.success
                              : tokens.muted,
                        ),
                        title: Text(isZh ? '音乐媒体信息桥接' : 'Media info bridge'),
                        subtitle: Text(
                          cfg['mediaBridgeEnabled'] == true
                              ? (isZh
                                    ? '已开启系统通知使用权'
                                    : 'Notification access enabled')
                              : (isZh
                                    ? '点击前往开启通知使用权'
                                    : 'Tap to grant notification access'),
                        ),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: () => wallpaperChannel.invokeMethod<bool>(
                          'webOpenNotificationAccess',
                        ),
                      ),
                    ],
                  ),
                  if (projectProps.isNotEmpty)
                    SettingsGroup(
                      isZh ? '作品属性' : 'Project Properties',
                      children: [
                        for (final entry in projectProps.entries)
                          if (entry.value is Map &&
                              (entry.value as Map)['type'] == 'bool')
                            SwitchListTile.adaptive(
                              title: Text(
                                '${(entry.value as Map)['text'] ?? entry.key}',
                              ),
                              value:
                                  (props[entry.key] ??
                                      (entry.value as Map)['value']) ==
                                  true,
                              onChanged: (v) => _patch({
                                'properties': {...props, entry.key: v},
                              }),
                            ),
                      ],
                    ),
                ],
              ],
            ),
    );
  }
}

class _PreviewThumb extends StatelessWidget {
  const _PreviewThumb({required this.path, required this.icon});

  final String path;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final file = path.isEmpty ? null : File(path);
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox(
        width: 48,
        height: 48,
        child: file != null && file.existsSync()
            ? Image.file(
                file,
                fit: BoxFit.cover,
                cacheWidth: 120,
                errorBuilder: (_, _, _) => ColoredBox(
                  color: WowDesignTokens.of(context).subtle,
                  child: Icon(icon),
                ),
              )
            : ColoredBox(
                color: WowDesignTokens.of(context).subtle,
                child: Icon(icon),
              ),
      ),
    );
  }
}
