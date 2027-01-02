import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../core/design_tokens.dart';
import '../../core/error_message.dart';
import '../../core/host_strings.dart';
import '../../plugins/source_registry.dart';
import '../../shared/images/source_icon_tint.dart';
import '../../shared/widgets/wow_components.dart';
import 'settings_template.dart';
import 'source_branding.dart';
import 'source_identity_icon.dart';
import '../../shared/widgets/wow_toast.dart';

const List<int> _kPresetThemeColors = [
  0xFF0096FA, // Pixiv Blue
  0xFFFB7299, // Bilibili Pink
  0xFF1D9BF0, // X Sky
  0xFF10B981, // Emerald
  0xFF8B5CF6, // Violet
  0xFFF59E0B, // Amber
  0xFFF43F5E, // Rose
  0xFF14B8A6, // Teal
  0xFF6366F1, // Indigo
  0xFFF97316, // Orange
  0xFFA16207, // Ochre
  kDefaultSourceAvatarColor, // Neutral Grey
];

/// Unified plugin appearance settings subpage: lets users customize any source
/// instance's avatar and theme color. Setting only a theme color automatically
/// tints and persists the themed avatar inside plugin storage.
class SourceAppearanceSettings extends ConsumerStatefulWidget {
  const SourceAppearanceSettings(this.registry, this.instanceId, {super.key});

  final SourceRegistry registry;
  final String instanceId;

  @override
  ConsumerState<SourceAppearanceSettings> createState() =>
      _SourceAppearanceSettingsState();
}

