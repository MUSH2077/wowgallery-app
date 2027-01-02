import 'buffered_response.dart';

import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'creator_update_channel.dart';

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data' show BytesBuilder;
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:collection/collection.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;
import 'package:flutter/painting.dart';
import 'package:flutter/foundation.dart';

import '../core/host_cache.dart';
import '../core/host_diagnostics.dart';
import '../core/localization.dart';
import '../core/preferences.dart';
import '../core/error_message.dart';

import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../core/preference_store.dart';
import '../core/storage.dart';
import 'host_bridge.dart';
import 'media_files.dart';
import 'platform_bridge.dart';
import 'plugin_packages.dart';
import 'distribution_policy.dart';
import 'plugin_appearance_store.dart';
import 'plugin_runtime.dart';
import 'http_websocket_lease.dart';
import 'read_coalescer.dart';
import 'source_read_queue.dart';
import '../core/network/system_proxy.dart';
import 'source_store.dart';
import 'source_capability_policy.dart';
import 'source_bottom_bar_policy.dart';
import 'source_tab_bar_policy.dart';
import 'source_operation_policy.dart';
import 'source_media_policy.dart';
import 'source_browse_policy.dart';
import 'source_instance_directory.dart';
import 'source_upload_lease.dart';
import 'source_image_search_codec.dart';
import 'gallery_state.dart';
import 'local_favorites.dart';
import 'creator_library.dart';
import 'creator_library_service.dart';
import 'host_search_store.dart';
import 'interaction_journal.dart';
import 'playback_session.dart';
import 'byte_range_transport.dart';
import 'video_playback_trace.dart';
import 'video_save_selection.dart';
import 'video_save_workspace.dart';
import 'video_save_object_probe.dart';
import 'video_save_staging_budget.dart';
import 'video_save_track_staging.dart';
import 'asset_fingerprints.dart';
import 'asset_fingerprint_cache.dart';
import 'animation_preroll.dart';
import 'source_disposal.dart';
import 'work_cover.dart';
import '../library/host_database.dart';
import 'saved_download_files.dart';
import '../library/mixed_feed_cache.dart';
import '../library/manga_detail_cache.dart';
import '../library/library_migration.dart';
import '../library/external_entity.dart';

part 'source_playback_sessions.dart';
part 'playback_resources.dart';
part 'source_description_coordinator.dart';
part 'source_capability_state.dart';
part 'source_media_cache.dart';
part 'source_image_previews.dart';
part 'source_media_work_session.dart';
part 'selected_image_search_input.dart';
part 'source_asset_fingerprints.dart';
part 'source_image_search_sessions.dart';
part 'source_image_search_preparation.dart';
part 'image_search_controller.dart';
part 'image_search_thumbnails.dart';
part 'source_auth_renewal.dart';
part 'source_operation_executor.dart';
part 'source_interaction_coordinator.dart';
part 'source_execution_context.dart';
part 'source_media_validation.dart';
part 'source_comment_upload.dart';

/// A host-only proof; never part of plugin DTOs or serialized login flows.
typedef SourceAuthenticationCompletion = ({
  String context,
  void Function() checkCurrent,
});

/// Immutable host state captured after beginAuth, before its package await.
final class SourceAuthenticationContext {
  SourceAuthenticationContext._(
    this._registry,
    this._snapshot,
    this._activationEpoch,
  );

  final SourceRegistry _registry;
  final _SourceExecutionSnapshot _snapshot;
  final int _activationEpoch;

  void checkCurrent() {
    if (_registry._cacheDisposal != null) {
      throw const PluginExecutionException('请求已取消', code: 'cancelled');
    }
    if (_activationEpoch !=
            _registry.packages.activationEpoch(_snapshot.pluginId) ||
        !_registry._contexts.isCurrent(_snapshot)) {
      throw const PluginExecutionException('账号已变化，请重新加载', code: 'auth_changed');
    }
  }
}

