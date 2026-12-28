import 'settings_metadata.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../plugins/ingestion_preferences.dart';
import '../../plugins/source_registry.dart';
import '../../shared/widgets/wow_toast.dart';
import 'settings_location.dart';
import 'settings_template.dart';
import 'source_identity_icon.dart';
import 'source_widgets.dart';

/// Host settings screen for per-source-instance automatic offline ingestion.
/// Displays only the media types declared by each enabled source plugin.
class IngestionSettingsScreen extends ConsumerStatefulWidget {
  const IngestionSettingsScreen({super.key});

  @override
  ConsumerState<IngestionSettingsScreen> createState() =>
      _IngestionSettingsScreenState();
}

class _IngestionSettingsScreenState
    extends ConsumerState<IngestionSettingsScreen> {
  final Map<String, SourceDescription?> _descriptions = {};
  final _contexts = <String, String>{};
  final Set<String> _loadingIds = {};
  final Map<String, Object> _errors = {};

  bool _remote(
    WidgetRef ref,
    SourceRegistry registry,
    SourceInstance instance,
  ) {
    final manifest = inspectedManifest(ref, registry, instance.pluginId);
    if (manifest == null) return false;
    final grants = manifest.permissions;
    return grants.contains('download') &&
        grants.any(const {'http', 'smb', 'webdav'}.contains);
  }

  void _ensureLoaded(SourceRegistry registry, List<SourceInstance> instances) {
    for (final instance in instances) {
      final context = registry.browseSessionContext(instance.id);
      if (_contexts[instance.id] != context) {
        _descriptions.remove(instance.id);
        _errors.remove(instance.id);
        _loadingIds.remove(instance.id);
        _contexts[instance.id] = context;
      }
      if (_descriptions.containsKey(instance.id) ||
          _loadingIds.contains(instance.id)) {
        continue;
      }
      final cached = registry.cachedDescription(instance.id);
      if (cached != null) {
        _descriptions[instance.id] = cached;
        continue;
      }
      _loadingIds.add(instance.id);
      unawaited(
        registry
            .localSpecification(instance.id)
            .then((description) {
              if (!mounted ||
                  _contexts[instance.id] != context ||
                  context != registry.browseSessionContext(instance.id)) {
                return;
              }
              setState(() {
                _loadingIds.remove(instance.id);
                _descriptions[instance.id] = description;
                _errors.remove(instance.id);
              });
            })
            .catchError((Object error) {
              if (!mounted ||
                  _contexts[instance.id] != context ||
                  context != registry.browseSessionContext(instance.id)) {
                return;
              }
              setState(() {
                _loadingIds.remove(instance.id);
                _descriptions[instance.id] = null;
                _errors[instance.id] = error;
              });
            }),
      );
    }
  }

  String _mediaTypeLabel(IngestionMediaType type, bool isZh) => switch (type) {
    IngestionMediaType.image => isZh ? '图片' : 'Images',
    IngestionMediaType.animation =>
      isZh ? '动图（GIF / Ugoira）' : 'Animations (GIF / Ugoira)',
    IngestionMediaType.video => isZh ? '视频' : 'Videos',
  };

  IconData _mediaTypeIcon(IngestionMediaType type) => switch (type) {
    IngestionMediaType.image => Icons.image_outlined,
    IngestionMediaType.animation => Icons.gif_box_outlined,
    IngestionMediaType.video => Icons.movie_outlined,
  };

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final isZh = HostStrings.locale.languageCode == 'zh';
    final tokens = WowDesignTokens.of(context);
    final registryAsync = ref.watch(sourceRegistryProvider);
    final prefsAsync = ref.watch(ingestionPreferencesProvider);

    return Scaffold(
      appBar: AppBar(title: Text(isZh ? '入库设置' : 'Ingestion settings')),
      body: registryAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => SourceFailure(
          error,
          retry: () => ref.invalidate(sourceRegistryProvider),
        ),
        data: (registry) => prefsAsync.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (error, _) => SourceFailure(
            error,
            retry: () => ref.invalidate(ingestionPreferencesProvider),
          ),
          data: (prefs) => ListenableBuilder(
            listenable: Listenable.merge([
              registry.store,
              registry.gallery,
              prefs,
            ]),
            builder: (context, _) {
              final instances = registry.store.instances
                  .where(
                    (instance) =>
                        instance.enabled &&
                        instance.role == SourcePluginRole.content &&
                        _remote(ref, registry, instance) &&
                        registry.packages.isEnabled(instance.pluginId),
                  )
                  .toList();
              _ensureLoaded(registry, instances);

              return SettingsPageBody(
                children: [
                  SettingAnchor(
                    'app.ingestionAutoOffline',
                    child: SettingsGroup(
                      isZh ? '入库自动离线' : 'Automatic offline on import',
                      children: [
                        ListTile(
                          leading: const Icon(Icons.offline_pin_outlined),
                          title: Text(
                            isZh
                                ? '一库两态：默认仅入库元数据'
                                : 'Metadata-first library by default',
                          ),
                          subtitle: Text(
                            isZh
                                ? '开启下方对应来源与媒体类型后，点击入库或标星时会弹出即时配置面板，选择清晰度与多 P 后将媒体落地到系统公共图库（MediaStore）并与本地图库双向绑定。'
                                : 'When enabled for a source and media type below, importing or starring opens an instant options sheet to pick quality and parts, saving files to public MediaStore with bidirectional library links.',
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (instances.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 24,
                      ),
                      child: Text(
                        isZh
                            ? '当前没有已启用的远端/内容来源实例。'
                            : 'No enabled content source instances.',
                        style: Theme.of(
                          context,
                        ).textTheme.bodyMedium?.copyWith(color: tokens.muted),
                      ),
                    )
                  else
                    for (final instance in instances)
                      _buildInstanceGroup(
                        context,
                        registry,
                        prefs,
                        instance,
                        isZh,
                      ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildInstanceGroup(
    BuildContext context,
    SourceRegistry registry,
    IngestionPreferencesStore prefs,
    SourceInstance instance,
    bool isZh,
  ) {
    final loading = _loadingIds.contains(instance.id);
    final description =
        registry.cachedDescription(instance.id) ?? _descriptions[instance.id];
    final declared = declaredIngestionMediaTypes(description);
    final error = _errors[instance.id];

    return SettingsGroup(
      instance.name,
      children: [
        if (loading)
          ListTile(
            leading: SourceIdentityIcon(instance.id),
            title: Text(isZh ? '正在读取来源能力…' : 'Loading source capabilities…'),
            trailing: const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          )
        else if (error != null && declared.isEmpty)
          ListTile(
            leading: SourceIdentityIcon(instance.id),
            title: Text(isZh ? '未能读取来源能力' : 'Could not load capabilities'),
            subtitle: Text(sourceError(error)),
            trailing: TextButton(
              onPressed: () {
                setState(() {
                  _descriptions.remove(instance.id);
                  _errors.remove(instance.id);
                });
              },
              child: Text(ht('hRetry662')),
            ),
          )
        else if (declared.isEmpty)
          ListTile(
            leading: SourceIdentityIcon(instance.id),
            title: Text(
              isZh
                  ? '此来源未声明可离线的媒体类型'
                  : 'This source declares no offlineable media types',
            ),
          )
        else
          for (final type in declared)
            settingsSwitchTile(
              key: ValueKey('ingestion-toggle:${instance.id}:${type.name}'),
              secondary: Icon(_mediaTypeIcon(type)),
              title: Text(_mediaTypeLabel(type, isZh)),
              subtitle: Text(
                isZh
                    ? '入库或标星时弹出清晰度与多 P 配置'
                    : 'Prompt for quality & parts on import or star',
              ),
              value: prefs.autoOfflineEnabled(instance.id, type),
              onChanged: (value) async {
                try {
                  await prefs.setAutoOffline(instance.id, type, value);
                } catch (err) {
                  if (context.mounted) {
                    showWowToast(
                      context,
                      sourceError(err),
                      tone: WowToastTone.error,
                    );
                  }
                }
              },
            ),
      ],
    );
  }
}
