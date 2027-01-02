import '../../shared/widgets/wow_containers.dart';
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/host_strings.dart';
import '../../plugins/source_instance_directory.dart';
import '../../plugins/source_registry.dart';
import '../../shared/widgets/wow_motion_kit.dart';
import '../source_host/gallery_preview_origin.dart';
import 'image_search_feedback.dart';
import 'image_search_session.dart';
import 'image_search_crop_profile.dart';
import 'image_search_crop_screen.dart';
import 'image_search_navigation.dart';
import 'image_search_catalog.dart';
import '../source_host/source_widgets.dart' show workPath;

class SourceImageSearchScreen extends StatefulWidget {
  const SourceImageSearchScreen(
    this.registry,
    SourceWork this.work, {
    required this.page,
    required this.quality,
    this.openExternal,
    this.purpose = ImageSearchReviewPurpose.search,
    this.initialEngineIds,
    this.autoSubmit = false,
    this.startWithCrop = false,
    super.key,
  }) : selectedImage = null;
  const SourceImageSearchScreen.selectedImage(
    this.registry,
    SelectedImageSearchInput this.selectedImage, {
    this.openExternal,
    this.purpose = ImageSearchReviewPurpose.search,
    this.initialEngineIds,
    this.autoSubmit = false,
    this.startWithCrop = false,
    super.key,
  }) : work = null,
       page = 0,
       quality = 'selected';
  final SourceRegistry registry;
  final ImageSearchReviewPurpose purpose;
  final SourceWork? work;
  final SelectedImageSearchInput? selectedImage;
  final int page;
  final String quality;
  final Future<bool> Function(Uri)? openExternal;
  final List<String>? initialEngineIds;
  final bool autoSubmit;
  final bool startWithCrop;

  @override
  State<SourceImageSearchScreen> createState() =>
      _SourceImageSearchScreenState();
}

typedef _ReceiverDirectory = ({
  SourceInstanceDirectory instances,
  Map<String, SourceImageSearchProvider> providers,
  Map<String, bool> configured,
});