class SourceRegistry
    implements
        SourcePlugin,
        _SourcePlaybackAccess,
        _SourceDescriptionAccess,
        _SourceMediaAccess,
        _SourceAuthAccess,
        _SourceOperationAccess,
        _SourceInteractionAccess,
        _SourceContextAccess {
  SourceRegistry(
    this.store,
    this.packages,
    this.bridge,
    this.platform, {
    this.runtime = const PluginRuntime(),
    this.useHostPersistence = true,
    this.backgroundReader = false,
    this.uiLocale,
    this.dataSaver = _dataSaverOff,
    this.mediaResourceClock,
    this.imageUploadClock,
    this.imagePreparationActivity,
    InteractionJournal? journal,
    PluginAppearanceStore? appearance,
    SourceCapabilityPolicyStore? capabilityPolicies,
    SourceBottomBarStore? bottomBars,
    SourceTabBarStore? tabBars,
  }) : interactionJournal = journal ?? InteractionJournal(store.preferences),
       appearance =
           appearance ??
           PluginAppearanceStore(packages.root, store.preferences),
       capabilityPolicies =
           capabilityPolicies ?? SourceCapabilityPolicyStore(store.preferences),
       bottomBars = bottomBars ?? SourceBottomBarStore(store.preferences),
       tabBars = tabBars ?? SourceTabBarStore(store.preferences) {
    store.unavailable = packages.blocked;
    store.secrets.writesBlocked = (id) {
      final instance = store.executionInstanceOrNull(id);
      return instance != null && packages.blocked(instance.pluginId);
    };
    if (useHostPersistence) store.databaseReady = () => hostDatabase;
    bridge.isReadOnlyInstance = (id) =>
        this.capabilityPolicies.policyFor(id).readOnly;
    this.capabilityPolicies.addListener(_onCapabilityPoliciesChanged);
  }
  @override
  final SourceStore store;
  final PluginAppearanceStore appearance;
  @override
  final SourceCapabilityPolicyStore capabilityPolicies;
  final SourceBottomBarStore bottomBars;
  final SourceTabBarStore tabBars;
  final Map<String, int> _seenPolicyRevisions = {};

  void _onCapabilityPoliciesChanged() {
    for (final instance in store.metadataInstances) {
      final rev = capabilityPolicies.revision(instance.id);
      if (_seenPolicyRevisions[instance.id] != rev) {
        _seenPolicyRevisions[instance.id] = rev;
        _browseContexts.remove(instance.id);
        _descriptionCoordinator.invalidate(instance.id);
        _execution.invalidateReads(instance.id);
      }
    }
    browsingPolicy.value++;
  }

  @override
  final String Function()? uiLocale;
  static bool _dataSaverOff() => false;
  final bool Function() dataSaver;

  /// Monotonic clock seam for bounded live-resource tests.
  @override
  final Duration Function()? mediaResourceClock;

  /// Monotonic grant-age seam; production uses each upload lease's stopwatch.
  final Duration Function()? imageUploadClock;

  /// Host diagnostic seam: worker started / fully exited, without image data.
  @visibleForTesting
  final void Function(bool running)? imagePreparationActivity;
  final ValueNotifier<int> browsingPolicy = ValueNotifier(0);
  Map<String, dynamic> presentUi(
    String instanceId,
    Map<String, dynamic> value,
  ) {
    final source = store.metadata(instanceId);
    if (source == null) throw StateError('No element');
    return messageCatalogs[source.pluginId]?.declaration(
          value,
          uiLocale?.call() ?? 'en',
        ) ??
        value;
  }

  PluginExecutionException responseError(
    String instanceId,
    Map<String, dynamic> value,
    String fallback, {
    String code = 'source',
  }) {
    final error = PluginExecutionException(
      '${value['message'] ?? fallback}',
      code: code,
      messageKey: value['messageKey'] as String?,
      messageArgs: jsonMap(value['messageArgs']),
    );
    final id = store.find(instanceId).pluginId;
    final catalog = messageCatalogs[id];
    return catalog == null ? error : error.withLocalization(catalog, id);
  }

  String? warningFor(String instanceId, Map<String, dynamic> value) {
    final original = value['sourceWarning'] is Map
        ? jsonMap(value['sourceWarning'])
        : value;
    final parts = <String>[
      if (presentUi(instanceId, original)['warning'] case final String warning)
        warning,
      for (final item in jsonMaps(value['hostWarnings']))
        ErrorMessage.fromJson(item, '${item['fallback'] ?? ''}').render(),
    ];
    return parts.isEmpty ? null : parts.join('\n');
  }

  @override
  final Map<String, PluginLocalization> messageCatalogs = {};
  late final _mediaCache = _SourceMediaCache(this);
  late final _fingerprints = _SourceAssetFingerprints(this);
  CacheLease retainMedia(File file) => _mediaCache.retainMedia(file);
  @override
  Future<HostCacheManager> prepareCache() => _mediaCache.prepareCache();

  @override
  Future<void>? _cacheDisposal;
  Future<void> disposeCache() {
    if (_cacheDisposal case final closing?) return closing;
    final completed = Completer<void>();
    final closing = _cacheDisposal = completed.future;
    unawaited(
      Future<void>.sync(_disposeCache).then<void>(
        (_) => completed.complete(),
        onError: (Object error, StackTrace stack) =>
            completed.completeError(error, stack),
      ),
    );
    return closing;
  }

  Future<void> _disposeCache() {
    final owners = <String, FutureOr<void> Function()>{
      'diagnostics': () => diagnostics.dispose(),
      // The existing notification stream close is an admission signal, not a
      // wait on possibly paused UI subscribers; no media resources belong to it.
      'descriptionNotifications': () => _descriptionCoordinator.dispose(),
      'capabilityPolicies': () {
        capabilityPolicies.removeListener(_onCapabilityPoliciesChanged);
      },
      'reads': () => _execution.clearReads(),
      'declarations': () => _descriptionCoordinator.clearValidated(),
      'bridgeCache': () => bridge.sessionCache.clear(),
      'imageSearch': () => _imageSearch.close(),
      'imagePreparation': () => _imagePreparation.close(),
      'selectedImages': () async {
        final requestId = _pickingImageId;
        if (requestId != null) {
          await sourcePlatformChannel.invokeMethod<void>(
            'cancelImageSearchInput',
            {'requestId': requestId},
          );
        }
        await _imagePickSettled;
        await Future.wait(
          _pickedImageInputs.toList().map((input) => input.close()),
        );
      },
      'fingerprints': () => _fingerprints.close(),
      'media': () => _mediaCache.dispose(),
      'playbackResources': () => _playback.resources.dispose(),
    };
    final closing = {
      for (final entry in owners.entries)
        entry.key: Future<void>.sync(entry.value),
    };
    return settleSourceClosures({
      for (final entry in closing.entries) entry.key: () => entry.value,
      'cacheAttribution': () async {
        // These observers only wait for settlement. The named owners above
        // still report every original error through settleSourceClosures.
        await Future.wait(
          closing.values.map(
            (future) => future.then<void>(
              (_) {},
              onError: (Object _, StackTrace __) {},
            ),
          ),
        );
        // Search/preparation consumers can forget their copies after media's
        // initial drain. Wait for those late writes before releasing the host.
        await _mediaCache.flushOwnership();
      },
    });
  }

  /// Host-owned local database seam; source scripts cannot supply a factory.
  @protected
  Future<AssetFingerprintCache> openFingerprintFeatureCache(Directory root) =>
      AssetFingerprintCache.open(root);

  /// UI fixtures may use the existing in-memory preference seam; production is
  /// always backed by the host database.
  final bool useHostPersistence;
  final bool backgroundReader;

  /// The worker must wait for guarded token rotation before releasing its engine.
  Future<void> drainCreatorRenewals() async {
    await Future.wait(_auth._refreshing.values.toList());
    await store.pendingSaves;
  }

  /// Keep only the opaque guard in memory. A legitimate guarded token refresh
  /// may advance the credential revision without advancing account identity.
  bool Function() guardCreatorRead(String instance) {
    final snapshot = _contexts.capture(_contexts.requireInstance(instance));
    return () =>
        _contexts.canAdvanceCredentials(snapshot) &&
        accountAccessFailure(instance) == null;
  }

  final creatorAccessChanges =
      ValueNotifier<({String instance, bool revoke, int version})?>(null);
  @override
  late final diagnostics = HostDiagnostics(
    enabled:
        readLocalPreference<bool>(
          store.preferences,
          'wowgallery_developer_diagnostics',
        ) ??
        false,
    persist: (value) => commitLocalPreference(
      store.preferences,
      'wowgallery_developer_diagnostics',
      value,
    ),
  );

  @override
  DiagnosticOutcome diagnosticOutcome(Object error) {
    if (error is DioException) {
      return error.type == DioExceptionType.cancel
          ? DiagnosticOutcome.cancelled
          : DiagnosticOutcome.network;
    }
    if (error is FileSystemException) return DiagnosticOutcome.storage;
    if (error is TimeoutException) return DiagnosticOutcome.network;
    if (error is PluginExecutionException) {
      return switch (error.code) {
        'cancelled' => DiagnosticOutcome.cancelled,
        'auth_changed' => DiagnosticOutcome.accountChanged,
        'auth' || 'auth_required' => DiagnosticOutcome.auth,
        'permission' || 'forbidden' => DiagnosticOutcome.permission,
        'network' => DiagnosticOutcome.network,
        _ => DiagnosticOutcome.plugin,
      };
    }
    return DiagnosticOutcome.unknown;
  }

  @override
  String diagnosticErrorCode(Object error) => switch (error) {
    PluginExecutionException() => error.code,
    DioException() =>
      error.type == DioExceptionType.cancel
          ? 'cancelled'
          : error.response?.statusCode != null
          ? 'http_${error.response!.statusCode}'
          : 'network',
    TimeoutException() => 'timeout',
    FileSystemException() => 'storage',
    _ => 'other',
  };

  @override
  late final GalleryState gallery = GalleryState(
    store,
    descriptionFor: cachedDescription,
    databaseReady: useHostPersistence ? () => hostDatabase : null,
  );
  late final HostSearchStore searchSettings = HostSearchStore(
    store.preferences,
    databaseReady: useHostPersistence ? () => hostDatabase : null,
  );
  Future<MixedFeedCache>? _mixedFeedCache;

  Future<MixedFeedCache>? get mixedFeedCache => useHostPersistence
      ? _mixedFeedCache ??= hostDatabase.then(MixedFeedCache.new).catchError((
          Object error,
        ) {
          _mixedFeedCache = null;
          throw error;
        })
      : null;

  Future<MangaDetailCache>? _mangaDetailCache;

  Future<MangaDetailCache>? get mangaDetailCache => useHostPersistence
      ? _mangaDetailCache ??= hostDatabase
            .then(MangaDetailCache.new)
            .catchError((Object error) {
              _mangaDetailCache = null;
              throw error;
            })
      : null;

  Future<void> _clearMangaDetailCacheInstance(String id) async {
    if (_database == null) return;
    try {
      await (await mangaDetailCache)?.clearInstance(id);
    } catch (error) {
      if (kDebugMode) {
        debugPrint('Manga detail cache cleanup: ${error.runtimeType}');
      }
    }
  }

  Future<String?> mixedFeedCacheScope(String id) async {
    final instance = store.metadata(id);
    if (instance == null ||
        !instance.enabled ||
        !packages.isEnabled(instance.pluginId) ||
        accountAccessFailure(id) != null) {
      return null;
    }
    final live = browseSessionContext(id);
    final credentialRevision = store.secrets.revision(id);
    final manifest = (await package(instance.pluginId)).manifest;
    // Native directory and photo grants need live validation.
    if (!manifest.permissions.contains('http') ||
        [
          'media',
          'documents',
          'smb',
          'webdav',
        ].any(manifest.permissions.contains)) {
      return null;
    }
    final scope = await store.secrets
        .browsingCacheScope(id, SourceHostBridge.credentialFields, [
          id,
          instance.pluginId,
          instance.configurationJson,
          packages.activationContext(instance.pluginId),
          favoriteCoverEpoch(id),
        ]);
    return live == browseSessionContext(id) &&
            credentialRevision == store.secrets.revision(id)
        ? scope
        : null;
  }

  Future<void> _clearMixedFeedInstance(String id) async {
    if (_database == null) return;
    try {
      await (await mixedFeedCache)?.clear(instance: id);
    } catch (error) {
      if (kDebugMode) {
        debugPrint('Mixed feed cache cleanup: ${error.runtimeType}');
      }
    }
  }

  HostDatabase? get loadedDatabase => store.database;

  Future<HostDatabase>? _database;
  Future<HostDatabase> get hostDatabase =>
      _database ??= _openDatabase().catchError((Object error) {
        _database = null;
        throw error;
      });
  Future<HostDatabase> _openDatabase() async {
    if (!useHostPersistence) {
      throw StateError('Fixture must provide its own isolated host database');
    }
    final support = await getApplicationSupportDirectory();
    final file = File('${support.path}/host-library/gallery.sqlite');
    await file.parent.create(recursive: true);
    final database = HostDatabase.open(file);
    HostSearchStore? search;
    try {
      await migrateHostLibrary(database, support, store);
      search = searchSettings;
      search.attach(database);
      store.database = database;
      return database;
    } catch (_) {
      if (identical(store.database, database)) store.database = null;
      search?.detach(database);
      await database.close();
      rethrow;
    }
  }

  @override
  final PluginPackages packages;
  @override
  final SourceHostBridge bridge;
  @override
  final PlatformSourceBridge platform;
  @override
  final PluginRuntime runtime;
  @override
  final InteractionJournal interactionJournal;
  late final _playback = _SourcePlaybackSessions(this);

  @override
  void _acceptPlaybackResources(
    String id,
    SourcePackage source,
    String operation,
    Map<String, dynamic> result,
  ) {
    _playback.resources.accept(id, source, operation, result);
    if (_previewListOperations.contains(operation) &&
        cachedDescription(id)?.reuseImagePreviews == true &&
        SourceMediaPolicy(
          cachedDescription(id),
        ).allows('image', SourceMediaUse.preview) &&
        const {
          'large',
          'original',
        }.contains(gallery.display(id)['previewQuality'])) {
      _mediaCache._cards.accept(id, source, result);
    }
  }

  Future<void> closePlayback([String? instanceId]) =>
      _playback.closePlayback(instanceId);

  Future<SourceMediaCatalog> mediaCatalog(
    AssetRef ref, {
    String? profileId,
    PluginCancellation? cancellation,
  }) => _playback.mediaCatalog(
    ref,
    profileId: profileId,
    cancellation: cancellation,
  );

  /// First playback may reuse a fresh detail admitted by this registry.
  /// Identity, expiry or authorization loss falls back to a live catalog read.
  Future<SourceMediaCatalog> mediaCatalogForPlayback(
    SourceWork loadedDetail,
    AssetRef ref, {
    PluginCancellation? cancellation,
  }) {
    if (!_playback.hasAcceptedDetail(loadedDetail)) {
      return mediaCatalog(ref, cancellation: cancellation);
    }
    return _playback.mediaCatalog(
      ref,
      loadedDetail: loadedDetail,
      cancellation: cancellation,
    );
  }

  void checkMediaCatalogCurrent(SourceMediaCatalog catalog) =>
      _playback.checkMediaCatalogCurrent(catalog);

  /// Whether this catalog has an unused, short-lived playback offer. An
  /// expired offer returns false and a stale execution context is rejected.
  /// The actual selected tracks and URLs are authorized only when opened.
  bool hasPreparedPlaybackProfile(
    SourceMediaCatalog catalog, {
    String? profileId,
  }) => _playback.hasPreparedPlaybackProfile(catalog, profileId);

  Future<PreparedVideoSave> prepareVideoSave(
    VideoSaveSelection selection, {
    String? expectedPrincipalHash,
    PluginCancellation? cancellation,
  }) => _playback.prepareVideoSave(
    selection,
    expectedPrincipalHash: expectedPrincipalHash,
    cancellation: cancellation,
  );

  Future<PlaybackSession> openVideoSaveInspection(PreparedVideoSave prepared) =>
      _playback.openVideoSaveInspection(prepared);

  VideoSaveTrackDescription videoSaveTrackDescription(
    PreparedVideoSave prepared,
    SourceMediaKind kind,
  ) => _playback.videoSaveTrackDescription(prepared, kind);

  /// Checks only the original execution's account/configuration continuity;
  /// it grants no resource read, complete-save decision or publication.
  void checkVideoSaveExecutionCurrent(PreparedVideoSave prepared) =>
      _playback.checkVideoSaveExecutionCurrent(prepared);

  Future<PreparedVideoSave> reprepareVideoSave(
    PreparedVideoSave original, {
    PluginCancellation? cancellation,
  }) => _playback.reprepareVideoSave(original, cancellation: cancellation);

  Future<Map<SourceMediaKind, VideoSaveObject>> inspectVideoSaveObjects(
    PreparedVideoSave prepared,
  ) => _playback.inspectVideoSaveObjects(prepared);

  Future<bool> matchesVideoSaveObjects(
    PreparedVideoSave prepared, {
    required Map<SourceMediaKind, VideoSaveTrackEvidence> expected,
    required void Function() checkCurrent,
  }) => _playback.matchesVideoSaveObjects(
    prepared,
    expected: expected,
    checkCurrent: checkCurrent,
  );

  Future<Map<SourceMediaKind, VideoSaveObject>> stageVideoSaveTracks(
    PreparedVideoSave prepared, {
    required VideoSaveWorkspace workspace,
    required VideoSaveStagingBudget budget,
    bool revalidateRetained = false,
  }) => _playback.stageVideoSaveTracks(
    prepared,
    workspace: workspace,
    budget: budget,
    revalidateRetained: revalidateRetained,
  );

  Future<PlaybackSession> openSelectedPlayback(
    SourceMediaSelection selection, {
    bool automatic = false,
    PluginCancellation? cancellation,
  }) => _playback.openPlayback(
    selection.catalog.ref,
    selection: selection,
    automatic: automatic,
    cancellation: cancellation,
  );

  Future<PlaybackSession> openPlayback(
    AssetRef ref, {
    String? variantId,
    PluginCancellation? cancellation,
  }) => _playback.openPlayback(
    ref,
    variantId: variantId,
    cancellation: cancellation,
  );

  final _creatorServices = Expando<CreatorLibraryService>();
  CreatorLibraryService? _admissionMapping;
  bool _creatorMappingForeground = false;

  CreatorLibraryService creatorMapping(CreatorLibraryStore library) =>
      _creatorServices[library] ??= CreatorLibraryService(library, this)
        ..setForeground(_creatorMappingForeground);

  void setCreatorMappingForeground(bool value) {
    _creatorMappingForeground = value;
    _admissionMapping?.setForeground(value);
  }

  Future<CreatorLibraryStore>? _creatorLibrary;
  Future<CreatorLibraryStore> get creatorLibrary => _creatorLibrary ??=
      (() async {
        final support = await getApplicationSupportDirectory();
        late final CreatorLibraryStore library;
        library = CreatorLibraryStore(
          Directory('${support.path}/creator-library'),
          database: await hostDatabase,
          onCreatorAdded: (id, selected) {
            _admissionMapping ??= creatorMapping(library);
            _admissionMapping!.mapNewCreator(id, selected);
          },
        );
        _admissionMapping = creatorMapping(library);
        await library.load();
        await library.migrateDefaultMixedSelection();
        await library.ensureDefaultGroups();
        await library.purgeExpiredRecycleBin();
        return library;
      })().catchError((Object error) {
        _creatorLibrary = null;
        throw error;
      });
  late final _interactions = _SourceInteractionCoordinator(this);
  late final _descriptionCoordinator = _SourceDescriptionCoordinator(this);
  @override
  late final _execution = _SourceOperationExecutor(this);
  @override
  late final _imageSearch = _SourceImageSearchSessions(this);
  late final _imagePreparation = _SourceImageSearchPreparation(this);
  final _pickedImageInputs = <SelectedImageSearchInput>{};
  final _commentUploadAttempts = <String, _CommentUploadAttempt>{};

  @override
  bool _hasCommentUploadAttempt(
    SourceInstance instance,
    String operation,
    Map<String, dynamic> parameters,
  ) {
    final handles = parameters['_commentUploadHandles'];
    final attempt = handles is List && handles.isNotEmpty
        ? _commentUploadAttempts[handles.first]
        : null;
    return attempt != null &&
        attempt.operation == operation &&
        attempt.work.instanceId == instance.id &&
        attempt.work.id == parameters['id'] &&
        attempt.binding == browseSessionContext(instance.id);
  }

  @override
  Future<Map<String, dynamic>> _uploadCommentImage(
    SourceInstance instance,
    SourcePackage source,
    String operation,
    Map<String, dynamic> parameters,
    Map<String, dynamic> arguments,
    CancelToken cancel,
    void Function() checkExecution,
  ) async {
    try {
      return await _sendScopedCommentImage(
        instance,
        source,
        operation,
        parameters,
        arguments,
        cancel,
        checkExecution,
      );
    } on Exception {
      // Return an upload failure to the script. Only the script knows whether
      // it has reached the separate comment submit request.
      return {'status': 0};
    }
  }

  bool _pickingImage = false;
  String? _pickingImageId;
  Future<void>? _imagePickSettled;

  /// Native chooser is host-only; it grants neither scripts nor sources files.
  Future<SelectedImageSearchInput?> pickImageSearchInput() async {
    if (_pickingImage || _cacheDisposal != null) {
      throw const PluginExecutionException(
        'Image chooser unavailable',
        code: 'image_search_busy',
      );
    }
    _pickingImage = true;
    final random = Random.secure();
    final requestId = _pickingImageId = List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    final settled = Completer<void>();
    _imagePickSettled = settled.future;
    try {
      final cache = await prepareCache();
      if (_cacheDisposal != null) {
        throw const PluginExecutionException(
          'Image chooser cancelled',
          code: 'cancelled',
        );
      }
      final value = await sourcePlatformChannel.invokeMethod<Object?>(
        'chooseImageSearchInput',
        {'requestId': requestId},
      );
      if (value == null) return null;
      if (value is! Map || value['path'] is! String) {
        throw const FormatException('Invalid selected image');
      }
      final returned = File(value['path'] as String);
      final root = p.normalize(await cache.temporary.resolveSymbolicLinks());
      final cachePath = p.normalize(cache.temporary.absolute.path);
      final parent = p.dirname(p.normalize(returned.absolute.path));
      final name = p.basename(returned.path);
      final file = File(p.join(root, name));
      if ((!p.equals(parent, cachePath) && !p.equals(parent, root)) ||
          !RegExp(r'^wowgallery-work-[a-f0-9]{32}\.image$').hasMatch(name) ||
          await FileSystemEntity.type(returned.path, followLinks: false) !=
              FileSystemEntityType.file ||
          !p.equals(await returned.resolveSymbolicLinks(), file.path)) {
        throw const FormatException('Unowned selected image');
      }
      // Only after proving the narrow cache identity may invalid copies be removed.
      final bytes = value['bytes'], mime = value['mimeType'];
      if (bytes is! int ||
          bytes < 1 ||
          bytes > 32 * 1024 * 1024 ||
          await file.length() != bytes ||
          mime is! String ||
          !mime.startsWith('image/') ||
          mime.length > 128) {
        await file.delete();
        throw const FormatException('Invalid selected image');
      }
      // No await may separate this final admission check from registration.
      if (_cacheDisposal != null) {
        await file.delete();
        throw const PluginExecutionException(
          'Image chooser cancelled',
          code: 'cancelled',
        );
      }
      // Android may spell its cache through a system directory alias. Pin all
      // reads/deletion to the proven canonical file; keep the cache's own
      // spelling for registration and leases so clearing observes the hold.
      final cacheFile = File(p.join(cachePath, name));
      cache.register(cacheFile, CacheCategory.sharing);
      final input = SelectedImageSearchInput._(
        this,
        file,
        cacheFile,
        mime,
        bytes,
        cache,
        cache.retain(cacheFile),
      );
      _pickedImageInputs.add(input);
      return input;
    } finally {
      _pickingImage = false;
      _pickingImageId = null;
      settled.complete();
    }
  }

  /// Prepares only the independent copy held by the current image-search use.
  /// Does not upload or change the source image or browsing cache.
  Future<PreparedImageSearchImage> prepareImageSearchImage(
    MediaWorkSession input,
    SourceImageSearchDescription limits, {
    PluginCancellation? cancellation,
  }) => _imagePreparation.prepare(input, limits, cancellation);

  /// Host-only upload of the currently owned working copy, after the host has
  /// prepared its encoding and removed private metadata. Call inside one use
  /// callback and await all selected service jobs before returning from it.
  /// This grants no script a path, source reference or media credentials.
  Future<SourceImageSearchPage> searchPreparedImage(
    String serviceId,
    MediaWorkSession input, {
    required ({String mimeType, int width, int height}) encoding,
    PluginCancellation? cancellation,
  }) => _imageSearch.search(serviceId, input, encoding, cancellation);

  /// One pending candidate query authorized by the active review's Send action.
  /// This does not change the signed provider declaration or enable searches.
  Future<SourceImageSearchPage> validatePreparedImage(
    String serviceId,
    MediaWorkSession input, {
    required ImageSearchController review,
    required ({String mimeType, int width, int height}) encoding,
    PluginCancellation? cancellation,
  }) {
    final job = review._services[serviceId]?.job;
    if (!identical(review.registry, this) ||
        !identical(review.input, input) ||
        job == null ||
        job.validationClaimed ||
        !identical(cancellation, job.cancel)) {
      _SourceImageSearchSessions._invalid();
    }
    job.checkValidation();
    job.validationClaimed = true;
    return _imageSearch.search(
      serviceId,
      input,
      encoding,
      cancellation,
      validation: job,
    );
  }

  /// Continues a real result inside the same active input consumer. The host
  /// supplies the opaque cursor and original attempt; this grants no upload.
  Future<SourceImageSearchPage> nextImageSearchPage(
    String serviceId,
    MediaWorkSession input,
    SourceImageSearchPage previous, {
    PluginCancellation? cancellation,
  }) => _imageSearch.search(
    serviceId,
    input,
    null,
    cancellation,
    previous: previous,
  );

  /// A distinct user action authorizes one new image send for a paid page.
  Future<SourceImageSearchPage> resubmitImageSearchPage(
    String serviceId,
    MediaWorkSession input,
    SourceImageSearchPage previous, {
    required ({String mimeType, int width, int height}) encoding,
    PluginCancellation? cancellation,
  }) => _imageSearch.search(
    serviceId,
    input,
    encoding,
    cancellation,
    previous: previous,
    resubmit: true,
  );

  @override
  void _checkImageSearchPage(
    SourceInstance instance,
    SourcePackage source,
    Map<String, dynamic> parameters,
    PluginCancellation? cancellation,
  ) => _imageSearch.checkPage(instance, source, parameters, cancellation);

  @override
  Future<Object?> _imageSearchPageHttp(
    SourceInstance instance,
    SourcePackage source,
    Map<String, dynamic> parameters,
    Map<String, dynamic> arguments,
    CancelToken cancel,
    PluginCancellation? cancellation,
    void Function() checkExecution,
  ) => _imageSearch.pageHttp(
    instance,
    source,
    parameters,
    arguments,
    cancel,
    cancellation,
    checkExecution,
  );

  @override
  Future<Map<String, dynamic>> _uploadImage(
    SourceInstance instance,
    SourcePackage source,
    Map<String, dynamic> parameters,
    Map<String, dynamic> arguments,
    CancelToken cancel,
    void Function() checkExecution,
  ) => _imageSearch.upload(
    instance,
    source,
    parameters,
    arguments,
    cancel,
    checkExecution,
  );
  @override
  late final _contexts = _SourceExecutionContexts(this);
  @override
  Future<Object?> _imageSearchPreflightHttp(
    SourceInstance instance,
    SourcePackage source,
    Map<String, dynamic> parameters,
    Map<String, dynamic> arguments,
    CancelToken cancel,
    PluginCancellation? cancellation,
    void Function() checkExecution,
  ) => _imageSearch.preflightHttp(
    instance,
    source,
    parameters,
    arguments,
    cancel,
    cancellation,
    checkExecution,
  );
  @override
  void _checkInstanceSnapshot(SourceInstance instance) =>
      _contexts.checkInstanceSnapshot(instance);
  @override
  String _specificationContext(String id, SourcePackage source) =>
      _contexts.specificationContext(id, source);
  @override
  Future<Map<String, dynamic>> _validatedSpecification(
    SourceInstance instance,
    SourcePackage source,
    PluginCancellation? cancellation,
  ) => _descriptionCoordinator.validatedSpecification(
    instance,
    source,
    cancellation,
  );

  late final _auth = _SourceAuthRenewal(this);
  @override
  SourceDescription? cachedDescription(String id) =>
      _descriptionCoordinator.cachedDescription(id);
  SourceDescription? cachedRawDescription(String id) =>
      _descriptionCoordinator.cachedRawDescription(id);
  Stream<void> get descriptionChanges => _descriptionCoordinator.changes.stream;

  Future<PreparedExternalAction> prepareExternal(
    String targetId,
    String actionId,
    ExternalEntity entity, {
    PluginCancellation? cancellation,
  }) => _interactions.prepareExternal(
    targetId,
    actionId,
    entity,
    cancellation: cancellation,
  );
  Future<Map<String, dynamic>> submitExternal(
    PreparedExternalAction session,
    Map<String, dynamic> values,
  ) => _interactions.submitExternal(session, values);

  /// Shared stable identity for reading; public/permission sources use the
  /// instance namespace. Credentials without a known account never share anon.
  Future<String?> readerAccount(
    String id,
    SourceDescription description,
  ) async {
    for (final field in <String>{
      '${description.auth.data['identityCredential'] ?? 'userId'}',
      'username',
    }) {
      if (!SourceHostBridge.credentialFields.contains(field)) continue;
      final value =
          _auth.identity(id, field) ?? await store.secrets.read(id, field);
      if (value != null && value.isNotEmpty) {
        return interactionAccount(id, field);
      }
    }
    for (final field in [
      'accessToken',
      'refreshToken',
      'authToken',
      'bearerToken',
      'apiKey',
      'password',
      'csrfToken',
    ]) {
      if ((await store.secrets.read(id, field) ?? '').isNotEmpty) return null;
    }
    return 'anonymous';
  }

  @override
  Future<String> interactionAccount(String id, String credential) =>
      _interactions.interactionAccount(id, credential);
  @override
  Future<String?> knownInteractionAccount(String id, String credential) =>
      _interactions.knownInteractionAccount(id, credential);
  @override
  Future<Map<String, dynamic>?> pendingInteraction(
    String id,
    String credential,
    String operation,
    String entity,
  ) => _interactions.pendingInteraction(id, credential, operation, entity);
  @override
  bool interactionBusy(String instance, String scope, String id) =>
      _interactions.interactionBusy(instance, scope, id);
  Future<void> queueInteraction(
    String instance,
    String scope,
    String id,
    Future<void> Function() perform,
  ) => _interactions.queueInteraction(instance, scope, id, perform);
  Future<Map<String, dynamic>> confirmPendingReply(
    String instanceId,
    String id,
    String? parentId,
    String createdId,
  ) => _interactions.confirmPendingReply(instanceId, id, parentId, createdId);
  @override
  Future<Map<String, dynamic>> call(
    String instanceId,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  }) async {
    final metadata = store.metadata(instanceId);
    if (metadata == null) throw StateError('No element');
    SourceInstanceDirectory.requireOperation(metadata.role, operation);
    final span = diagnostics.begin(
      instanceId,
      operation,
      DiagnosticPhase.operation,
    );
    final snapshot = span != null && store.metadata(instanceId) != null
        ? _contexts.capture(store.find(instanceId))
        : null;
    var outcome = DiagnosticOutcome.success;
    String? code;
    try {
      if (operation == 'imageSearchPage') {
        // Reject a forged operation before the coordinator can describe a
        // guest plugin. The executor rechecks after its asynchronous work.
        _imageSearch.checkPageAdmission(instanceId, parameters, cancellation);
      }
      return await _interactions.call(
        instanceId,
        operation,
        parameters,
        cancellation: cancellation,
      );
    } catch (error) {
      outcome = diagnosticOutcome(error);
      code = diagnosticErrorCode(error);
      rethrow;
    } finally {
      diagnostics.end(
        span,
        outcome,
        current: snapshot != null && _contexts.canAdvanceCredentials(snapshot),
        errorCode: code,
        cancellationReason: cancellation?.reason?.name,
      );
    }
  }

  Future<Map<String, dynamic>?> pendingForm(
    String instance,
    String id,
    Map<String, dynamic> action,
  ) => _interactions.pendingForm(instance, id, action);

  /// `readPerformed` records execution of the declared confirmation operation;
  /// the source's read contract still determines network freshness.
  Future<Map<String, dynamic>> confirmPendingForm(
    String instance,
    String id,
    Map<String, dynamic> action, {
    String? expectedFingerprint,
  }) => _interactions.confirmPendingForm(
    instance,
    id,
    action,
    expectedFingerprint: expectedFingerprint,
  );

  /// Source filters may arrive with a request without a gallery notification.
  /// Callers caching visibility must also observe local gallery changes.
  int get sourceVisibilityRevision => _interactions._visibilityRevision;

  bool hidden(SourceWork work) => _interactions.hidden(work);

  Future<LocalFavoriteStore>? _favorites;
  Future<LocalFavoriteStore> get localFavorites =>
      _favorites ??= _openFavorites().catchError((Object error) {
        _favorites = null;
        throw error;
      });
  Future<LocalFavoriteStore> _openFavorites() async {
    final support = await getApplicationSupportDirectory();
    final favorites = LocalFavoriteStore(
      Directory('${support.path}/local-favorites'),
      database: await hostDatabase,
    );
    await favorites.load();
    await favorites.ensureDefaultGroups();
    await favorites.purgeExpiredRecycleBin();
    return favorites;
  }

  File? cachedCover(SourceWork work) => _mediaCache.cachedCover(work);

  /// Synchronously returns a hot cached [File] for [ref] (or its authorized
  /// [hint] locator within the same execution session) so widgets such as
  /// avatars and Hero targets can paint on frame 0 without flashing a spinner.
  ///
  /// Defaults to O(1) pure RAM lookup (`verifyDisk: false`) to avoid blocking
  /// the UI thread with synchronous disk `stat()` calls.
  File? peekCachedMediaSync(
    AssetRef ref, {
    Map<String, dynamic>? hint,
    bool exactQuality = false,
    bool verifyDisk = false,
  }) => _mediaCache.peekCachedMediaSync(
    ref,
    hint: hint,
    exactQuality: exactQuality,
    verifyDisk: verifyDisk,
  );

  @override
  int _storedAccountVersion(String id) => _accountEpoch[id] ?? 0;
  @override
  bool _hasAuthenticationFailure(String id) =>
      _authenticationFailures.contains(id);
  @override
  int? _interactionVersion(String id) => _interactions.version(id);
  @override
  void _rememberIdentity(String id, String field, String value) =>
      _auth.remember(id, field, value);

  @override
  String? _knownIdentity(String id, String field) => _auth.identity(id, field);

  final Map<String, int> _accountEpoch = {};
  final Set<String> _authenticationFailures = {};
  final _accountAccessFailures =
      <
        String,
        ({String previous, String context, PluginExecutionException error})
      >{};
  @override
  int accountVersion(String id) => _accountEpoch[id] ?? 0;

  /// Keep the access failure visible when its invalidation cancels a page read.
  @override
  PluginExecutionException? accountAccessFailure(String id) {
    final failure = _accountAccessFailures[id];
    if (failure == null) return null;
    return failure.context == browseSessionContext(id) ? failure.error : null;
  }

  /// True only for the exact session revoked by the current access failure.
  /// A subsequent login, configuration edit or invalidation breaks the link.
  bool deniedBrowseSession(String id, String previous) =>
      _accountAccessFailures[id]?.previous == previous &&
      accountAccessFailure(id) != null;

  final _browseContexts =
      <
        String,
        ({
          (int, String, bool, String, String, bool, int) inputs,
          String encoded,
        })
      >{};

  /// Navigation and display preferences do not change authorization or results.
  String browseSessionContext(String id) {
    final instance = store.metadata(id);
    final version = accountVersion(id);
    if (instance == null) {
      _browseContexts.remove(id);
      return jsonEncode([id, version, null]);
    }
    final activation = packages.activationContext(instance.pluginId);
    final enabled = packages.isEnabled(instance.pluginId);
    final policyRev = capabilityPolicies.revision(id);
    final inputs = (
      version,
      instance.pluginId,
      instance.enabled,
      instance.configurationJson,
      activation,
      enabled,
      policyRev,
    );
    final previous = _browseContexts[id];
    if (previous != null && previous.inputs == inputs) return previous.encoded;
    final encoded = jsonEncode([
      version,
      instance.pluginId,
      instance.enabled,
      jsonDecode(instance.configurationJson),
      activation,
      enabled,
      if (policyRev > 0) policyRev,
    ]);
    _browseContexts[id] = (inputs: inputs, encoded: encoded);
    return encoded;
  }

  @override
  bool accountNeedsLogin(String id) => _authenticationFailures.contains(id);
  String? cachedCoverKind(SourceWork work) => _mediaCache.cachedCoverKind(work);

  final Map<String, int> _favoriteCoverEpoch = {};
  static String _coverEpochKey(String id) =>
      'wowgallery_favorite_cover_epoch:$id';
  int favoriteCoverEpoch(String id) =>
      _favoriteCoverEpoch[id] ??
      store.preferences.getInt(_coverEpochKey(id)) ??
      0;
  Future<bool> canUseFavoriteCover(LocalFavorite favorite) async {
    final epoch = favoriteCoverEpoch(favorite.ref.instanceId);
    if (favorite.coverEpoch != epoch) return false;
    try {
      final instance = store.find(favorite.ref.instanceId);
      if (!instance.enabled) return false;
      final source = await package(instance.pluginId);
      final allowed = await platform.canReadCachedMedia(
        source.manifest,
        instance,
        favorite.ref,
        favorite.coverKind,
      );
      return allowed && epoch == favoriteCoverEpoch(favorite.ref.instanceId);
    } catch (_) {
      return false;
    }
  }

  @override
  Future<SourcePackage> package(String id) async {
    VideoPlaybackTrace.currentPackageRead?.mark('lookup_begin');
    if (!packages.isEnabled(id)) {
      throw const PluginExecutionException('此插件已禁用，配置和下载已保留', code: 'disabled');
    }
    final activation = packages.activationContext(id);
    VideoPlaybackTrace.currentPackageRead?.mark('lookup_ready');
    final value = backgroundReader
        ? await packages.inspect(id)
        : await packages.active(id);
    if (activation != packages.activationContext(id)) {
      throw const PluginExecutionException(
        '来源插件已变化，请重新加载',
        code: 'auth_changed',
      );
    }
    if (value == null) {
      throw const PluginExecutionException('来源插件未安装', code: 'disabled');
    }
    messageCatalogs[id] = value.manifest.localization;
    return value;
  }

  @override
  Future<Map<String, dynamic>> _call(
    SourceInstance instance,
    SourcePackage source,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
    bool validateOnly = false,
    bool authRenewal = false,
  }) => _execution.call(
    instance,
    source,
    operation,
    parameters,
    cancellation: cancellation,
    validateOnly: validateOnly,
    authRenewal: authRenewal,
  );

  @override
  Future<Map<String, dynamic>> _executeCall(
    String id,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
    Map<String, dynamic>? specification,
    bool confirmedMutation = false,
  }) => _execution.execute(
    id,
    operation,
    parameters,
    cancellation: cancellation,
    specification: specification,
    confirmedMutation: confirmedMutation,
  );

  @override
  Future<void> _refresh(
    SourceInstance instance,
    SourcePackage source,
    String operation,
    Map<String, dynamic> auth,
  ) => _auth.refresh(instance, source, operation, auth);

  Future<SourceDescription> specification(
    String id, {
    PluginCancellation? cancellation,
  }) => _descriptionCoordinator.specification(id, cancellation: cancellation);

  /// Unmasked raw declaration (before per-instance capability projection),
  /// used by capability toggle & bottom bar editors so disabled items remain
  /// visible and re-enableable.
  Future<SourceDescription> rawSpecification(
    String id, {
    PluginCancellation? cancellation,
  }) => _descriptionCoordinator.specification(
    id,
    cancellation: cancellation,
    applyCapabilityPolicy: false,
  );

  /// Local editor metadata: no network, platform access or credential mutation.
  Future<SourceDescription> localSpecification(
    String id, {
    PluginCancellation? cancellation,
  }) => _descriptionCoordinator.localSpecification(
    id,
    cancellation: cancellation,
  );

  /// Unmasked local declaration for capability & bottom bar editors.
  Future<SourceDescription> rawLocalSpecification(
    String id, {
    PluginCancellation? cancellation,
  }) => _descriptionCoordinator.localSpecification(
    id,
    cancellation: cancellation,
    applyCapabilityPolicy: false,
  );

  /// Installed-plugin declarations for unbound public links, with no host I/O.
  Future<SourceDescription> localPluginSpecification(
    String pluginId, {
    PluginCancellation? cancellation,
  }) => _descriptionCoordinator.localPluginSpecification(
    pluginId,
    cancellation: cancellation,
  );

  void invalidateMedia() => _mediaCache.invalidateMedia();

  /// Capture synchronously after beginAuth's legitimate credential writes.
  /// This proof stays in the host and never enters a plugin flow Map.
  SourceAuthenticationContext captureCompletedAuthentication(
    String instanceId,
  ) {
    if (_cacheDisposal != null) {
      throw const PluginExecutionException('请求已取消', code: 'cancelled');
    }
    final instance = store.instances
        .where((value) => value.id == instanceId)
        .firstOrNull;
    if (instance == null) {
      throw const PluginExecutionException('账号已变化，请重新加载', code: 'auth_changed');
    }
    final snapshot = _contexts.capture(instance);
    final context = SourceAuthenticationContext._(
      this,
      snapshot,
      packages.activationEpoch(snapshot.pluginId),
    );
    context.checkCurrent();
    return context;
  }

  /// Accept only this workflow's completed authorization transition. The
  /// returned context is host-verified, never adopted from plugin result data.
  Future<SourceAuthenticationCompletion> acceptCompletedAuthentication(
    String instanceId, {
    required String expectedContext,
    required int expectedCredentialRevision,
    PluginCancellation? cancellation,
  }) async {
    void checkOwner() {
      cancellation?.check();
      if (_cacheDisposal != null) {
        throw const PluginExecutionException('请求已取消', code: 'cancelled');
      }
    }

    checkOwner();
    final instance = store.instances
        .where((value) => value.id == instanceId)
        .firstOrNull;
    if (instance == null) {
      throw const PluginExecutionException('账号已变化，请重新加载', code: 'auth_changed');
    }
    final before = _contexts.capture(instance);
    final activationEpoch = packages.activationEpoch(before.pluginId);
    void checkBeforeCommit() {
      checkOwner();
      if (expectedContext != browseSessionContext(instanceId) ||
          expectedCredentialRevision != store.secrets.revision(instanceId) ||
          activationEpoch != packages.activationEpoch(before.pluginId) ||
          !_contexts.isCurrent(before)) {
        throw const PluginExecutionException(
          '账号已变化，请重新加载',
          code: 'auth_changed',
        );
      }
    }

    checkBeforeCommit();
    final after = _SourceExecutionSnapshot(
      instanceId: before.instanceId,
      pluginId: before.pluginId,
      role: before.role,
      enabled: before.enabled,
      pluginEnabled: before.pluginEnabled,
      account: before.account + 1,
      activation: before.activation,
      configuration: before.configuration,
      credentials: before.credentials,
      proxy: before.proxy,
    );
    await _invalidateAccount(
      instanceId,
      expectedAccount: before.account,
      beforeCommit: checkBeforeCommit,
    );
    // Persistence is an await after the commit. A competing transition cannot
    // turn this old completion into a success; never compensate over new state.
    void checkAfterCommit() {
      checkOwner();
      if (activationEpoch != packages.activationEpoch(before.pluginId) ||
          !_contexts.isCurrent(after)) {
        throw const PluginExecutionException(
          '账号已变化，请重新加载',
          code: 'auth_changed',
        );
      }
    }

    checkAfterCommit();
    return (
      context: browseSessionContext(instanceId),
      checkCurrent: checkAfterCommit,
    );
  }

  @override
  Future<void> invalidateAccount(
    String instanceId, {
    bool revokeFavoriteCovers = true,
    bool authenticationFailure = false,
    PluginExecutionException? accessFailure,
    PluginCancellation? completingRead,
    int? expectedAccount,
  }) => _invalidateAccount(
    instanceId,
    revokeFavoriteCovers: revokeFavoriteCovers,
    authenticationFailure: authenticationFailure,
    accessFailure: accessFailure,
    completingRead: completingRead,
    expectedAccount: expectedAccount,
  );

  // Keep the public override contract stable; only the host completion above
  // supplies a guard. Existing completeAuth/renewal callers retain their checks.
  Future<void> _invalidateAccount(
    String instanceId, {
    bool revokeFavoriteCovers = true,
    bool authenticationFailure = false,
    PluginExecutionException? accessFailure,
    PluginCancellation? completingRead,
    int? expectedAccount,
    void Function()? beforeCommit,
  }) async {
    beforeCommit?.call();
    diagnostics.clearInstance(instanceId);
    final invalidationContext = _contexts.invalidationContext(instanceId);
    final failedContext = accessFailure == null
        ? null
        : browseSessionContext(instanceId);
    await closePlayback(instanceId);
    beforeCommit?.call();
    if (invalidationContext != _contexts.invalidationContext(instanceId) ||
        (expectedAccount != null &&
            expectedAccount != accountVersion(instanceId)) ||
        (failedContext != null &&
            failedContext != browseSessionContext(instanceId))) {
      throw const PluginExecutionException('账号已变化，请重新加载', code: 'auth_changed');
    }
    // Commit: these authorization/cache mutations have no intervening await.
    if (authenticationFailure) {
      _authenticationFailures.add(instanceId);
    } else {
      _authenticationFailures.remove(instanceId);
    }
    final coverEpoch =
        favoriteCoverEpoch(instanceId) + (revokeFavoriteCovers ? 1 : 0);
    if (revokeFavoriteCovers) _favoriteCoverEpoch[instanceId] = coverEpoch;
    _browseContexts.remove(instanceId);
    _accountEpoch[instanceId] = (_accountEpoch[instanceId] ?? 0) + 1;
    _imageSearch.invalidate(instanceId);
    _imagePreparation.invalidate(instanceId);
    diagnostics.clearInstance(instanceId);
    _contexts.invalidate(instanceId);
    _accountAccessFailures.remove(instanceId);
    if (accessFailure != null) {
      _accountAccessFailures[instanceId] = (
        previous: failedContext!,
        context: browseSessionContext(instanceId),
        error: accessFailure,
      );
    }
    creatorAccessChanges.value = (
      instance: instanceId,
      revoke: revokeFavoriteCovers,
      version: _accountEpoch[instanceId]!,
    );
    _descriptionCoordinator.invalidate(instanceId);
    _execution.invalidateReads(instanceId, completingRead: completingRead);
    bridge.sessionCache.clearInstance(instanceId);
    _auth.forgetIdentity(instanceId);
    _interactions.clearVisibility(instanceId);
    gallery.invalidate(instanceId);
    _mediaCache.invalidate(instanceId);
    if (revokeFavoriteCovers) {
      try {
        if (!await store.preferences.setInt(
          _coverEpochKey(instanceId),
          coverEpoch,
        )) {
          throw StateError('账号媒体访问状态保存失败，请重试');
        }
      } finally {
        await _clearMixedFeedInstance(instanceId);
        await _clearMangaDetailCacheInstance(instanceId);
      }
    }
  }

  @override
  Future<SourceDescription> describe(SourceInstance instance) =>
      descriptionFor(instance.id);
  @override
  Future<SourceDescription> descriptionFor(
    String id, {
    PluginCancellation? cancellation,
  }) => _descriptionCoordinator.descriptionFor(id, cancellation: cancellation);

  @override
  Future<SourceDescription> _describeForTransport(
    String id, {
    required SourcePackage package,
    required _SourceExecutionSnapshot snapshot,
    required VideoPlaybackTrace trace,
    PluginCancellation? cancellation,
  }) => _descriptionCoordinator.descriptionFor(
    id,
    cancellation: cancellation,
    checkedPackage: VideoPlaybackTrace.skipTransportPackageReuse
        ? null
        : (package: package, snapshot: snapshot),
    transportTrace: trace,
  );

  @override
  SourceDescription? _playbackDescription(String id, {required bool consume}) =>
      _descriptionCoordinator.playbackDescription(id, consume: consume);

  /// Returns playback UI capabilities for an admitted detail, if still current.
  /// The returned description does not grant access to media.
  Future<SourceDescription> descriptionForPlayback(
    SourceWork loadedDetail,
    AssetRef ref, {
    PluginCancellation? cancellation,
  }) => _playback.descriptionForPlayback(
    loadedDetail,
    ref,
    cancellation: cancellation,
  );

  @override
  Future<SourcePage> browse(
    SourceInstance instance,
    Map<String, dynamic> request,
  ) async => SourcePage.fromJson(
    instance.id,
    await call(instance.id, 'browse', request),
  );
  @override
  Future<SourcePage> search(
    SourceInstance instance,
    Map<String, dynamic> request,
  ) async => SourcePage.fromJson(
    instance.id,
    await call(instance.id, 'search', request),
  );
  @override
  Future<SourceWork> getWork(
    WorkRef ref, {
    PluginCancellation? cancellation,
  }) async => (await _readWork(ref, cancellation: cancellation)).work;

  /// Reads a detail and its live description in one guarded source operation
  /// when the active package supports it. A null future or result leaves both
  /// reads to the caller. A missing description requires a normal live describe.
  /// A route part can start an optional read, subject to fresh detail admission.
  Future<({SourceWork work, SourceDescription? description})?>?
  getWorkWithPlaybackDescription(
    WorkRef ref, {
    PluginCancellation? cancellation,
    String? initialPlaybackAssetId,
  }) {
    const capability = 'media.playbackDetailDescription';
    final instance = store.find(ref.instanceId);
    if (!packages.hasInstalled(instance.pluginId) &&
        packages.bundled[instance.pluginId]?.manifest.requiredHostCapabilities
                .contains(capability) !=
            true) {
      return null;
    }
    return _readWorkWithPlaybackDescription(
      ref,
      instance,
      capability,
      cancellation,
      initialPlaybackAssetId,
    );
  }

  Future<({SourceWork work, SourceDescription? description})?>
  _readWorkWithPlaybackDescription(
    WorkRef ref,
    SourceInstance instance,
    String capability,
    PluginCancellation? cancellation,
    String? initialPlaybackAssetId,
  ) async {
    final snapshot = _contexts.capture(instance);
    final pending = package(instance.pluginId);
    final source = await (cancellation?.wait(pending) ?? pending);
    cancellation?.check();
    if (!source.manifest.requiredHostCapabilities.contains(capability)) {
      return null;
    }
    if (!_contexts.isCurrent(snapshot)) {
      throw const PluginExecutionException('账号已变化，请重新加载', code: 'auth_changed');
    }
    return _readWork(
      ref,
      cancellation: cancellation,
      descriptionSource: source,
      initialPlaybackAssetId:
          source.manifest.requiredHostCapabilities.contains(
            'media.routePlayback',
          )
          ? initialPlaybackAssetId
          : null,
    );
  }

  Future<({SourceWork work, SourceDescription? description})> _readWork(
    WorkRef ref, {
    PluginCancellation? cancellation,
    SourcePackage? descriptionSource,
    String? initialPlaybackAssetId,
  }) async {
    final trace = VideoPlaybackTrace('detail');
    final instance = store.find(ref.instanceId);
    final before = _contexts.capture(instance);
    final requestedAt = _playback._preparedDashNow;
    final result = await call(ref.instanceId, 'getWork', {
      'id': ref.id,
      if (descriptionSource != null) 'includePlaybackDescription': true,
      if (initialPlaybackAssetId != null)
        'initialPlaybackAssetId': initialPlaybackAssetId,
    }, cancellation: cancellation);
    cancellation?.check();
    final context = _execution.acceptedDetailContext(result);
    final declaration = result.remove('_playbackDescription');
    final routeCatalog = result.remove('_initialPlaybackCatalog');
    final work = SourceWork.fromJson(ref.instanceId, result);
    SourceDescription? description;
    // A successful guarded renewal may advance credentials, never identity or
    // authorization. Do not bless a response after another context took over.
    if (context != null &&
        _contexts.canAdvanceCredentials(before) &&
        work.instanceId == ref.instanceId &&
        work.id == ref.id) {
      _mediaCache.acceptWork(work, context);
      if (_contexts.isCurrent(before)) {
        _playback.acceptDetail(work, context, before);
        if (descriptionSource != null &&
            declaration is Map &&
            context ==
                _contexts.executionContext(ref.instanceId, descriptionSource)) {
          description = await _descriptionCoordinator.acceptDetailDescription(
            instance,
            descriptionSource,
            jsonMap(declaration),
            before,
          );
          cancellation?.check();
          if (!_contexts.isCurrent(before)) {
            throw const PluginExecutionException(
              '账号已变化，请重新加载',
              code: 'auth_changed',
            );
          }
          if (description != null &&
              initialPlaybackAssetId != null &&
              routeCatalog is Map<String, dynamic>) {
            _playback.acceptRouteCatalog(
              work,
              AssetRef(ref, initialPlaybackAssetId),
              descriptionSource,
              routeCatalog,
              requestedAt,
            );
          }
        }
      }
    }
    trace.mark('ready');
    return (work: work, description: description);
  }

  /// Resolve cover summaries only on an explicit media/save intent.
  Future<SourceWork> completeMedia(SourceWork work) async {
    if (work.mediaComplete) return work;
    final before = _contexts.capture(store.find(work.instanceId));
    final full = await getWork(work.ref);
    if (!_contexts.canAdvanceCredentials(before)) {
      throw const PluginExecutionException('账号已变化，请重新加载', code: 'auth_changed');
    }
    if (full.id != work.id ||
        full.instanceId != work.instanceId ||
        !full.mediaComplete ||
        full.assets.isEmpty ||
        full.assets.length < full.pageCount) {
      throw const PluginExecutionException(
        '附件暂不可用，请重试或打开完整作品',
        code: 'content',
      );
    }
    return full;
  }

  @override
  Future<MediaResource> resolveMedia(AssetRef ref) async =>
      _validatedMediaResource(
        await call(ref.work.instanceId, 'resolveMedia', {
          'id': ref.id,
          'assetId': ref.id,
          'workId': ref.work.id,
          'quality': ref.quality,
          if (ref.variantId != null) 'variantId': ref.variantId,
          if (ref.variantId != null) 'purpose': 'download',
        }),
        quality: ref.quality,
      );
  @override
  Future<Map<String, dynamic>> invoke(
    SourceInstance instance,
    String operation,
    Map<String, dynamic> request,
  ) => call(instance.id, operation, request);

  /// Only returns a detached, host-admitted cover. Never trust a card,
  /// a restored snapshot or a caller-provided URL as a media capability.
  SourceWork? acceptedCard(SourceWork work) =>
      cachedDescription(work.instanceId)?.reuseImagePreviews == true
      ? _mediaCache._cards.lookup(work)
      : null;

  Future<File> viewerImage(
    SourceWork work,
    AssetRef ref,
    CancelToken token,
  ) async {
    if (cachedDescription(work.instanceId)?.reuseImagePreviews != true ||
        ref.variantId != null ||
        !const {'medium', 'large', 'original'}.contains(ref.quality)) {
      return media(ref, cancellation: token);
    }
    final local = await _readOfflineLocalMedia(ref);
    if (local != null) return local;
    return _mediaCache.media(
      ref,
      acceptedWork: _mediaCache.viewerDetail(work),
      cancellation: token,
      viewer: true,
    );
  }

  /// Read media belonging to an accepted live detail or list cover.
  Future<File> mediaForWork(
    SourceWork work,
    AssetRef ref, {
    CancelToken? cancellation,
    bool fresh = false,
  }) async {
    try {
      // SourceArtwork only creates a thumbnail token for low-res cards.
      // Keep the local-first behavior of media() at every cover quality.
      if (!fresh &&
          work is _PreviewCover &&
          _mediaCache.hasAcceptedWork(work)) {
        final local = await _readOfflineLocalMedia(ref);
        if (local != null) return local;
      }
      return await (_mediaCache.hasAcceptedWork(work)
          ? _mediaCache.media(
              ref,
              acceptedWork: work,
              cancellation: cancellation,
              fresh: fresh,
            )
          : media(ref, cancellation: cancellation, fresh: fresh));
    } catch (_) {
      // Each consumer loses its own receipt, including failures while joining
      // an existing read or checking a cached file. Preserve the original error.
      _mediaCache.forgetAcceptedWork(work);
      rethrow;
    }
  }

  /// Exact-quality host input; transport, grants and cache remain shared with mediaForWork.
  Future<File> mediaForWorkSession(
    SourceWork work,
    AssetRef ref, {
    required CancelToken cancellation,
    Set<String>? allowedKinds,
    void Function(int, int)? onProgress,
    void Function(String?)? onMimeType,
  }) async {
    try {
      return await _mediaCache.media(
        ref,
        acceptedWork: _mediaCache.hasAcceptedWork(work) ? work : null,
        cancellation: cancellation,
        exactQuality: true,
        allowedKinds: allowedKinds,
        onMimeType: onMimeType,
        onProgress: onProgress,
      );
    } catch (_) {
      _mediaCache.forgetAcceptedWork(work);
      rethrow;
    }
  }

  Future<File> media(
    AssetRef ref, {
    Map<String, dynamic>? hint,
    CancelToken? cancellation,
    void Function(int, int)? onProgress,
    bool fresh = false,
    String? expectedMimeType,
  }) async {
    if (!fresh) {
      final offline = await _readOfflineLocalMedia(ref);
      if (offline != null) return offline;
    }
    return _mediaCache.media(
      ref,
      hint: hint,
      cancellation: cancellation,
      onProgress: onProgress,
      fresh: fresh,
      expectedMimeType: expectedMimeType,
    );
  }

  Future<File?> _readOfflineLocalMedia(AssetRef ref) async {
    final db = store.database;
    if (db == null) return null;
    final binding = db.readLocalMediaForAsset(
      ref.work,
      ref.id,
      variantId: ref.variantId,
    );
    if (binding == null ||
        !binding.isAvailable ||
        binding.mediaKind == 'video') {
      return null;
    }
    final staged = await const SavedDownloadFiles().stageForInAppViewer(
      binding.localUri,
    );
    if (staged == null) {
      return null;
    }
    final file = File(staged.path);
    if (await file.exists()) {
      return file;
    }
    await const SavedDownloadFiles().releaseStaged(staged.token);
    return null;
  }

  /// Keeps the normal archive cache and permission checks while allowing a
  /// verified startup prefix for a network animation with exact HTTP identity.
  Future<File> readAnimationArchive(
    AssetRef ref, {
    required Map<String, dynamic> hint,
    required CancelToken cancellation,
    required AnimationPreroll preroll,
  }) => _mediaCache.media(
    ref,
    hint: hint,
    cancellation: cancellation,
    preroll: preroll,
  );
}

