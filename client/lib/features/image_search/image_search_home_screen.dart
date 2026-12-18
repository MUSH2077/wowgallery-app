import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../core/localization.dart';
import '../../plugins/plugin_packages.dart';
import '../../plugins/source_registry.dart';
import '../../plugins/web_image_search_preferences.dart';
import '../../shared/widgets/wow_navigation_bar.dart';
import '../source_host/web_image_search.dart';
import 'image_search_catalog.dart';
import 'image_search_feedback.dart';
import 'image_search_screen.dart';

class ImageSearchHomeScreen extends ConsumerWidget {
  const ImageSearchHomeScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) => ref
      .watch(sourceRegistryProvider)
      .when(
        data: (registry) => ImageSearchHomePage(registry),
        loading: () =>
            const Scaffold(body: Center(child: CircularProgressIndicator())),
        error: (error, _) => Scaffold(body: ImageSearchFailure(error)),
      );
}

class ImageSearchHomePage extends StatefulWidget {
  const ImageSearchHomePage(this.registry, {super.key});
  final SourceRegistry registry;
  @override
  State<ImageSearchHomePage> createState() => _ImageSearchHomePageState();
}

typedef _Catalog = ({
  List<SourcePackage> packages,
  Map<String, bool> configured,
  List<String> failures,
});