class _SourceImageSearchScreenState extends State<SourceImageSearchScreen>
    with WidgetsBindingObserver {
  late final ImageSearchSession _session;
  late Future<_ReceiverDirectory> _directory;
  _ReceiverDirectory? _lastDirectory;
  StreamSubscription<int>? _activation;
  final _selected = <String>{};
  final _selectedNames = <String, String>{};
  bool _initialQuickApplied = false;
  bool _busy = false, _expired = false, _leaving = false;
  bool _navigating = false;
  bool _externalHandoff = false, _externalAway = false;
  Timer? _handoffWindow;
  Future<void>? _externalResuming;
  int _handoffGeneration = 0;
  Object? _error;
  GalleryPreviewOrigin? Function()? _capturePreviewOrigin;

  @override
  void initState() {
    super.initState();
    _session =
        (widget.selectedImage != null
              ? ImageSearchSession.selectedImage(
                  widget.registry,
                  widget.selectedImage!,
                  purpose: widget.purpose,
                )
              : ImageSearchSession(
                  widget.registry,
                  widget.work!,
                  page: widget.page,
                  quality: widget.quality,
                  purpose: widget.purpose,
                ))
          ..addListener(_changed);
    _directory = _readDirectory();
    widget.registry.store.addListener(_reloadDirectory);
    _activation = widget.registry.packages.activationChanges.listen(
      (_) => _reloadDirectory(),
    );
    WidgetsBinding.instance.addObserver(this);
  }

  Future<_ReceiverDirectory> _readDirectory() async {
    final directory = await SourceInstanceDirectory.resolve(
      widget.registry.store.instances,
      widget.registry.packages.inspect,
    );
    final providers = <String, SourceImageSearchProvider>{};
    final configured = <String, bool>{};
    for (final instance in directory.imageSearch) {
      final package = await widget.registry.packages.inspect(instance.pluginId);
      if (package?.manifest.imageSearchProvider case final provider?) {
        providers[instance.id] = provider;
        configured[instance.id] = await imageSearchInstanceConfigured(
          widget.registry,
          instance.id,
          provider,
        );
      }
    }
    final result = (
      instances: directory,
      providers: providers,
      configured: configured,
    );
    _lastDirectory = result;
    if (!_initialQuickApplied &&
        widget.initialEngineIds != null &&
        widget.initialEngineIds!.isNotEmpty) {
      _initialQuickApplied = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_expired && !_leaving) {
          unawaited(_applyQuickLaunch(result));
        }
      });
    }
    return result;
  }

  Future<void> _applyQuickLaunch(_ReceiverDirectory directory) async {
    final ids = <String>[];
    for (final id in widget.initialEngineIds ?? const <String>[]) {
      final instance = directory.instances.imageSearch
          .where((s) => s.id == id)
          .firstOrNull;
      final provider = directory.providers[id];
      if (instance == null ||
          provider == null ||
          provider.delivery == 'web' ||
          !instance.enabled ||
          directory.configured[id] == false ||
          !_session.purpose.allowsProvider(provider) ||
          !widget.registry.packages.isEnabled(instance.pluginId)) {
        continue;
      }
      ids.add(id);
      _selected.add(id);
      _selectedNames[id] = instance.name;
    }
    if (ids.isEmpty || !mounted) return;
    setState(() {});
    await _perform(() => _session.prepare(ids));
    if (!mounted || _expired || _leaving || _session.selection == null) return;
    if (widget.startWithCrop) {
      await _crop();
    } else if (widget.autoSubmit) {
      await _observeAction(_session.submit);
    }
  }

  void _changed() {
    if (mounted) {
      setState(() {
        if (!_session.inputValid) _expired = true;
      });
    }
  }

  void _reloadDirectory() {
    if (mounted) {
      setState(() {
        _directory = _readDirectory();
      });
    }
  }

  Future<void> _perform(Future<void> Function() action) async {
    if (_busy || _expired || _leaving || _externalHandoff) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (error) {
      if (mounted && !_expired) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _choose(
    String id,
    bool selected, {
    String? name,
  }) => _perform(() async {
    setState(() {
      if (selected) {
        _selected.add(id);
        _selectedNames[id] = name ?? id;
      } else {
        _selected.remove(id);
        _selectedNames.remove(id);
      }
    });
    // Changing recipients revokes the previous review and settles its readers.
    // Only the explicit Preview action starts a new preparation.
    await _session.clearReview();
  });

  Future<void> _leave() async {
    if (!mounted || _leaving) return;
    final route = ModalRoute.of(context);
    final navigator = Navigator.of(context);
    setState(() {
      _leaving = true;
      _busy = true;
    });
    try {
      await _session.close();
      if (mounted && route?.isCurrent == true) navigator.pop();
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) {
        setState(() {
          _leaving = false;
          _busy = false;
          _expired = _session.closed;
        });
      }
    }
  }

  Future<void> _observeAction(Future<void> Function() action) async {
    if (_expired || _leaving || _externalHandoff) return;
    try {
      await action();
    } catch (error) {
      if (mounted && !_expired) setState(() => _error = error);
    }
  }

  ImageSearchCropProfile? _currentCropProfile() {
    if (_selected.isEmpty) return null;
    final providers = _lastDirectory?.providers;
    final categories = <String>[
      for (final id in _selected)
        if (providers?[id]?.category case final category?) category,
    ];
    final names = _session.selection != null
        ? _session.selection!.recipients.map((r) => r.name).toList()
        : [for (final id in _selected) _selectedNames[id] ?? id];
    return ImageSearchCropProfile.forSelection(
      categories: categories,
      recipientNames: names,
      limits: _session.sharedLimits,
    );
  }

  Future<void> _crop() => _perform(() async {
    final pixels = _session.preview;
    if (pixels == null) return;
    final profile = _currentCropProfile();
    final origin = _capturePreviewOrigin?.call();
    await _session.pauseForCrop();
    if (!mounted || _expired) {
      origin?.dispose();
      return;
    }
    final cropped = origin != null
        ? await GalleryMediaHandoff.openForResult<Uint8List>(
            context,
            origin: origin,
            builder: (handoff) => ImageSearchCropScreen(
              pixels,
              inputChanges: _session,
              inputIsCurrent: () => _session.inputValid,
              profile: profile,
              handoff: handoff,
            ),
          )
        : await Navigator.of(context).push<Uint8List>(
            wowBidirectionalRoute<Uint8List>(
              builder: (_) => ImageSearchCropScreen(
                pixels,
                inputChanges: _session,
                inputIsCurrent: () => _session.inputValid,
                profile: profile,
              ),
            ),
          );
    if (!mounted || _expired || _selected.isEmpty) return;
    if (cropped != null) {
      await _session.prepare(_selected.toList(), croppedPixels: cropped);
    }
  });

  Future<void> _resetCrop() => _perform(() async {
    if (_selected.isEmpty || !_session.hasCrop) return;
    await _session.resetCrop(_selected.toList());
  });

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        _externalHandoff &&
        _externalAway) {
      unawaited(_resumeExternal());
      return;
    }
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.resumed) {
      return;
    }
    if (_externalHandoff && _externalResuming == null) {
      _externalAway = true;
      _handoffWindow?.cancel();
      return;
    }
    if (!_expired) {
      setState(() => _expired = true);
      unawaited(_closeObserved());
    }
  }

  Future<void> _openResult(SourceImageSearchHit hit) async {
    final url = hit.sourceUrl ?? hit.imageUrl;
    if (url == null ||
        _navigating ||
        _expired ||
        _leaving ||
        _externalHandoff) {
      return;
    }
    _navigating = true;
    final controller = _session.controller;
    void check() {
      if (controller == null || !identical(controller, _session.controller)) {
        throw StateError('Result expired');
      }
      controller.checkResultCurrent(hit);
    }

    try {
      check();
      final destinations = hit.kind == 'work'
          ? await imageSearchWorkDestinations(widget.registry, url)
          : const <ImageSearchWorkDestination>[];
      if (!mounted || !_session.inputValid || _leaving) return;
      check();
      ImageSearchWorkDestination? destination;
      if (destinations.length == 1) {
        destination = destinations.single;
      } else if (destinations.isNotEmpty) {
        final choice = await showWowActionSheet<Object>(
          context: context,
          showDragHandle: true,
          builder: (context) => ListView(
            shrinkWrap: true,
            children: [
              for (final option in destinations)
                ListTile(
                  title: Text(option.name),
                  onTap: () => Navigator.pop(context, option),
                ),
              ListTile(
                title: Text(ht('hImageSearchOriginalPage')),
                onTap: () => Navigator.pop(context, url),
              ),
            ],
          ),
        );
        if (choice == null || !mounted || !_session.inputValid) return;
        check();
        if (choice is ImageSearchWorkDestination) destination = choice;
      }
      if (destination == null) {
        if (!await _openExternal(url, checkCurrent: check)) {
          throw StateError('Could not open result');
        }
      } else {
        destination.checkCurrent();
        await _session.pauseForExternal();
        try {
          if (!mounted || !_session.inputValid) return;
          check();
          destination.checkCurrent();
          await context.push(workPath(destination.work));
        } finally {
          if (mounted && _session.inputValid) {
            await _session.resumeFromExternal();
          }
        }
      }
    } finally {
      _navigating = false;
    }
  }

  Future<bool> _openExternal(Uri uri, {void Function()? checkCurrent}) async {
    if (_externalHandoff || _externalResuming != null || _expired || _leaving) {
      return false;
    }
    _handoffGeneration++;
    _externalHandoff = true;
    try {
      await _session.pauseForExternal();
      if (!mounted) return false;
      checkCurrent?.call();
      final opened =
          await (widget.openExternal?.call(uri) ??
              launchUrl(uri, mode: LaunchMode.externalApplication));
      if (!opened) {
        await _resumeExternal();
      } else if (!_externalAway) {
        _handoffWindow = Timer(const Duration(seconds: 5), () {
          if (!_externalAway && mounted) unawaited(_resumeExternal());
        });
      }
      return opened;
    } catch (_) {
      await _resumeExternal();
      rethrow;
    }
  }

  Future<void> _resumeExternal() {
    if (_externalResuming case final pending?) return pending;
    final generation = _handoffGeneration;
    late final Future<void> pending;
    pending = _resumeExternalOnce(generation).whenComplete(() {
      if (identical(_externalResuming, pending)) _externalResuming = null;
    });
    _externalResuming = pending;
    return pending;
  }

  Future<void> _resumeExternalOnce(int generation) async {
    _handoffWindow?.cancel();
    try {
      await _session.resumeFromExternal();
      final state = WidgetsBinding.instance.lifecycleState;
      if (state != AppLifecycleState.resumed &&
          state != AppLifecycleState.inactive) {
        if (mounted) setState(() => _expired = true);
        await _closeObserved();
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _expired = true;
          _error = error;
        });
      }
      await _closeObserved();
    } finally {
      if (generation == _handoffGeneration) {
        _externalHandoff = false;
        _externalAway = false;
        if (mounted) setState(() {});
      }
    }
  }

  Future<void> _closeObserved() async {
    try {
      await _session.close();
    } catch (error, stack) {
      if (mounted) {
        setState(() => _error = error);
      } else {
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: error,
            stack: stack,
            library: 'image search cleanup',
          ),
        );
      }
    }
  }

  @override
  void dispose() {
    _handoffWindow?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    widget.registry.store.removeListener(_reloadDirectory);
    unawaited(_activation?.cancel());
    _session.removeListener(_changed);
    unawaited(_closeObserved());
    _session.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final selection = _session.selection;
    final preview = _session.preview;
    final controller = _session.controller;
    return Scaffold(
      appBar: AppBar(
        title: Text(ht('hImageSearchTitle')),
        leading: BackButton(onPressed: _leave),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              widget.selectedImage != null
                  ? ht('hImageSearchSelectedInput')
                  : ht('hImageSearchInput', [
                      widget.page + 1,
                      ht('hImageSearchQuality${widget.quality}'),
                    ]),
            ),
            Text(ht('hImageSearchPrivacy')),
            if (_session.purpose ==
                ImageSearchReviewPurpose.candidateValidation)
              Text(
                ht('hImageSearchCandidateValidation'),
                key: const ValueKey('image-search-candidate-validation'),
              ),
            if (_expired)
              Text(ht('hImageSearchExpired'))
            else ...[
              FutureBuilder<_ReceiverDirectory>(
                future: _directory,
                builder: (context, state) {
                  if (state.hasError) {
                    return ImageSearchFailure(
                      state.error!,
                      retry: _reloadDirectory,
                    );
                  }
                  if (state.connectionState != ConnectionState.done ||
                      !state.hasData) {
                    return const LinearProgressIndicator();
                  }
                  final services = state.data!.instances.imageSearch;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        ht('hImageSearchRecipients'),
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      if (services.isEmpty) Text(ht('hImageSearchNoServices')),
                      for (final service in services)
                        CheckboxListTile(
                          key: ValueKey('image-search-service-${service.id}'),
                          contentPadding: EdgeInsets.zero,
                          title: Text(service.name),
                          subtitle: state.data!.configured[service.id] == false
                              ? Text(ht('hImageSearchNotConfigured'))
                              : state
                                        .data!
                                        .providers[service.id]
                                        ?.structuredEnabled ==
                                    false
                              ? Text(
                                  ht(
                                    state
                                                .data!
                                                .providers[service.id]
                                                ?.delivery ==
                                            'web'
                                        ? 'hImageSearchWebOnly'
                                        : 'hImageSearchPending',
                                  ),
                                )
                              : !service.enabled ||
                                    !widget.registry.packages.isEnabled(
                                      service.pluginId,
                                    )
                              ? Text(ht('hImageSearchServiceDisabled'))
                              : null,
                          value: _selected.contains(service.id),
                          onChanged:
                              _busy ||
                                  (!_selected.contains(service.id) &&
                                      (!service.enabled ||
                                          state.data!.configured[service.id] ==
                                              false ||
                                          !_session.purpose.allowsProvider(
                                            state.data!.providers[service.id],
                                          ) ||
                                          !widget.registry.packages.isEnabled(
                                            service.pluginId,
                                          ) ||
                                          _selected.length >= 8))
                              ? null
                              : (value) => _choose(
                                  service.id,
                                  value == true,
                                  name: service.name,
                                ),
                        ),
                      for (final id in _selected.where(
                        (id) => !services.any((s) => s.id == id),
                      ))
                        CheckboxListTile(
                          key: ValueKey('image-search-service-$id'),
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            _selectedNames[id] ??
                                ht('hImageSearchServiceUnavailable'),
                          ),
                          subtitle: Text(ht('hImageSearchRecipientGone')),
                          value: true,
                          onChanged: _busy ? null : (_) => _choose(id, false),
                        ),
                      TextButton.icon(
                        onPressed: _busy
                            ? null
                            : () => _perform(() async {
                                await _session.clearReview();
                                if (context.mounted) {
                                  await context.push('/image-search/services');
                                }
                              }),
                        icon: const Icon(Icons.settings_outlined),
                        label: Text(ht('hImageSearchManage')),
                      ),
                    ],
                  );
                },
              ),
              if (_busy || _session.preparing) const LinearProgressIndicator(),
              if (_selected.isNotEmpty && selection == null)
                FilledButton.tonalIcon(
                  key: const ValueKey('image-search-review'),
                  onPressed: _busy
                      ? null
                      : () => _perform(
                          () => _session.prepare(_selected.toList()),
                        ),
                  icon: const Icon(Icons.preview_outlined),
                  label: Text(ht('hImageSearchReview')),
                ),
              if (preview != null && selection != null) ...[
                GalleryPreviewAnchor(
                  media: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Image.memory(
                      preview,
                      fit: BoxFit.contain,
                      semanticLabel: ht('hImageSearchPreview'),
                    ),
                  ),
                  builder: (anchoredMedia, captureOrigin) {
                    _capturePreviewOrigin = captureOrigin;
                    return SizedBox(height: 240, child: anchoredMedia);
                  },
                ),
                Text(
                  ht('hImageSearchEncoding', [
                    selection.width,
                    selection.height,
                    selection.mimeType,
                    HostStrings.bytes(selection.bytes),
                  ]),
                ),
                Text(
                  ht('hImageSearchSendTo', [
                    selection.recipients.map((r) => r.name).join(', '),
                  ]),
                ),
                if (_currentCropProfile() case final cropProfile?)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      ht(cropProfile.guidanceKey),
                      key: const ValueKey('image-search-crop-guidance'),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    FilledButton.icon(
                      key: const ValueKey('image-search-submit'),
                      onPressed: _busy
                          ? null
                          : () => _observeAction(_session.submit),
                      icon: const Icon(Icons.send_outlined),
                      label: Text(ht('hImageSearchSubmit')),
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('image-search-crop'),
                      onPressed: _busy ? null : _crop,
                      icon: const Icon(Icons.crop_rotate),
                      label: Text(ht('hImageSearchEditCropBox')),
                    ),
                    if (_session.hasCrop) ...[
                      Chip(
                        key: const ValueKey('image-search-cropped-badge'),
                        avatar: const Icon(Icons.crop, size: 16),
                        label: Text(ht('hImageSearchCroppedBadge')),
                      ),
                      TextButton.icon(
                        key: const ValueKey('image-search-reset-crop'),
                        onPressed: _busy ? null : _resetCrop,
                        icon: const Icon(Icons.restart_alt),
                        label: Text(ht('hImageSearchResetCrop')),
                      ),
                    ],
                  ],
                ),
              ],
              if (controller != null)
                if (controller.matches.isNotEmpty)
                  ExpansionTile(
                    title: Text(ht('hImageSearchMerged')),
                    subtitle: Text(ht('hImageSearchMergeExplanation')),
                    children: [
                      for (final match in controller.matches)
                        ListTile(
                          title: Text(match.sourceUrl.toString()),
                          subtitle: Text(
                            match.evidence
                                .map(
                                  (e) => [
                                    e.pluginId,
                                    if (e.hit.score != null)
                                      '${e.hit.score!.label}: ${e.hit.score!.value}',
                                  ].join(' · '),
                                )
                                .join('\n'),
                          ),
                          onTap: () => _observeAction(() async {
                            await _openResult(match.evidence.first.hit);
                          }),
                        ),
                    ],
                  ),
              if (controller != null)
                for (final group in controller.groups)
                  _ImageSearchGroupView(
                    group,
                    controller,
                    busy: _busy,
                    observe: _observeAction,
                    openOriginal: (hit) async {
                      final url = (hit.sourceUrl ?? hit.imageUrl)!;
                      if (!await _openExternal(
                        url,
                        checkCurrent: () => controller.checkResultCurrent(hit),
                      )) {
                        throw StateError('Could not open result');
                      }
                    },
                    openResult: _openResult,
                    preview: preview,
                  ),
            ],
            if (_error ?? _session.error case final error?)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  imageSearchError(error),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ImageSearchGroupView extends StatelessWidget {
  const _ImageSearchGroupView(
    this.group,
    this.controller, {
    required this.busy,
    required this.observe,
    required this.openOriginal,
    required this.openResult,
    this.preview,
  });
  final ImageSearchGroup group;
  final ImageSearchController controller;
  final bool busy;
  final Future<void> Function(Future<void> Function()) observe;
  final Future<void> Function(SourceImageSearchHit) openOriginal;
  final Future<void> Function(SourceImageSearchHit) openResult;
  final Uint8List? preview;

  @override
  Widget build(BuildContext context) {
    final running = {
      ImageSearchGroupStatus.queued,
      ImageSearchGroupStatus.searching,
      ImageSearchGroupStatus.cancelling,
    }.contains(group.status);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              group.recipient.name,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text(
              ht('hImageSearchStatus${group.status.name}'),
              key: ValueKey(
                'image-search-status-${group.recipient.instanceId}',
              ),
            ),
            if (group.errorCode != null)
              Text(imageSearchErrorCode(group.errorCode)),
            if (running)
              TextButton(
                onPressed: group.status == ImageSearchGroupStatus.cancelling
                    ? null
                    : () => observe(
                        () => controller.cancel(group.recipient.instanceId),
                      ),
                child: Text(ht('hImageSearchCancel')),
              )
            else if (group.status != ImageSearchGroupStatus.idle &&
                group.status != ImageSearchGroupStatus.invalidated)
              TextButton(
                onPressed: busy
                    ? null
                    : () => observe(
                        () => controller.retry(group.recipient.instanceId),
                      ),
                child: Text(
                  ht(
                    group.recipient.limits.paginationMode == 'resubmit'
                        ? 'hImageSearchResendRetry'
                        : 'hImageSearchRetryExplicit',
                  ),
                ),
              ),
            if (!running &&
                controller.canNextPage(group.recipient.instanceId)) ...[
              Text(
                ht(
                  group.recipient.limits.paginationMode == 'resubmit'
                      ? 'hImageSearchResendCost'
                      : 'hImageSearchPageCost',
                ),
              ),
              TextButton(
                onPressed: busy
                    ? null
                    : () => observe(
                        () => controller.nextPage(group.recipient.instanceId),
                      ),
                child: Text(
                  ht(
                    group.recipient.limits.paginationMode == 'resubmit'
                        ? 'hImageSearchResendPage'
                        : 'hImageSearchNextPage',
                  ),
                ),
              ),
            ],
            for (final hit in group.candidates)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: hit.character?.box != null && preview != null
                    ? SizedBox(
                        width: 80,
                        child: Center(
                          child: AspectRatio(
                            aspectRatio:
                                controller.prepared.width /
                                controller.prepared.height,
                            child: LayoutBuilder(
                              builder: (context, size) {
                                final box = hit.character!.box!;
                                return Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    Image.memory(
                                      preview!,
                                      fit: BoxFit.fill,
                                      excludeFromSemantics: true,
                                    ),
                                    Positioned(
                                      key: ValueKey(
                                        'image-search-character-box-${hit.id}',
                                      ),
                                      left: box[0].toDouble() * size.maxWidth,
                                      top: box[1].toDouble() * size.maxHeight,
                                      width:
                                          (box[2] - box[0]).toDouble() *
                                          size.maxWidth,
                                      height:
                                          (box[3] - box[1]).toDouble() *
                                          size.maxHeight,
                                      child: DecoratedBox(
                                        decoration: BoxDecoration(
                                          border: Border.all(
                                            color: Theme.of(
                                              context,
                                            ).colorScheme.primary,
                                            width: 2,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                );
                              },
                            ),
                          ),
                        ),
                      )
                    : hit.thumbnail == null
                    ? null
                    : SizedBox(
                        width: 64,
                        height: 64,
                        child: FutureBuilder<MemoryImage?>(
                          future: controller.thumbnail(
                            group.recipient.instanceId,
                            hit,
                          ),
                          builder: (context, snapshot) => snapshot.data == null
                              ? const Icon(Icons.image_outlined)
                              : Image(
                                  key: ValueKey(
                                    'image-search-thumbnail-${hit.id}',
                                  ),
                                  image: snapshot.data!,
                                  fit: BoxFit.contain,
                                  excludeFromSemantics: true,
                                  errorBuilder: (_, _, _) =>
                                      const Icon(Icons.broken_image_outlined),
                                ),
                        ),
                      ),
                title: Text(
                  hit.title ??
                      hit.character?.name ??
                      hit.sourceUrl?.toString() ??
                      hit.imageUrl?.toString() ??
                      '—',
                ),
                subtitle: Text(
                  [
                    if (hit.sourceUrl != null) hit.sourceUrl.toString(),
                    if (hit.sourceUrl == null && hit.imageUrl != null)
                      hit.imageUrl.toString(),
                    if (hit.indexedAt != null) hit.indexedAt!,
                    if (hit.creator != null) hit.creator!,
                    if (hit.character?.work != null) hit.character!.work!,
                    if (hit.character?.notConfident == true)
                      ht('hImageSearchUncertain'),
                    if (hit.character?.box != null)
                      ht('hImageSearchCharacterBox', [
                        hit.character!.box!.join(', '),
                      ]),
                    if (hit.scene?.episode != null)
                      ht('hImageSearchEpisode', [hit.scene!.episode!]),
                    if (hit.scene?.episodeStart != null)
                      ht('hImageSearchEpisodeRange', [
                        hit.scene!.episodeStart == hit.scene!.episodeEnd
                            ? '${hit.scene!.episodeStart}'
                            : '${hit.scene!.episodeStart}–${hit.scene!.episodeEnd}',
                      ]),
                    if (hit.scene?.fromSeconds != null)
                      '${hit.scene!.fromSeconds}–${hit.scene!.toSeconds ?? "?"} s',
                    if (hit.matchKind != null) hit.matchKind!,
                    if (hit.page != null)
                      ht('hImageSearchResultPage', [hit.page! + 1]),
                    if (hit.score != null)
                      '${hit.score!.label}: ${hit.score!.value}',
                  ].join('\n'),
                ),
                trailing: (hit.sourceUrl ?? hit.imageUrl) == null
                    ? null
                    : IconButton(
                        tooltip: ht('hImageSearchOriginalPage'),
                        icon: const Icon(Icons.open_in_new),
                        onPressed: () => observe(() => openOriginal(hit)),
                      ),
                onTap: (hit.sourceUrl ?? hit.imageUrl) == null
                    ? null
                    : () => observe(() => openResult(hit)),
              ),
          ],
        ),
      ),
    );
  }
}