/// Headless reads use only previously activated packages and never migrate
/// preferences, initialize accounts, refresh mappings or change trust.
Future<SourceRegistry> openCreatorRegistry(
  SharedPreferences prefs,
  FlutterSecureStorage secure, {
  required String Function() locale,
  required bool Function() saver,
  required bool background,
}) async {
  final store = SourceStore(
    prefs,
    SourceSecrets(
      allowScopeCreation: !background,
      storedKeys: () async => (await secure.readAll()).keys,
      read: (key) => secure.read(key: key),
      write: (key, value) => secure.write(key: key, value: value),
      delete: (key) => secure.delete(key: key),
    ),
  );
  final bundledIndex = await PluginRepositoryIndex.verify(
    jsonMap(
      jsonDecode(
        await rootBundle.loadString('assets/source_plugins/index.json'),
      ),
    ),
  );
  DistributionPolicy.verifyBase(
    bundledIndex.publisher,
    bundledIndex.publicKey,
    bundledIndex.plugins.map((p) => p['id']),
  );
  final bundled = <String, SourcePackage>{};
  final bundledBytes = <String, List<int>>{};
  for (final item in bundledIndex.plugins) {
    final id = item['id'] as String;
    final data = await rootBundle.load('assets/source_plugins/${item['url']}');
    final bytes = data.buffer.asUint8List(
      data.offsetInBytes,
      data.lengthInBytes,
    );
    if (sha256.convert(bytes).toString() != item['sha256']) {
      throw const FormatException('内置插件摘要错误');
    }
    final decoded = SourcePackage.decode(bytes);
    if (decoded.manifest.publisher != bundledIndex.publisher ||
        decoded.manifest.id != id ||
        decoded.manifest.version != item['version']) {
      throw const FormatException('内置插件身份错误');
    }
    bundled[id] = decoded;
    bundledBytes[id] = bytes;
  }
  final support = await getApplicationSupportDirectory();
  final rollbackIndex = await PluginRepositoryIndex.verify(
    jsonMap(
      jsonDecode(
        await rootBundle.loadString(
          'assets/source_plugins/rollback-index.json',
        ),
      ),
    ),
  );
  DistributionPolicy.verifyBase(
    rollbackIndex.publisher,
    rollbackIndex.publicKey,
    rollbackIndex.plugins.map((p) => p['id']),
  );
  if (rollbackIndex.publisher != bundledIndex.publisher ||
      !listEquals(rollbackIndex.publicKey, bundledIndex.publicKey)) {
    throw const FormatException('兼容回退索引发布者不匹配');
  }
  final rollbackBundles = <String, SignedPluginPackage>{};
  for (final item in rollbackIndex.plugins) {
    final data = await rootBundle.load('assets/source_plugins/${item['url']}');
    final bytes = data.buffer.asUint8List(
      data.offsetInBytes,
      data.lengthInBytes,
    );
    if (sha256.convert(bytes).toString() != item['sha256']) {
      throw const FormatException('兼容回退插件摘要错误');
    }
    rollbackBundles[item['id'] as String] = SignedPluginPackage(
      bytes,
      base64Decode(item['signature'] as String),
      rollbackIndex.publicKey,
    );
  }
  final packages = PluginPackages(
    Directory('${support.path}/source-plugins'),
    prefs,
    bundled: bundled,
    rollbackBundles: rollbackBundles,
    validate: validateSourcePackage,
  );
  if (!background) {
    await store.migrate(bundledIds: bundled.keys.toSet());
    await packages.trust(bundledIndex.publisher, bundledIndex.publicKey);
    for (final item in bundledIndex.plugins) {
      final id = item['id'] as String;
      final bytes = bundledBytes[id]!;
      if (sha256.convert(bytes).toString() != item['sha256']) {
        throw const FormatException('内置插件摘要错误');
      }
      await packages.seedBundled(
        SignedPluginPackage(
          bytes,
          base64Decode(item['signature'] as String),
          bundledIndex.publicKey,
        ),
      );
    }
  }
  final platform = PlatformSourceBridge(store);
  final registry = SourceRegistry(
    store,
    packages,
    SourceHostBridge(store, platformCall: platform.call),
    platform,
    uiLocale: locale,
    dataSaver: saver,
    useHostPersistence: !background,
    backgroundReader: background,
  );
  if (!background) await registry.gallery.migrateCardSlots();
  return registry;
}

