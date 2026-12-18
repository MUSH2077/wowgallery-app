import 'package:flutter/material.dart';

import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../shared/widgets/wow_containers.dart';
import '../../shared/widgets/wow_toast.dart';
import 'wallpaper_queue_screen.dart';
import 'wallpaper_queue_state.dart';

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

  // Keep each optimistic control visible while the native policy writes are
  // serialized. A reply for one value cannot erase a newer intent.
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

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final entries = wallpaperQueueRows(_state, 'entries');
    final staticCount = entries.where((entry) => entry['video'] != true).length;
    final canRotate = staticCount > 0;
    final enabled = _value('enabled') == true;
    final random = _value('shuffle') == true;
    final minutes =
        _draftMinutes ?? (_value('minutes') as num? ?? 60).toDouble();
    final nextAt = (_state?['nextAt'] as num?)?.toInt() ?? 0;
    final history = wallpaperQueueRows(_state, 'history');
    final nextTitle = _state?['nextTitle'] as String?;
    return Scaffold(
      appBar: AppBar(title: Text(ht('hWowPaperSettings'))),
      body: _state == null
          ? Center(
              child: _loading
                  ? const CircularProgressIndicator()
                  : TextButton(
                      onPressed: _load,
                      child: Text(ht('hWallpaperQueueUnavailable')),
                    ),
            )
          : ListView(
              children: [
                ListTile(
                  leading: const Icon(Icons.video_library_outlined),
                  title: Text(ht('hWallpaperQueue')),
                  subtitle: Text(ht('hWallpaperRotationPool', [staticCount])),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () async {
                    await Navigator.of(context).push<void>(
                      MaterialPageRoute(
                        builder: (_) => const WallpaperQueueScreen(),
                      ),
                    );
                    if (mounted) await _load();
                  },
                ),
                const Divider(),
                _heading(context, 'hWallpaperQueueSystemRotation'),
                _toggle(
                  'enabled',
                  'hWallpaperQueueAuto',
                  subtitle: canRotate
                      ? 'hWallpaperRotationAutoHint'
                      : 'hWallpaperRotationNoImages',
                  available: canRotate || enabled,
                ),
                ListTile(
                  title: Text(ht('hWallpaperQueueInterval')),
                  trailing: Text(HostStrings.number(minutes.round())),
                  subtitle: Slider(
                    min: 5,
                    max: 180,
                    divisions: 35,
                    value: minutes.clamp(5, 180).toDouble(),
                    label: HostStrings.number(minutes.round()),
                    onChanged: (value) => setState(() => _draftMinutes = value),
                    onChangeEnd: (value) => _set('minutes', value.round()),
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
                const Divider(),
                _heading(context, 'hWallpaperRotationConditions'),
                _toggle('charging', 'hWallpaperQueueCharging'),
                _toggle('unlocked', 'hWallpaperQueueUnlocked'),
                const Divider(),
                _heading(context, 'hWallpaperRotationStatus'),
                ListTile(
                  title: Text(ht('hWallpaperQueueNext')),
                  subtitle: Text(
                    enabled && nextAt > 0
                        ? wallpaperQueueTime(context, nextAt)
                        : ht('hWallpaperRotationInactive'),
                  ),
                ),
                ListTile(
                  title: Text(ht('hWallpaperRotationCandidate')),
                  subtitle: Text(switch (nextTitle) {
                    null => ht('hWallpaperRotationNoCandidate'),
                    '' => ht('hWallpaperQueueUntitled'),
                    final title => title,
                  }),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: WowDesignTokens.space16,
                  ),
                  child: Wrap(
                    spacing: WowDesignTokens.space8,
                    children: [
                      OutlinedButton(
                        onPressed: nextTitle == null
                            ? null
                            : () => _candidateAction(apply: false),
                        child: Text(ht('hWallpaperRotationSkipCandidate')),
                      ),
                      OutlinedButton(
                        onPressed: nextTitle == null
                            ? null
                            : () => _candidateAction(apply: true),
                        child: Text(ht('hWallpaperRotationApplyCandidate')),
                      ),
                    ],
                  ),
                ),
                if (history.isNotEmpty) ...[
                  _heading(context, 'hWallpaperQueueHistory'),
                  for (final run in history)
                    ListTile(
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
              ],
            ),
    );
  }

  Widget _heading(BuildContext context, String label) => Padding(
    padding: const EdgeInsets.fromLTRB(
      WowDesignTokens.space16,
      WowDesignTokens.space12,
      WowDesignTokens.space16,
      WowDesignTokens.space4,
    ),
    child: Text(ht(label), style: Theme.of(context).textTheme.titleMedium),
  );
}
