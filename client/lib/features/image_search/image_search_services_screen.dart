import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/host_strings.dart';
import '../../core/localization.dart';
import '../../plugins/plugin_packages.dart';
import '../../plugins/plugin_runtime.dart';
import '../../plugins/source_instance_directory.dart';
import '../../plugins/source_registry.dart';
import '../source_host/source_widgets.dart';
import 'image_search_feedback.dart';

/// Services use the same signed packages and per-instance authentication forms,
/// but have their own directory and are never offered as browsing sources.
class ImageSearchServicesScreen extends ConsumerWidget {
  const ImageSearchServicesScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) => ref
      .watch(sourceRegistryProvider)
      .when(
        data: (registry) => _Services(registry),
        loading: () =>
            const Scaffold(body: Center(child: CircularProgressIndicator())),
        error: (error, _) => Scaffold(body: ImageSearchFailure(error)),
      );
}

class _Services extends StatefulWidget {
  const _Services(this.registry);
  final SourceRegistry registry;
  @override
  State<_Services> createState() => _ServicesState();
}

typedef _ServiceCatalog = ({
  SourceInstanceDirectory instances,
  List<SourcePackage> packages,
  List<String> failures,
});

class _ServicesState extends State<_Services> {
  late Future<_ServiceCatalog> _directory;
  StreamSubscription<int>? _activation;
  bool _busy = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _directory = _load();
    widget.registry.store.addListener(_reload);
    _activation = widget.registry.packages.activationChanges.listen(
      (_) => _reload(),
    );
  }

  Future<_ServiceCatalog> _load() async {
    final revision = widget.registry.packages.activationRevision;
    final directory = await SourceInstanceDirectory.resolve(
      widget.registry.store.instances,
      widget.registry.packages.inspect,
    );
    final packages = <SourcePackage>[];
    final failures = <String>[];
    for (final id in widget.registry.packages.pluginIds) {
      try {
        final package = await widget.registry.packages.inspect(id);
        if (package?.manifest.role == SourcePluginRole.imageSearch &&
            widget.registry.packages.isEnabled(id)) {
          packages.add(package!);
        }
      } catch (error) {
        if (widget.registry.packages.activationRevision != revision ||
            error is PluginExecutionException &&
                const {'cancelled', 'auth_changed'}.contains(error.code)) {
          rethrow;
        }
        // A failed verification is an explicit repair row, never a content
        // source and never a reason to hide independently healthy services.
        failures.add(id);
      }
    }
    if (widget.registry.packages.activationRevision != revision) {
      throw const PluginExecutionException(
        'Service directory changed',
        code: 'auth_changed',
      );
    }
    return (instances: directory, packages: packages, failures: failures);
  }

  void _reload() {
    if (mounted) {
      setState(() {
        _directory = _load();
      });
    }
  }

  Future<void> _add(SourcePackage package) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final current = await widget.registry.packages.inspect(
        package.manifest.id,
      );
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      if (current == null ||
          current.source != package.source ||
          jsonEncode(current.manifest.toJson()) !=
              jsonEncode(package.manifest.toJson()) ||
          current.manifest.role != SourcePluginRole.imageSearch ||
          !widget.registry.packages.isEnabled(current.manifest.id)) {
        throw StateError('Service package changed');
      }
      final instance = await widget.registry.store.add(
        current.manifest.id,
        current.manifest.nameFor(uiLocaleCode(HostStrings.locale)),
        role: SourcePluginRole.imageSearch,
      );
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        context.push('${sourcePath(instance.id)}/settings');
      }
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    widget.registry.store.removeListener(_reload);
    unawaited(_activation?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    return Scaffold(
      appBar: AppBar(title: Text(ht('hImageSearchManage'))),
      body: SafeArea(
        child: FutureBuilder<_ServiceCatalog>(
          future: _directory,
          builder: (context, state) {
            if (state.hasError) {
              return ImageSearchFailure(state.error!, retry: _reload);
            }
            if (state.connectionState != ConnectionState.done ||
                !state.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            final catalog = state.data!;
            final directory = catalog.instances, packages = catalog.packages;
            return ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(ht('hImageSearchServiceInfo')),
                for (final instance in directory.imageSearch)
                  ListTile(
                    title: Text(instance.name),
                    subtitle:
                        !instance.enabled ||
                            !widget.registry.packages.isEnabled(
                              instance.pluginId,
                            )
                        ? Text(ht('hImageSearchServiceDisabled'))
                        : null,
                    trailing: const Icon(Icons.settings_outlined),
                    onTap: _busy
                        ? null
                        : () => context.push(
                            '${sourcePath(instance.id)}/settings',
                          ),
                  ),
                for (final instance in directory.unavailable.where(
                  (s) => s.role == SourcePluginRole.imageSearch,
                ))
                  ListTile(
                    title: Text(instance.name),
                    subtitle: Text(ht('hImageSearchServiceUnavailable')),
                    onTap: () => context.push('/plugins'),
                  ),
                for (final id in catalog.failures.where(
                  (id) => !directory.unavailable.any((s) => s.pluginId == id),
                ))
                  ListTile(
                    title: Text(id),
                    subtitle: Text(ht('hImageSearchServiceUnavailable')),
                    onTap: () => context.push('/plugins'),
                  ),
                if (directory.imageSearch.isEmpty)
                  Text(ht('hImageSearchNoServices')),
                const Divider(),
                for (final package in packages)
                  ListTile(
                    leading: Icon(
                      package.manifest.imageSearchProvider?.delivery == 'web'
                          ? Icons.open_in_browser
                          : Icons.add,
                    ),
                    title: Text(
                      package.manifest.nameFor(
                        uiLocaleCode(HostStrings.locale),
                      ),
                    ),
                    subtitle: Text(
                      ht(
                        package.manifest.imageSearchProvider?.delivery == 'web'
                            ? 'hImageSearchWebOnly'
                            : 'hImageSearchAddService',
                      ),
                    ),
                    onTap: _busy
                        ? null
                        : package.manifest.imageSearchProvider?.delivery ==
                              'web'
                        ? () => launchUrl(
                            package.manifest.imageSearchProvider!.website,
                            mode: LaunchMode.externalApplication,
                          )
                        : () => _add(package),
                  ),
                TextButton.icon(
                  onPressed: _busy ? null : () => context.push('/plugins'),
                  icon: const Icon(Icons.extension_outlined),
                  label: Text(ht('hPluginsAndRepositories103')),
                ),
                if (_busy) const LinearProgressIndicator(),
                if (_error != null) Text(imageSearchError(_error!)),
              ],
            );
          },
        ),
      ),
    );
  }
}