final sourceRegistryProvider = FutureProvider<SourceRegistry>((ref) async {
  final prefs = ref.watch(sharedPreferencesProvider);
  final secure = ref.watch(secureStorageProvider);
  await CreatorUpdateChannel.join();
  if (!ref.mounted) throw StateError('Registry disposed');
  final registry = await openCreatorRegistry(
    prefs,
    secure,
    locale: () => uiLocaleCode(ref.read(effectiveLocaleProvider)),
    saver: () => ref.read(localPreferencesProvider).dataSaver,
    background: false,
  );
  final packages = registry.packages;
  final store = registry.store;
  for (final id in packages.pluginIds) {
    final active = await packages.active(id);
    if (active != null) {
      registry.messageCatalogs[id] = active.manifest.localization;
    }
  }
  ref.onDispose(registry.disposeCache);
  ref.onDispose(registry.appearance.dispose);
  final activationSub = packages.activationChanges.listen((_) {
    unawaited(registry.appearance.prepareAll(store.instances, packages));
  });
  ref.onDispose(activationSub.cancel);
  unawaited(registry.appearance.prepareAll(store.instances, packages));
  ref.listen(
    localPreferencesProvider.select((value) => value.dataSaver),
    (_, __) => registry.browsingPolicy.value++,
  );
  ref.onDispose(registry.browsingPolicy.dispose);
  ref.onDispose(() => unawaited(registry.closePlayback()));
  unawaited(registry.hostDatabase.then<void>((_) {}).catchError((Object _) {}));
  return registry;
});

