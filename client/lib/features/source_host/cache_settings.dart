import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import '../../core/design_tokens.dart';
import '../../core/host_cache.dart';
import '../../core/host_strings.dart';
import '../../plugins/source_downloads.dart';
import '../../plugins/source_registry.dart';
import 'settings_summary.dart';
import 'settings_template.dart';
import 'source_widgets.dart';
import 'storage_ledger_settings.dart' show reviewCacheCleanup;
import '../../shared/widgets/wow_toast.dart';

class CacheSettings extends ConsumerStatefulWidget {
  const CacheSettings({super.key});
  @override
  ConsumerState<CacheSettings> createState() => _CacheSettingsState();
}

class _CacheSettingsState extends ConsumerState<CacheSettings> {
  late Future<Map<String, CacheUsage>> _usage;
  bool _clearing = false;
  CacheClearResult? _result;
  @override
  void initState() {
    super.initState();
    _usage = _measure();
  }

  Future<Map<String, CacheUsage>> _measure() async {
    final cache = await hostCacheManager;
    final temp = await cache.inspect();
    final support = await getApplicationSupportDirectory();
    final protected = await Future.wait([
      directoryUsage(Directory('${support.path}/host-library')),
      directoryUsage(Directory('${support.path}/creator-library')),
      directoryUsage(Directory('${support.path}/local-favorites')),
      directoryUsage(Directory('${support.path}/source-plugins')),
    ]);
    final registry = await ref.read(sourceRegistryProvider.future);
    final records = SourceDownloadStore(
      registry.store.preferences,
      database: await registry.hostDatabase,
    ).load();
    final uris = records
        .where((task) => task.status == 'completed')
        .map((t) => t.localUri)
        .whereType<String>()
        .toSet()
        .toList();
    CacheUsage saved;
    try {
      if (Platform.isAndroid) {
        final stats = await const MethodChannel(
          'io.wowgallery.wowgallery/source_platform',
        ).invokeMapMethod<String, dynamic>('statSavedMedia', {'uris': uris});
        final unknown = (stats?['unknown'] as num?)?.toInt() ?? uris.length;
        saved = CacheUsage(
          unknown == 0 ? (stats?['bytes'] as num?)?.toInt() : null,
          (stats?['files'] as num?)?.toInt() ?? uris.length,
          unreadable: unknown,
        );
      } else {
        var total = 0, unknown = 0;
        for (final uri in uris) {
          try {
            final parsed = Uri.parse(uri);
            if (parsed.scheme != 'file') throw const FileSystemException();
            total += await File.fromUri(parsed).length();
          } catch (_) {
            unknown++;
          }
        }
        saved = CacheUsage(
          unknown == 0 ? total : null,
          uris.length,
          unreadable: unknown,
        );
      }
    } catch (_) {
      saved = CacheUsage(null, uris.length, unreadable: uris.length);
    }
    final metadata = protected.take(3).toList();
    return {
      'browsing': temp[CacheCategory.browsing]!,
      'sharing': temp[CacheCategory.sharing]!,
      'mixedFeed': CacheUsage(
        await (await registry.mixedFeedCache)?.usage() ?? 0,
        0,
      ),
      'metadata': CacheUsage(
        metadata.any((v) => v.bytes == null)
            ? null
            : metadata.fold<int>(0, (sum, v) => sum + v.bytes!),
        metadata.fold<int>(0, (sum, v) => sum + v.files),
      ),
      'plugins': protected.last,
      'saved': saved,
    };
  }

  Future<void> _clear(CacheCategory category) async {
    setState(() => _clearing = true);
    try {
      final cache = await hostCacheManager;
      if (!mounted) return;
      final result = await reviewCacheCleanup(context, cache, {category});
      if (mounted && result != null) {
        setState(() {
          _result = result;
          _usage = _measure();
        });
      }
    } catch (error) {
      if (mounted) {
        showWowToast(context, sourceError(error), tone: WowToastTone.error);
      }
    } finally {
      if (mounted) setState(() => _clearing = false);
    }
  }

  Future<void> _refreshUsage() {
    final future = _measure();
    setState(() => _usage = future);
    return future.then((_) {}, onError: (_) {});
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final l = HostStrings.messages;
    return Scaffold(
      appBar: AppBar(title: Text(l.cacheTitle)),
      body: FutureBuilder<Map<String, CacheUsage>>(
        future: _usage,
        builder: (context, state) {
          if (state.hasError) {
            return SourceFailure(
              state.error!,
              retry: () => setState(() => _usage = _measure()),
            );
          }
          if (!state.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          return SettingsPageBody(
            onRefresh: _clearing ? null : _refreshUsage,
            children: [
              SettingsGroup(
                ht('hOpsTemporary'),
                children: [
                  for (final pair in {
                    'browsing': (l.browseTemp, Icons.cached_rounded),
                    'sharing': (l.exportsTemp, Icons.ios_share_outlined),
                    'mixedFeed': (
                      ht('hMixedFeedCacheMiB'),
                      Icons.dynamic_feed_outlined,
                    ),
                  }.entries)
                    SettingsValueRow(
                      pair.value.$1,
                      state.data![pair.key]!.bytes == null
                          ? l.unknownSize
                          : HostStrings.bytes(state.data![pair.key]!.bytes!),
                      leading: Icon(pair.value.$2, size: 20),
                      subtitle: pair.key == 'mixedFeed'
                          ? null
                          : l.fileCount(state.data![pair.key]!.files),
                    ),
                ],
              ),
              SettingsGroup(
                ht('hSettingsCleanup'),
                children: [
                  Padding(
                    padding: const EdgeInsets.all(WowDesignTokens.space16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        FilledButton.tonalIcon(
                          onPressed: _clearing
                              ? null
                              : () => _clear(CacheCategory.browsing),
                          icon: const Icon(
                            Icons.cleaning_services_outlined,
                            size: 18,
                          ),
                          label: Text(l.clearBrowsing),
                        ),
                        const SizedBox(height: WowDesignTokens.space8),
                        FilledButton.tonalIcon(
                          onPressed: _clearing
                              ? null
                              : () => _clear(CacheCategory.sharing),
                          icon: const Icon(
                            Icons.delete_sweep_outlined,
                            size: 18,
                          ),
                          label: Text(l.clearSharing),
                        ),
                        if (_clearing)
                          const Padding(
                            padding: EdgeInsets.only(
                              top: WowDesignTokens.space12,
                            ),
                            child: LinearProgressIndicator(),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              if (_result case final result?)
                SettingsStatusBanner(
                  tone: result.failures.isEmpty
                      ? SettingsBannerTone.success
                      : SettingsBannerTone.warning,
                  message: l.cacheResults(
                    HostStrings.bytes(result.deletedBytes),
                    result.skipped,
                    result.failures.length,
                  ),
                ),
              SettingsGroup(
                ht('hSettingsStorageTitle'),
                footer: l.cacheExplain,
                children: [
                  for (final pair in {
                    'metadata': (l.protectedMetadata, Icons.storage_outlined),
                    'plugins': (l.protectedPlugins, Icons.extension_outlined),
                    'saved': (l.savedMedia, Icons.folder_special_outlined),
                  }.entries)
                    SettingsValueRow(
                      pair.value.$1,
                      state.data![pair.key]!.bytes == null
                          ? l.unknownSize
                          : HostStrings.bytes(state.data![pair.key]!.bytes!),
                      leading: Icon(pair.value.$2, size: 20),
                      subtitle: l.fileCount(state.data![pair.key]!.files),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}
