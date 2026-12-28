import '../../shared/widgets/wow_containers.dart' show showWowActionSheet;
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../core/visual_quality_tier.dart';
import '../../plugins/source_instance_directory.dart';
import '../../plugins/source_registry.dart';
import '../../shared/widgets/shaders/wow_2d_shaders.dart';
import 'image_search_catalog.dart';

const String _kQuickImageSearchEnginesPrefKey =
    'wowgallery_quick_image_search_engines_v1';

class QuickImageSearchChoice {
  const QuickImageSearchChoice({
    required this.engineIds,
    this.startWithCrop = false,
    this.autoSubmit = false,
  });

  final List<String> engineIds;
  final bool startWithCrop;
  final bool autoSubmit;
}

class _EmbeddedEngineEntry {
  const _EmbeddedEngineEntry({
    required this.instance,
    required this.provider,
    required this.configured,
    required this.enabled,
  });

  final SourceInstance instance;
  final SourceImageSearchProvider provider;
  final bool configured;
  final bool enabled;

  bool get ready =>
      enabled &&
      configured &&
      provider.structuredEnabled &&
      provider.delivery != 'web';
}

/// Shows a sleek 2D glass embedded-only image search quick sheet (T-20).
/// Never lists external browser website shortcuts.
Future<QuickImageSearchChoice?> showQuickEmbeddedImageSearchSheet(
  BuildContext context, {
  required SourceRegistry registry,
  File? previewFile,
  int? pageNumber,
}) {
  return showWowActionSheet<QuickImageSearchChoice>(
    context: context,
    backgroundColor: Colors.transparent,
    showDragHandle: false,
    bottomOnly: true,
    maxWidth: 640,
    builder: (sheetCtx) => _QuickEmbeddedImageSearchSheet(
      registry: registry,
      previewFile: previewFile,
      pageNumber: pageNumber,
    ),
  );
}

class _QuickEmbeddedImageSearchSheet extends StatefulWidget {
  const _QuickEmbeddedImageSearchSheet({
    required this.registry,
    this.previewFile,
    this.pageNumber,
  });

  final SourceRegistry registry;
  final File? previewFile;
  final int? pageNumber;

  @override
  State<_QuickEmbeddedImageSearchSheet> createState() =>
      _QuickEmbeddedImageSearchSheetState();
}

