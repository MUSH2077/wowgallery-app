import 'package:flutter/material.dart';

import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../core/visual_quality_tier.dart';
import '../../shared/widgets/shaders/wow_2d_shaders.dart';
import '../../shared/widgets/wow_components.dart';
import '../../shared/widgets/wow_containers.dart' hide WowGlassSurface;
import '../../shared/widgets/wow_toast.dart';
import '../source_host/settings_template.dart';
import 'scene_wallpaper_sheet.dart';
import 'wallpaper_queue_screen.dart';
import 'wallpaper_queue_state.dart';
import 'web_wallpaper_sheet.dart';

class WowPaperSettingsScreen extends StatefulWidget {
  const WowPaperSettingsScreen({super.key});

  @override
  State<WowPaperSettingsScreen> createState() => _WowPaperSettingsScreenState();
}

class _WowPaperSettingsScreenState extends State<WowPaperSettingsScreen>
    with WidgetsBindingObserver {
  Map<String, dynamic>? _state;
  final _pending = <String, Object>{};
  bool _busy = false, _loading = true;
  double? _draftMinutes;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _load() async {
    if (_busy) return;
    _busy = true;
    try {
      final state = await readWallpaperQueue('queueState');
      if (mounted) setState(() => _state = state);
    } catch (_) {
      if (mounted && _state != null) _message('hWallpaperQueueUnavailable');
    } finally {
      _busy = false;
      if (mounted && _loading) setState(() => _loading = false);
      if (mounted && _pending.isNotEmpty) await _flush();
    }
  }

  void _message(String key, {WowToastTone tone = WowToastTone.neutral}) =>
      showWowToast(context, ht(key), tone: tone);

  Object? _value(String key) => _pending[key] ?? _state?[key];

  Future<void> _set(String key, Object value) async {
    if (key == 'enabled' && value == true) {
      final confirmed = await showWowConfirmDialog(
        context: context,
        title: ht('hWallpaperQueueAuto'),
        message: ht('hWallpaperQueueAutoConfirm'),
        confirmLabel: MaterialLocalizations.of(context).okButtonLabel,
        cancelLabel: MaterialLocalizations.of(context).cancelButtonLabel,
      );
      if (!mounted || !confirmed) return;
    }
    setState(() {
      if (key == 'minutes') _draftMinutes = null;
      _pending[key] = value;
    });
    await _flush();
  }

  Future<void> _flush() async {
    if (_busy) return;
    _busy = true;
    try {
      while (mounted && _pending.isNotEmpty) {
        final change = _pending.entries.first;
        Map<String, dynamic>? next;
        try {
          next = await readWallpaperQueue('queueOptions', {
            'key': change.key,
            'value': change.value,
          });
        } catch (_) {
          if (mounted) _message('hWallpaperQueueUnavailable');
        }
        if (!mounted) return;
        setState(() {
          if (next != null) _state = next;
          if (_pending[change.key] == change.value) _pending.remove(change.key);
        });
      }
    } finally {
      _busy = false;
    }
  }

  Future<void> _candidateAction({required bool apply}) async {
    if (_busy) return;
    if (apply) {
      final confirmed = await showWowConfirmDialog(
        context: context,
        title: ht('hWallpaperRotationApplyCandidate'),
        message: ht('hWallpaperQueueApplyConfirm'),
        confirmLabel: MaterialLocalizations.of(context).okButtonLabel,
        cancelLabel: MaterialLocalizations.of(context).cancelButtonLabel,
      );
      if (!mounted || !confirmed || _busy) return;
    }
    _busy = true;
    try {
      final next = await readWallpaperQueue(apply ? 'queueApply' : 'queueSkip');
      if (!mounted) return;
      setState(() => _state = next);
      if (apply) {
        final outcome = wallpaperQueueRows(next, 'history').firstOrNull;
        _message(
          wallpaperOutcomeLabels[outcome?['code']] ?? 'hWallpaperFailed',
        );
      }
    } catch (_) {
      if (mounted) _message('hWallpaperQueueUnavailable');
    } finally {
      _busy = false;
      if (mounted && _pending.isNotEmpty) await _flush();
    }
  }

  Widget _toggle(
    String key,
    String label, {
    String? subtitle,
    bool available = true,
  }) => SwitchListTile(
    title: Text(ht(label)),
    subtitle: subtitle == null ? null : Text(ht(subtitle)),
    value: _value(key) as bool? ?? (key == 'avoidRecent'),
    onChanged: available ? (value) => _set(key, value) : null,
  );

  String _formatInterval(int mins, bool isZh) {
    if (mins % 60 == 0 && mins >= 60) {
      final h = mins ~/ 60;
      return isZh ? '$h 小时' : '${h}h';
    }
    return isZh ? '$mins 分钟' : '${mins}m';
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final isZh = HostStrings.locale.languageCode == 'zh';
    final tokens = WowDesignTokens.of(context);
    final theme = Theme.of(context);
    final entries = wallpaperQueueRows(_state, 'entries');
    final staticCount = entries.where((entry) => entry['video'] != true).length;
    final videoCount = entries.length - staticCount;
    final canRotate = staticCount > 0;
    final enabled = _value('enabled') == true;
    final random = _value('shuffle') == true;
    final scrollWithPages = _value('scrollWithPages') == true;
    final applyTarget = _value('applyTarget') as String? ?? 'both';
    final minutes =
        _draftMinutes ?? (_value('minutes') as num? ?? 60).toDouble();
    final roundedMinutes = minutes.round().clamp(5, 180);
    final nextAt = (_state?['nextAt'] as num?)?.toInt() ?? 0;
    final history = wallpaperQueueRows(_state, 'history');
    final nextTitle = _state?['nextTitle'] as String?;

    return Scaffold(
      appBar: AppBar(title: Text(ht('hWowPaperSettings'))),
      body: _state == null
          ? Center(
              child: _loading
                  ? const CircularProgressIndicator()
                  : Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.wallpaper_outlined,
                            size: 40,
                            color: tokens.muted,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            ht('hWallpaperQueueUnavailable'),
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 12),
                          FilledButton.tonal(
                            onPressed: _load,
                            child: Text(ht('hRetry659')),
                          ),
                        ],
                      ),
                    ),
            )
          : SettingsPageBody(
              children: [
                WowGlassSurface(
                  key: const ValueKey('wowpaper-hero-card'),
                  tier: VisualQualityTier.tier1Balanced,
                  borderRadius: BorderRadius.circular(20),
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              color: tokens.accent.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Icon(
                              Icons.wallpaper_rounded,
                              color: tokens.accent,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  ht('hWowPaperSettings'),
                                  style: theme.textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  isZh
                                      ? '静态壁纸 $staticCount 项 · 视频壁纸 $videoCount 项'
                                      : '$staticCount static · $videoCount video',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: tokens.muted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          WowStatusBadge(
                            label: enabled
                                ? (isZh ? '轮换中' : 'Active')
                                : (isZh ? '未开启' : 'Paused'),
                            color: enabled ? tokens.success : tokens.muted,
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Text(
                        '${ht('hWallpaperQueueNext')}：'
                        '${enabled && nextAt > 0 ? wallpaperQueueTime(context, nextAt) : ht('hWallpaperRotationInactive')}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: tokens.muted,
                        ),
                      ),
                      const SizedBox(height: 14),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          key: const ValueKey('wowpaper-open-queue'),
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(0, 46),
                          ),
                          icon: const Icon(Icons.video_library_outlined),
                          label: Text(
                            '${ht('hWallpaperQueue')} (${entries.length})',
                          ),
                          onPressed: () async {
                            await Navigator.of(context).push<void>(
                              MaterialPageRoute(
                                builder: (_) => const WallpaperQueueScreen(),
                              ),
                            );
                            if (mounted) await _load();
                          },
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: WowDesignTokens.space16),
                SettingsGroup(
                  isZh ? '显示与滑动行为' : 'Display & Scroll Behavior',
                  children: [
                    SwitchListTile(
                      key: const ValueKey('wowpaper-scroll-with-pages'),
                      title: Text(
                        isZh ? '随桌面页面滑动移动' : 'Scroll wallpaper with home pages',
                      ),
                      subtitle: Text(
                        isZh
                            ? '关闭时壁纸始终居中锁定，避免多屏桌面产生偏移；开启后在切换主屏页面时平滑视差移动'
                            : 'Keep wallpaper centered and locked when off; pan smoothly across launcher pages when on',
                      ),
                      value: scrollWithPages,
                      onChanged: (value) => _set('scrollWithPages', value),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            isZh ? '定时轮换生效位置' : 'Scheduled rotation target',
                            style: theme.textTheme.bodyLarge,
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            key: const ValueKey('wowpaper-apply-target'),
                            spacing: 8,
                            runSpacing: 6,
                            children: [
                              for (final option in [
                                ('both', isZh ? '主屏幕与锁屏' : 'Home & Lock'),
                                ('home', isZh ? '仅主屏幕' : 'Home only'),
                                ('lock', isZh ? '仅锁屏' : 'Lock only'),
                              ])
                                ChoiceChip(
                                  label: Text(option.$2),
                                  selected: applyTarget == option.$1,
                                  visualDensity: VisualDensity.compact,
                                  onSelected: (_) =>
                                      _set('applyTarget', option.$1),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                SettingsGroup(
                  ht('hWallpaperQueueSystemRotation'),
                  children: [
                    _toggle(
                      'enabled',
                      'hWallpaperQueueAuto',
                      subtitle: canRotate
                          ? 'hWallpaperRotationAutoHint'
                          : 'hWallpaperRotationNoImages',
                      available: canRotate || enabled,
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  ht('hWallpaperQueueInterval'),
                                  style: theme.textTheme.bodyLarge,
                                ),
                              ),
                              WowStatusBadge(
                                label: _formatInterval(roundedMinutes, isZh),
                                color: tokens.accent,
                              ),
                            ],
                          ),
                          Slider(
                            min: 5,
                            max: 180,
                            divisions: 35,
                            value: minutes.clamp(5, 180).toDouble(),
                            label: _formatInterval(roundedMinutes, isZh),
                            onChanged: (value) =>
                                setState(() => _draftMinutes = value),
                            onChangeEnd: (value) =>
                                _set('minutes', value.round()),
                          ),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: [
                              for (final preset in const [15, 30, 60, 180])
                                ChoiceChip(
                                  label: Text(_formatInterval(preset, isZh)),
                                  selected: roundedMinutes == preset,
                                  visualDensity: VisualDensity.compact,
                                  onSelected: (_) => _set('minutes', preset),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    _toggle(
                      'shuffle',
                      'hWallpaperQueueShuffle',
                      subtitle: 'hWallpaperRotationRandomHint',
                    ),
                    _toggle(
                      'avoidRecent',
                      'hWallpaperQueueAvoidRecent',
                      subtitle: 'hWallpaperRotationRepeatHint',
                      available: random,
                    ),
                  ],
                ),
                SettingsGroup(
                  isZh ? '扩展壁纸格式' : 'Extended Wallpaper Formats',
                  children: [
                    SettingsMenuTile(
                      icon: Icons.public_rounded,
                      title: isZh ? '网页动态壁纸' : 'Web Live Wallpapers',
                      subtitle: isZh
                          ? '隔离 WebView 运行时、帧率/分辨率/联网与媒体桥接'
                          : 'Sandboxed WebView runtime, FPS, scale, network & media bridge',
                      onTap: () => WebWallpaperSheet.open(context),
                    ),
                    SettingsMenuTile(
                      icon: Icons.layers_rounded,
                      title: isZh ? '场景壁纸 (.mpkg)' : 'Scene Wallpapers (.mpkg)',
                      subtitle: isZh
                          ? '本地将 scene.pkg 转换为 .mpkg 并导入官方应用或导出'
                          : 'Convert scene.pkg to .mpkg for official import or export',
                      onTap: () => SceneWallpaperSheet.open(context),
                    ),
                  ],
                ),
                SettingsGroup(
                  ht('hWallpaperRotationConditions'),
                  children: [
                    _toggle('charging', 'hWallpaperQueueCharging'),
                    _toggle('unlocked', 'hWallpaperQueueUnlocked'),
                  ],
                ),
                SettingsGroup(
                  ht('hWallpaperRotationStatus'),
                  children: [
                    ListTile(
                      leading: const Icon(Icons.photo_filter_outlined),
                      title: Text(ht('hWallpaperRotationCandidate')),
                      subtitle: Text(switch (nextTitle) {
                        null => ht('hWallpaperRotationNoCandidate'),
                        '' => ht('hWallpaperQueueUntitled'),
                        final title => title,
                      }),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
                      child: Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size(0, 44),
                              ),
                              onPressed: nextTitle == null
                                  ? null
                                  : () => _candidateAction(apply: false),
                              icon: const Icon(
                                Icons.skip_next_rounded,
                                size: 18,
                              ),
                              label: Text(
                                ht('hWallpaperRotationSkipCandidate'),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: FilledButton.tonalIcon(
                              style: FilledButton.styleFrom(
                                minimumSize: const Size(0, 44),
                              ),
                              onPressed: nextTitle == null
                                  ? null
                                  : () => _candidateAction(apply: true),
                              icon: const Icon(Icons.check_rounded, size: 18),
                              label: Text(
                                ht('hWallpaperRotationApplyCandidate'),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                if (history.isNotEmpty)
                  SettingsGroup(
                    ht('hWallpaperQueueHistory'),
                    children: [
                      for (final run in history.take(8))
                        ListTile(
                          dense: true,
                          leading: Icon(
                            run['code'] == 'applied'
                                ? Icons.check_circle_outline
                                : Icons.info_outline,
                            size: 18,
                            color: run['code'] == 'applied'
                                ? tokens.success
                                : tokens.muted,
                          ),
                          title: Text(
                            ht(
                              wallpaperOutcomeLabels[run['code']] ??
                                  'hWallpaperFailed',
                            ),
                          ),
                          subtitle: Text(
                            [
                              if (run['title'] case final String title
                                  when title.isNotEmpty)
                                title,
                              if (run['time'] case final int time)
                                wallpaperQueueTime(context, time),
                            ].join(' · '),
                          ),
                        ),
                    ],
                  ),
              ],
            ),
    );
  }
}