class _SourceAppearanceSettingsState
    extends ConsumerState<SourceAppearanceSettings> {
  final TextEditingController _hexController = TextEditingController();
  SourceBranding? _manifestBranding;
  bool _busy = false;
  String? _hexError;

  @override
  void initState() {
    super.initState();
    unawaited(_loadManifestBranding());
  }

  Future<void> _loadManifestBranding() async {
    final instance = widget.registry.store.metadata(widget.instanceId);
    if (instance == null) return;
    final pkg = await widget.registry.packages.active(instance.pluginId);
    if (!mounted) return;
    final manifestBrand = pkg?.manifest.branding;
    final effective = widget.registry.appearance.effectiveBranding(
      widget.instanceId,
      manifestBrand,
    );
    setState(() {
      _manifestBranding = manifestBrand;
      if (effective?.color != null) {
        _hexController.text = _toHex(effective!.color!);
      }
    });
  }

  @override
  void dispose() {
    _hexController.dispose();
    super.dispose();
  }

  static String _toHex(int argb) =>
      '#${(argb & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

  static int? _parseHex(String raw) {
    var cleaned = raw.trim().toUpperCase();
    if (cleaned.startsWith('#')) cleaned = cleaned.substring(1);
    if (cleaned.length == 8) cleaned = cleaned.substring(2);
    if (!RegExp(r'^[0-9A-F]{6}$').hasMatch(cleaned)) return null;
    return 0xFF000000 | int.parse(cleaned, radix: 16);
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _hexError = null;
    });
    try {
      await action();
      if (mounted) {
        ref.invalidate(sourceBrandingProvider(widget.instanceId));
      }
    } catch (error) {
      if (mounted) {
        showWowToast(context, renderError(error), tone: WowToastTone.error);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickAvatar() => _run(() async {
    final picked = await widget.registry.pickImageSearchInput();
    if (picked == null) return;
    try {
      final bytes = await picked.readBytes();
      await widget.registry.appearance.setCustomAvatar(
        widget.instanceId,
        bytes,
        _manifestBranding,
      );
    } finally {
      await picked.close();
    }
  });

  Future<void> _selectColor(int? color, {bool inheritManifest = false}) =>
      _run(() async {
        await widget.registry.appearance.setThemeColor(
          widget.instanceId,
          color,
          _manifestBranding,
          inheritManifest: inheritManifest,
        );
        final effective = widget.registry.appearance.effectiveBranding(
          widget.instanceId,
          _manifestBranding,
        );
        if (mounted) {
          _hexController.text = effective?.color == null
              ? ''
              : _toHex(effective!.color!);
        }
      });

  Future<void> _applyCustomHex() async {
    final parsed = _parseHex(_hexController.text);
    if (parsed == null) {
      setState(() => _hexError = ht('hSourceAppearanceInvalidHex'));
      return;
    }
    await _selectColor(parsed);
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final instance = widget.registry.store.metadata(widget.instanceId);
    final tokens = WowDesignTokens.of(context);

    return ListenableBuilder(
      listenable: widget.registry.appearance,
      builder: (context, _) {
        final cfg = widget.registry.appearance.configFor(widget.instanceId);
        final effective = widget.registry.appearance.effectiveBranding(
          widget.instanceId,
          _manifestBranding,
        );
        final activeColor = effective?.color;
        final activeRgb = activeColor == null ? null : (activeColor & 0xFFFFFF);

        final avatarStatus = cfg.hasCustomAvatar
            ? ht('hSourceAppearanceAvatarCustom')
            : activeColor != null
            ? ht('hSourceAppearanceAvatarTinted')
            : ht('hSourceAppearanceAvatarDefaultGrey');

        return SettingsPageBody(
          children: [
            WowSurfaceCard(
              margin: const EdgeInsets.only(bottom: WowDesignTokens.space16),
              padding: const EdgeInsets.all(WowDesignTokens.space16),
              child: Row(
                children: [
                  SourceIdentityIcon(
                    widget.instanceId,
                    size: 68,
                    heroTag: sourceIdentityHeroTag(widget.instanceId),
                  ),
                  const SizedBox(width: WowDesignTokens.space16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          instance?.name ?? widget.instanceId,
                          style: Theme.of(context).textTheme.titleMedium,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: WowDesignTokens.space4),
                        Text(
                          avatarStatus,
                          style: Theme.of(
                            context,
                          ).textTheme.bodySmall?.copyWith(color: tokens.muted),
                        ),
                        const SizedBox(height: WowDesignTokens.space8),
                        Wrap(
                          spacing: WowDesignTokens.space8,
                          runSpacing: WowDesignTokens.space4,
                          children: [
                            SourceBrandBadge(
                              widget.instanceId,
                              instance?.name ?? widget.instanceId,
                            ),
                            if (activeColor != null)
                              SourceMediaBadge(
                                widget.instanceId,
                                _toHex(activeColor),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (_busy)
              const Padding(
                padding: EdgeInsets.only(bottom: WowDesignTokens.space12),
                child: LinearProgressIndicator(),
              ),
            SettingsGroup(
              ht('hSourceAppearanceAvatar'),
              children: [
                ListTile(
                  key: const ValueKey('source-appearance:pick-avatar'),
                  leading: const Icon(Icons.photo_library_outlined),
                  title: Text(ht('hSourceAppearanceChooseAvatar')),
                  subtitle: Text(ht('hSourceAppearanceChooseAvatarHint')),
                  trailing: const Icon(Icons.chevron_right),
                  enabled: !_busy,
                  onTap: _pickAvatar,
                ),
                if (cfg.hasCustomAvatar)
                  ListTile(
                    key: const ValueKey('source-appearance:reset-avatar'),
                    leading: const Icon(Icons.auto_fix_high_outlined),
                    title: Text(ht('hSourceAppearanceUseAutoAvatar')),
                    subtitle: Text(ht('hSourceAppearanceUseAutoAvatarHint')),
                    enabled: !_busy,
                    onTap: () => _run(
                      () => widget.registry.appearance.resetAvatarToAuto(
                        widget.instanceId,
                        _manifestBranding,
                      ),
                    ),
                  ),
              ],
            ),
            SettingsGroup(
              ht('hSourceAppearanceThemeColor'),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    WowDesignTokens.space16,
                    WowDesignTokens.space12,
                    WowDesignTokens.space16,
                    WowDesignTokens.space12,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        ht('hSourceAppearanceThemeColorHint'),
                        style: Theme.of(
                          context,
                        ).textTheme.bodySmall?.copyWith(color: tokens.muted),
                      ),
                      const SizedBox(height: WowDesignTokens.space12),
                      Wrap(
                        spacing: WowDesignTokens.space12,
                        runSpacing: WowDesignTokens.space12,
                        children: [
                          for (final swatch in _kPresetThemeColors)
                            _ColorSwatchButton(
                              color: Color(swatch),
                              selected: activeRgb == (swatch & 0xFFFFFF),
                              enabled: !_busy,
                              onTap: () => _selectColor(swatch),
                            ),
                        ],
                      ),
                      const SizedBox(height: WowDesignTokens.space16),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              key: const ValueKey(
                                'source-appearance:hex-input',
                              ),
                              controller: _hexController,
                              enabled: !_busy,
                              decoration: InputDecoration(
                                labelText: ht('hSourceAppearanceHexLabel'),
                                hintText: '#0096FA',
                                errorText: _hexError,
                                isDense: true,
                              ),
                              onSubmitted: (_) => _applyCustomHex(),
                            ),
                          ),
                          const SizedBox(width: WowDesignTokens.space8),
                          FilledButton.tonal(
                            key: const ValueKey('source-appearance:hex-apply'),
                            onPressed: _busy ? null : _applyCustomHex,
                            child: Text(ht('hSourceAppearanceApplyColor')),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                ListTile(
                  key: const ValueKey('source-appearance:clear-color'),
                  leading: const Icon(Icons.format_color_reset_outlined),
                  title: Text(ht('hSourceAppearanceClearColor')),
                  subtitle: Text(ht('hSourceAppearanceClearColorHint')),
                  enabled: !_busy && activeColor != null,
                  onTap: () => _selectColor(null),
                ),
                ListTile(
                  key: const ValueKey('source-appearance:reset-all'),
                  leading: const Icon(Icons.restart_alt_outlined),
                  title: Text(ht('hSourceAppearanceResetDefault')),
                  enabled: !_busy,
                  onTap: () => _run(() async {
                    await widget.registry.appearance.resetAllToDefault(
                      widget.instanceId,
                      _manifestBranding,
                    );
                    if (mounted) {
                      _hexController.text = _manifestBranding?.color == null
                          ? ''
                          : _toHex(_manifestBranding!.color!);
                    }
                  }),
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}

class _ColorSwatchButton extends StatelessWidget {
  const _ColorSwatchButton({
    required this.color,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  final Color color;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = sourceContrast(color);
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: BorderRadius.circular(WowDesignTokens.pillRadius),
        child: SizedBox(
          width: 48,
          height: 48,
          child: Center(
            child: Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: color,
                shape: BoxShape.circle,
                border: Border.all(
                  color: selected
                      ? Theme.of(context).colorScheme.onSurface
                      : Colors.white.withValues(alpha: 0.35),
                  width: selected ? 2.5 : 1.2,
                ),
              ),
              child: selected ? Icon(Icons.check, size: 18, color: fg) : null,
            ),
          ),
        ),
      ),
    );
  }
}