class _QuickEmbeddedImageSearchSheetState
    extends State<_QuickEmbeddedImageSearchSheet> {
  bool _loading = true;
  Object? _error;
  List<_EmbeddedEngineEntry> _entries = const [];
  final Set<String> _selected = <String>{};

  @override
  void initState() {
    super.initState();
    _loadEngines();
  }

  Future<void> _loadEngines() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final directory = await SourceInstanceDirectory.resolve(
        widget.registry.store.instances,
        widget.registry.packages.inspect,
      );
      final items = <_EmbeddedEngineEntry>[];
      for (final instance in directory.imageSearch) {
        final pkg = await widget.registry.packages.inspect(instance.pluginId);
        final provider = pkg?.manifest.imageSearchProvider;
        if (provider == null || provider.delivery == 'web') continue;
        final configured = await imageSearchInstanceConfigured(
          widget.registry,
          instance.id,
          provider,
        );
        final enabled =
            instance.enabled &&
            widget.registry.packages.isEnabled(instance.pluginId);
        items.add(
          _EmbeddedEngineEntry(
            instance: instance,
            provider: provider,
            configured: configured,
            enabled: enabled,
          ),
        );
      }

      final prefs = widget.registry.store.preferences;
      final saved = prefs.getStringList(_kQuickImageSearchEnginesPrefKey) ?? [];
      final readyIds = items
          .where((e) => e.ready)
          .map((e) => e.instance.id)
          .toSet();
      final preselected = saved.where(readyIds.contains).toSet();
      if (preselected.isEmpty) {
        preselected.addAll(readyIds);
      }

      if (!mounted) return;
      setState(() {
        _entries = items;
        _selected
          ..clear()
          ..addAll(preselected.take(8));
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error;
        _loading = false;
      });
    }
  }

  Future<void> _persistSelection() async {
    await widget.registry.store.preferences.setStringList(
      _kQuickImageSearchEnginesPrefKey,
      _selected.toList(),
    );
  }

  Future<void> _launch({required bool crop, required bool autoSubmit}) async {
    if (_selected.isEmpty) return;
    await _persistSelection();
    if (!mounted) return;
    Navigator.of(context).pop(
      QuickImageSearchChoice(
        engineIds: _selected.toList(),
        startWithCrop: crop,
        autoSubmit: autoSubmit,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final tokens = WowDesignTokens.of(context);
    final theme = Theme.of(context);

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      child: WowGlassSurface(
        tier: VisualQualityTier.tier1Balanced,
        borderRadius: BorderRadius.circular(24),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(
                  color: tokens.muted.withValues(alpha: 0.4),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            Row(
              children: [
                if (widget.previewFile != null &&
                    widget.previewFile!.existsSync())
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Image.file(
                      widget.previewFile!,
                      width: 44,
                      height: 44,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => Container(
                        width: 44,
                        height: 44,
                        color: tokens.subtle,
                        child: Icon(
                          Icons.image_search_rounded,
                          color: tokens.accent,
                        ),
                      ),
                    ),
                  )
                else
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: tokens.accent.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      Icons.image_search_rounded,
                      color: tokens.accent,
                    ),
                  ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        ht('hImageSearchTitle'),
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        widget.pageNumber != null
                            ? '内嵌搜图引擎 · 第 ${widget.pageNumber} 页'
                            : '仅使用应用内嵌搜图引擎',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: tokens.muted,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: ht('hImageSearchManage'),
                  icon: const Icon(Icons.tune_rounded),
                  onPressed: () {
                    final router = GoRouter.of(context);
                    Navigator.of(context).pop();
                    router.push('/image-search/services');
                  },
                ),
              ],
            ),
            const SizedBox(height: 14),
            if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 20),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_error != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text('$_error', style: TextStyle(color: tokens.danger)),
              )
            else if (_entries.isEmpty)
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: tokens.subtle,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '尚未安装内嵌搜图引擎',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '前往插件中心安装 SauceNAO、Trace.moe、IQDB 等内嵌搜图插件后，即可在此直接搜图并跳转站内作品。',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: tokens.muted,
                      ),
                    ),
                    const SizedBox(height: 12),
                    FilledButton.tonalIcon(
                      onPressed: () {
                        final router = GoRouter.of(context);
                        Navigator.of(context).pop();
                        router.push('/plugins');
                      },
                      icon: const Icon(Icons.extension_outlined),
                      label: const Text('前往插件中心'),
                    ),
                  ],
                ),
              )
            else ...[
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final entry in _entries)
                    FilterChip(
                      key: ValueKey('quick-search-engine-${entry.instance.id}'),
                      selected: _selected.contains(entry.instance.id),
                      showCheckmark: entry.ready,
                      avatar: entry.ready
                          ? null
                          : Icon(
                              Icons.key_outlined,
                              size: 16,
                              color: tokens.warning,
                            ),
                      label: Text(
                        entry.ready
                            ? entry.instance.name
                            : '${entry.instance.name}（需配置）',
                      ),
                      onSelected: (checked) {
                        if (!entry.ready) {
                          final router = GoRouter.of(context);
                          Navigator.of(context).pop();
                          router.push('/image-search/services');
                          return;
                        }
                        setState(() {
                          if (checked) {
                            if (_selected.length < 8) {
                              _selected.add(entry.instance.id);
                            }
                          } else {
                            _selected.remove(entry.instance.id);
                          }
                        });
                      },
                    ),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  OutlinedButton.icon(
                    key: const ValueKey('quick-image-search-crop'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 48),
                    ),
                    onPressed: _selected.isEmpty
                        ? null
                        : () => _launch(crop: true, autoSubmit: false),
                    icon: const Icon(Icons.crop_rounded, size: 18),
                    label: const Text('框选裁切'),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      key: const ValueKey('quick-image-search-go'),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 48),
                      ),
                      onPressed: _selected.isEmpty
                          ? null
                          : () => _launch(crop: false, autoSubmit: true),
                      icon: const Icon(Icons.image_search_rounded, size: 18),
                      label: Text(
                        _selected.isEmpty
                            ? '请选择搜图引擎'
                            : '立即搜图（${_selected.length}）',
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