class _ImageSearchHomePageState extends State<ImageSearchHomePage>
    with WidgetsBindingObserver {
  late Future<_Catalog> _catalog;
  StreamSubscription<int>? _activation;
  bool _busy = false;
  Object? _error;
  Completer<bool>? _pickerForeground;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _catalog = _load();
    widget.registry.store.addListener(_reload);
    _activation = widget.registry.packages.activationChanges.listen(
      (_) => _reload(),
    );
  }

  Future<_Catalog> _load() async {
    final failures = <String>[];
    final packages = await imageSearchPackages(
      widget.registry,
      onFailure: failures.add,
    );
    return (
      packages: packages,
      failures: failures,
      configured: {
        for (final package in packages)
          package.manifest.id: await imageSearchConfigured(
            widget.registry,
            package,
          ),
      },
    );
  }

  void _reload() {
    if (mounted) {
      setState(() {
        _catalog = _load();
      });
    }
  }

  Future<void> _pick() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    SelectedImageSearchInput? selected;
    final registry = widget.registry;
    try {
      selected = await registry.pickImageSearchInput();
      if (selected == null ||
          !mounted ||
          ModalRoute.of(context)?.isCurrent != true ||
          !await _waitForPickerForeground() ||
          !mounted ||
          !identical(widget.registry, registry) ||
          ModalRoute.of(context)?.isCurrent != true ||
          !_foreground) {
        return;
      }
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) =>
              SourceImageSearchScreen.selectedImage(registry, selected!),
        ),
      );
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = error;
        });
      }
    } finally {
      await selected?.close();
      if (mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  bool get _foreground =>
      WidgetsBinding.instance.lifecycleState == null ||
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  Future<bool> _waitForPickerForeground() async {
    if (_foreground) return true;
    if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.detached) {
      return false;
    }
    final pending = _pickerForeground = Completer<bool>();
    try {
      // ActivityResult may arrive before Android dispatches the resume event.
      // Retain only this selected copy for a bounded return, without sending it.
      return await pending.future.timeout(
        const Duration(seconds: 30),
        onTimeout: () => false,
      );
    } finally {
      if (!pending.isCompleted) pending.complete(false);
      if (identical(_pickerForeground, pending)) _pickerForeground = null;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final pending = _pickerForeground;
    if (pending != null &&
        !pending.isCompleted &&
        (state == AppLifecycleState.resumed ||
            state == AppLifecycleState.detached)) {
      pending.complete(state == AppLifecycleState.resumed);
    }
  }

  Future<void> _websites(List<SourcePackage> packages) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => FractionallySizedBox(
        heightFactor: .85,
        child: WebImageSearchSheet(
          preferences: widget.registry.store.preferences,
          destinations: imageSearchWebsites(packages),
        ),
      ),
    );
    _reload();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    final pending = _pickerForeground;
    if (pending != null && !pending.isCompleted) pending.complete(false);
    widget.registry.store.removeListener(_reload);
    unawaited(_activation?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: wowSystemOverlayStyle(context),
      child: Scaffold(
        appBar: AppBar(
          title: Text(ht('hImageSearchTitle')),
          actions: [
            IconButton(
              tooltip: ht('hImageSearchManage'),
              icon: const Icon(Icons.settings_outlined),
              onPressed: _busy
                  ? null
                  : () async {
                      await context.push('/image-search/services');
                      _reload();
                    },
            ),
          ],
        ),
        body: FutureBuilder<_Catalog>(
          future: _catalog,
          builder: (context, state) {
            if (state.hasError) {
              return ImageSearchFailure(state.error!, retry: _reload);
            }
            if (!state.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            final packages = state.data!.packages;
            final choices = WebImageSearchPreferences(
              widget.registry.store.preferences,
              sites: imageSearchWebsites(packages),
            );
            final order = choices.order;
            final ordered = [...packages]
              ..sort(
                (a, b) => order
                    .indexOf(a.manifest.id)
                    .compareTo(order.indexOf(b.manifest.id)),
              );
            final enabled = {for (final id in order) id: choices.enabled(id)};
            choices.dispose();
            return ListView(
              padding: wowScrollPadding(context, const EdgeInsets.all(16)),
              children: [
                Text(ht('hImageSearchPrivacy')),
                for (final id in state.data!.failures)
                  ListTile(
                    title: Text(id),
                    subtitle: Text(ht('hImageSearchServiceUnavailable')),
                    onTap: () => context.push('/plugins'),
                  ),
                FilledButton.icon(
                  key: const ValueKey('image-search-pick'),
                  onPressed: _busy ? null : _pick,
                  icon: const Icon(Icons.add_photo_alternate_outlined),
                  label: Text(ht('hImageSearchPick')),
                ),
                TextButton.icon(
                  onPressed: _busy ? null : () => _websites(packages),
                  icon: const Icon(Icons.open_in_browser),
                  label: Text(ht('hWebSearchManage')),
                ),
                for (final category in [
                  'artwork',
                  'general',
                  'scene',
                  'character',
                ]) ...[
                  Padding(
                    padding: const EdgeInsets.only(top: 20, bottom: 8),
                    child: Text(
                      ht('hImageSearchCategory$category'),
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  for (final package in ordered.where(
                    (p) => p.manifest.imageSearchProvider?.category == category,
                  ))
                    if (package.manifest.imageSearchProvider!.delivery !=
                            'web' ||
                        enabled[package.manifest.id] == true)
                      ListTile(
                        key: ValueKey(
                          'image-search-provider-${package.manifest.id}',
                        ),
                        title: Text(
                          package.manifest.nameFor(
                            uiLocaleCode(HostStrings.locale),
                          ),
                        ),
                        subtitle: Text(
                          [
                            ht(
                              state.data!.configured[package.manifest.id] !=
                                      true
                                  ? 'hImageSearchNotConfigured'
                                  : package
                                            .manifest
                                            .imageSearchProvider!
                                            .delivery ==
                                        'web'
                                  ? 'hImageSearchWebOnly'
                                  : package
                                        .manifest
                                        .imageSearchProvider!
                                        .structuredEnabled
                                  ? 'hImageSearchInApp'
                                  : 'hImageSearchPending',
                            ),
                            if (package.manifest.imageSearchProvider!.reasonKey
                                case final key?)
                              package.manifest.localization.text(
                                key,
                                locale: uiLocaleCode(HostStrings.locale),
                                fallback: '',
                              ),
                          ].join('\n'),
                        ),
                        trailing: enabled[package.manifest.id] != true
                            ? null
                            : IconButton(
                                tooltip: ht('hImageSearchOpenWebsite'),
                                icon: const Icon(Icons.open_in_new),
                                onPressed: () async {
                                  await launchUrl(
                                    package
                                        .manifest
                                        .imageSearchProvider!
                                        .website,
                                    mode: LaunchMode.externalApplication,
                                  );
                                },
                              ),
                        onTap: _busy
                            ? null
                            : () async {
                                await context.push('/image-search/services');
                                _reload();
                              },
                      ),
                ],
                if (_busy) const LinearProgressIndicator(),
                if (_error != null) ImageSearchFailure(_error!),
              ],
            );
          },
        ),
      ),
    );
  }
}