/// Validates structural package admission invariants on top of role checks
/// without altering runtime tolerance for already-installed legacy packages.
void validateSourcePackageAdmission(
  SourcePluginRole role,
  SourceDescription description, {
  Map<String, dynamic>? rawDescription,
}) {
  if (description.capabilities.operations.isEmpty) {
    throw const FormatException('插件缺少能力说明');
  }
  if (role == SourcePluginRole.imageSearch) {
    return;
  }
  final declaredEntryIds = <String>{
    for (final entry in description.capabilities.entries)
      if (entry['enabled'] != false &&
          entry['id'] is String &&
          (entry['id'] as String).trim().isNotEmpty)
        (entry['id'] as String).trim(),
  };
  // Inspect raw navigation JSON when provided because SourceNavigation.fromJson
  // silently strips unknown entry references for runtime backward compatibility.
  final rawNav = rawDescription?['navigation'];
  final rawDestinations = rawNav is Map ? rawNav['destinations'] : null;
  if (rawDestinations is List) {
    for (final rawDest in rawDestinations) {
      if (rawDest is! Map || rawDest['enabled'] == false) continue;
      final kind = rawDest['kind']?.toString() ?? 'browse';
      final rawEntries = rawDest['entries'];
      if (kind != 'browse' || rawEntries is! List || rawEntries.isEmpty) {
        continue;
      }
      final hasValidEntry = rawEntries.any(
        (id) => id is String && declaredEntryIds.contains(id.trim()),
      );
      if (!hasValidEntry) {
        throw const FormatException('插件导航引用了不存在的入口');
      }
    }
  } else {
    for (final destination in description.navigation.destinations) {
      if (destination.kind != 'browse' || destination.entries.isEmpty) continue;
      final hasValidEntry = destination.entries.any(
        (id) => declaredEntryIds.contains(id.trim()),
      );
      if (!hasValidEntry) {
        throw const FormatException('插件导航引用了不存在的入口');
      }
    }
  }
  if (description.presentation.data.containsKey('surfaces')) {
    final rawSurfaces = description.presentation.data['surfaces'];
    if (rawSurfaces != null) {
      if (rawSurfaces is! Map) {
        throw const FormatException('插件声明式页面映射无效');
      }
      for (final value in rawSurfaces.values) {
        if (value == null) continue;
        if (value is! String || value.trim().isEmpty) {
          throw const FormatException('插件声明式页面映射无效');
        }
      }
    }
  }
}

/// Load the package using offline metadata before any activation pointer moves.
Future<void> validateSourcePackage(SourcePackage package) async {
  final result = await const PluginRuntime().execute(
    runtime: package.runtime,
    source: package.source,
    request: {
      'operation': 'describe',
      'config': {},
      'parameters': {},
      'validateOnly': true,
    },
    host: (operation, arguments) async => {},
  );
  final raw = jsonMap(result);
  final description = SourceDescription.fromJson(raw);
  SourceInstanceDirectory.validateDescription(
    package.manifest.role,
    description,
    manifest: package.manifest,
  );
  validateSourcePackageAdmission(
    package.manifest.role,
    description,
    rawDescription: raw,
  );
}

/// Provider selection is host-only. Each screen validates its own search
/// target and saved filters before handing the request to the same adapter.
extension KeywordSearch on SourceRegistry {
  Future<Map<String, dynamic>> searchKeywords(
    String id,
    Map<String, dynamic> parameters,
    PluginCancellation cancellation,
  ) {
    cancellation.check();
    final request = {...parameters, 'inputMode': 'keyword'}
      ..remove('searchObject');
    return call(id, 'search', request, cancellation: cancellation);
  }
}
