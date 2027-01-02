import 'package:wowgallery/plugins/source_media_policy.dart';
import 'package:wowgallery/plugins/source_operation_policy.dart';
import 'settings_metadata.dart';
import '../media_editor/editor_source_policy.dart';
import '../media_editor/source_image_editor_screen.dart';
import 'gallery_preview_origin.dart';
import 'gallery_video.dart' show GalleryVideoHandoff, galleryVideoAvailable;
import 'gallery_viewer.dart';
import 'primary_navigation.dart';
import 'source_bottom_bar_resolver.dart';
import 'source_switcher.dart';
import 'work_selection_overlay.dart';
import 'gallery_post_card.dart';
import 'gallery_repost_context.dart';
import 'gallery_series_sheet.dart';
import 'cancellable_source_image.dart';
import 'creator_route_preview.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:collection/collection.dart' show DeepCollectionEquality;
import '../../plugins/plugin_runtime.dart' show PluginExecutionException;
import 'source_local_scope.dart';
import '../../shared/widgets/gallery_card_color.dart';
import '../../shared/widgets/gallery_card_view.dart';
import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../core/host_cache.dart';
import '../../core/error_message.dart';
import 'seen_work_actions.dart';
import 'dart:io';
import 'dart:async';
import 'package:share_plus/share_plus.dart';
import '../../shared/widgets/wow_components.dart';
import '../../shared/widgets/wow_containers.dart';
import '../../shared/widgets/wow_navigation_bar.dart';
import '../../plugins/source_downloads.dart';
import '../../plugins/gallery_preferences.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../plugins/source_bottom_bar_policy.dart';
import '../../plugins/source_registry.dart';
import '../../plugins/work_cover.dart';
import '../../plugins/source_read_queue.dart';
import 'source_branding.dart';
import 'gallery_card_fields.dart';
import 'gallery_image_dimensions.dart';
import 'gallery_sequence.dart';
import 'gallery_detail_preview.dart';
import 'work_multipage_prefetcher.dart';
import 'video_player_controls.dart' show videoTime;
import 'local_favorites_screen.dart';
import 'gallery_actions.dart';
import 'action_surface_resolver.dart';
import 'gallery_interactions.dart';
import 'gallery_comments.dart';
import 'creator_library_actions.dart';
import 'host_library_actions.dart';
import 'external_entity_actions.dart';
import '../../library/external_entity.dart';
import '../../library/library_providers.dart' show creatorLibraryProvider;
import '../../library/library_activity.dart';
import 'host_action_theme.dart';
import '../../shared/widgets/wow_toast.dart';

String sourcePath(String id) => '/sources/${Uri.encodeComponent(id)}';
String workPath(WorkRef ref) =>
    '${sourcePath(ref.instanceId)}/works/${Uri.encodeComponent(ref.id)}';
String sourceSearchPath(String instance, Map<String, dynamic> parameters) =>
    Uri(
      path: '${sourcePath(instance)}/search',
      queryParameters: parameters.isEmpty
          ? null
          : {
              for (final entry in parameters.entries)
                if (entry.value != null) entry.key: '${entry.value}',
            },
    ).toString();

String browsePath(
  String instance,
  String operation,
  Map<String, dynamic> parameters,
) => operation == 'search'
    ? sourceSearchPath(instance, parameters)
    : Uri(
        path:
            '${sourcePath(instance)}/browse/${Uri.encodeComponent(operation)}',
        queryParameters: {
          for (final entry in parameters.entries)
            if (entry.value != null) entry.key: '${entry.value}',
        },
      ).toString();
String creatorPath(String instance, String id) =>
    '${sourcePath(instance)}/creators/${Uri.encodeComponent(id)}';
String sourceError(Object error) => renderError(error);

String sourcePlainText(String value) => value
    .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
    .replaceAll(RegExp('<[^>]*>'), ' ')
    .replaceAllMapped(
      RegExp(r'&(#x[0-9a-fA-F]+|#[0-9]+|amp|quot|apos|lt|gt|nbsp);'),
      (match) {
        final entity = match[1]!;
        if (entity.startsWith('#')) {
          final code = entity.startsWith('#x')
              ? int.tryParse(entity.substring(2), radix: 16)
              : int.tryParse(entity.substring(1));
          return code != null &&
                  code > 0 &&
                  code <= 0x10ffff &&
                  !(code >= 0xd800 && code <= 0xdfff)
              ? String.fromCharCode(code)
              : match[0]!;
        }
        return {
          'amp': '&',
          'quot': '"',
          'apos': "'",
          'lt': '<',
          'gt': '>',
          'nbsp': ' ',
        }[entity]!;
      },
    );

final sourceDescriptionProvider = FutureProvider.autoDispose
    .family<SourceDescription, String>((ref, id) async {
      final registry = await ref.watch(sourceRegistryProvider.future);
      return registry.describe(registry.store.find(id));
    });

class SourceScaffold extends ConsumerWidget {
  const SourceScaffold({
    required this.title,
    this.titleWidget,
    required this.body,
    this.index = 0,
    this.actions,
    this.floatingActionButton,
    this.instanceId,
    this.description,
    this.resolveDescription = true,
    this.destination,
    this.section,
    this.onSectionSelected,
    this.onDestinationSelected,
    this.appBarBottom,
    this.showNavigation = true,
    this.showBack = false,
    this.immersive = false,
    this.immersiveTrailing,
    this.immersiveBottomLeft,
    this.immersiveBottomRight,
    this.immersiveBackVisible,
    super.key,
  });
  final String? title;

  /// An interactive title can also occupy the otherwise empty primary bar.
  final Widget? titleWidget;
  final Widget body;
  final Widget? immersiveTrailing, immersiveBottomLeft, immersiveBottomRight;
  final PreferredSizeWidget? appBarBottom;
  final bool showNavigation, showBack, immersive;
  final ValueListenable<bool>? immersiveBackVisible;
  final int index;
  final List<Widget>? actions;
  final Widget? floatingActionButton;
  final String? instanceId, destination, section;
  final ValueChanged<String>? onSectionSelected;
  final SourceDescription? description;
  final bool resolveDescription;
  final ValueChanged<SourceDestination>? onDestinationSelected;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    HostStrings.bind(context);
    final localScope = SourceLocalScope.maybeOf(context);
    final primary = PrimaryPageScope.maybeOf(context);
    final id = instanceId ?? localScope?.instanceId;
    final spec =
        description ??
        (id == null || !resolveDescription
            ? null
            : ref.watch(sourceDescriptionProvider(id)).asData?.value);
    final tabs = spec?.navigation.destinations ?? <SourceDestination>[];
    if (spec != null && primary?.selected == true) {
      primary?.onDescription?.call(spec);
    }
    void select(SourceDestination tab) {
      if (onDestinationSelected != null) {
        onDestinationSelected!(tab);
        return;
      }
      if (tab.kind == 'history') {
        context.push('${sourcePath(id!)}/history');
      } else if (tab.kind == 'settings') {
        context.go('${sourcePath(id!)}/settings');
      } else {
        context.go(
          Uri(
            path: sourcePath(id!),
            queryParameters: {'destination': tab.id},
          ).toString(),
        );
      }
    }

    final List<WowNavItem> navItems;
    final int navIndex;
    final ValueChanged<int> onNavSelected;
    var needsSettingsAppBarFallback = false;
    if (id == null) {
      navItems = [
        WowNavItem(icon: hostPrimaryIcon(0), label: ht('hHostHome')),
        WowNavItem(icon: hostPrimaryIcon(1), label: ht('hLibrary491')),
        WowNavItem(icon: hostPrimaryIcon(2), label: ht('hCreator124')),
        WowNavItem(icon: hostPrimaryIcon(3), label: ht('hDownload526')),
        WowNavItem(icon: hostPrimaryIcon(4), label: ht('hSettings433')),
      ];
      navIndex = index;
      onNavSelected = (value) => context.go(
        ['/', '/library', '/creator-library', '/downloads', '/settings'][value],
      );
    } else {
      final registry = ref.watch(sourceRegistryProvider).asData?.value;
      final barConfig =
          registry?.bottomBars.configFor(id) ?? const SourceBottomBarConfig();
      final resolvedBar = SourceBottomBarResolver.resolve(spec, barConfig);
      final resolvedTabs = resolvedBar.tabs;
      needsSettingsAppBarFallback =
          resolvedBar.needsAppBarSettingsShortcut &&
          section != 'settings' &&
          !showBack;
      final activeSection = localScope != null
          ? 'local'
          : section ??
                (destination == 'settings' ||
                        tabs
                                .where((d) => d.id == destination)
                                .firstOrNull
                                ?.kind ==
                            'settings'
                    ? 'settings'
                    : tabs
                              .where((d) => d.id == destination)
                              .firstOrNull
                              ?.section ??
                          'browse');
      final activeId = SourceBottomBarResolver.matchSelectedTabId(
        tabs: resolvedTabs,
        description: spec,
        explicitSection: activeSection,
        parameters: {if (destination != null) 'destination': destination!},
      );
      navItems = resolvedBar.showBottomBar
          ? [
              for (final t in resolvedTabs)
                WowNavItem(icon: t.icon, label: t.label),
            ]
          : const [];
      navIndex = resolvedTabs
          .indexWhere((t) => t.id == activeId)
          .clamp(0, resolvedTabs.isEmpty ? 0 : resolvedTabs.length - 1);
      onNavSelected = (value) {
        if (value < 0 || value >= resolvedTabs.length) return;
        final target = resolvedTabs[value];
        if (target.id == activeId && onSectionSelected == null) return;
        if (onSectionSelected != null &&
            target.slot.kind == SourceBottomBarSlotKind.section &&
            target.section != null) {
          onSectionSelected!(target.section!);
        } else if (target.isSettings) {
          final settings = tabs.where((d) => d.kind == 'settings').firstOrNull;
          if (settings != null) {
            select(settings);
          } else {
            context.go('${sourcePath(id)}/settings');
          }
        } else if (target.isLocal) {
          context.go('${sourcePath(id)}/local');
        } else {
          context.go(
            Uri(
              path: sourcePath(id),
              queryParameters: {
                'tab': target.id,
                if (target.slot.kind == SourceBottomBarSlotKind.destination &&
                    target.destinationId != null)
                  'destination': target.destinationId!
                else if (target.slot.kind == SourceBottomBarSlotKind.entry &&
                    target.entryId != null)
                  'entry': target.entryId!
                else if (target.section != null)
                  'section': target.section!,
              },
            ).toString(),
          );
        }
      };
    }
    final showStandaloneNav = !immersive && showNavigation && primary == null;
    final floatingNav =
        showStandaloneNav &&
        WowNavigationBar.isFloatingEnabled(
          ref,
          fallback: spec?.presentation.chrome.floatingNav ?? true,
        );
    final showRouteBack =
        showBack ||
        (primary == null &&
            (!showNavigation || id == null) &&
            ModalRoute.of(context)?.canPop == true);
    PreferredSizeWidget rootHeader(PreferredSizeWidget header) =>
        primary == null
        ? header
        : PreferredSize(
            preferredSize: header.preferredSize,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onHorizontalDragUpdate: (_) {},
              child: header,
            ),
          );
    final floatingBack =
        immersive &&
        primary == null &&
        (showBack || ModalRoute.canPopOf(context) == true);
    final contentBody = SafeArea(
      bottom: primary == null && !floatingNav,
      child: !immersive
          ? body
          : Stack(
              fit: StackFit.expand,
              children: [
                body,
                if (floatingBack)
                  Positioned(
                    left: 12,
                    top: 8,
                    child: _FloatingBack(visible: immersiveBackVisible),
                  ),
                if (immersiveBottomLeft != null && immersiveBottomRight != null)
                  Positioned(
                    left: 12,
                    right: 12,
                    bottom: 12,
                    child: LayoutBuilder(
                      builder: (context, constraints) => SizedBox(
                        width: constraints.maxWidth,
                        child: Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          runAlignment: WrapAlignment.end,
                          crossAxisAlignment: WrapCrossAlignment.end,
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            immersiveBottomLeft!,
                            immersiveBottomRight!,
                          ],
                        ),
                      ),
                    ),
                  )
                else ...[
                  if (immersiveBottomLeft != null)
                    Positioned(
                      left: 12,
                      bottom: 12,
                      child: immersiveBottomLeft!,
                    ),
                  if (immersiveBottomRight != null)
                    Positioned(
                      right: 12,
                      bottom: 12,
                      child: immersiveBottomRight!,
                    ),
                ],
                if (immersiveTrailing != null)
                  Positioned(top: 8, right: 12, child: immersiveTrailing!),
              ],
            ),
    );
    final localTabs = localScope?.tabs();
    final scaffold = AnnotatedRegion<SystemUiOverlayStyle>(
      value: wowSystemOverlayStyle(context),
      child: WowNavigationScaffold(
        appBar: immersive
            ? null
            : rootHeader(
                AppBar(
                  toolbarHeight:
                      spec?.presentation.chrome.headerStyle == 'compact'
                      ? 48
                      : kToolbarHeight,
                  automaticallyImplyLeading: false,
                  leadingWidth: showRouteBack ? 56 : 0,
                  leading: showRouteBack ? const BackButton() : null,
                  titleSpacing: showRouteBack ? 4 : 16,
                  title:
                      titleWidget ??
                      (title == null || (primary != null && !showRouteBack)
                          ? null
                          : Text(
                              title!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            )),
                  bottom: localTabs == null
                      ? appBarBottom
                      : PreferredSize(
                          preferredSize: Size.fromHeight(
                            localTabs.preferredSize.height +
                                (appBarBottom?.preferredSize.height ?? 0),
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              localTabs,
                              if (appBarBottom != null) appBarBottom!,
                            ],
                          ),
                        ),
                  actions: [
                    ...?actions,
                    if (needsSettingsAppBarFallback && id != null)
                      IconButton(
                        key: const ValueKey('source-appbar-settings-fallback'),
                        tooltip: ht('hSettings433'),
                        icon: const Icon(Icons.settings_outlined),
                        onPressed: () =>
                            context.go('${sourcePath(id)}/settings'),
                      ),
                  ],
                ),
              ),
        body: contentBody,
        floatingActionButton: floatingActionButton,
        items: showStandaloneNav ? navItems : const [],
        selectedIndex: navIndex,
        onDestinationSelected: onNavSelected,
        floating: floatingNav,
        hideOnScroll:
            section != 'settings' &&
            (id == null
                ? navIndex != 4
                : sourcePrimarySections[navIndex] != 'settings'),
        scrollScope: (id, navIndex),
      ),
    );
    return primary == null
        ? SourceSwitchOverlay(instanceId: id, child: scaffold)
        : scaffold;
  }
}

class _FloatingBack extends StatelessWidget {
  const _FloatingBack({this.visible});

  final ValueListenable<bool>? visible;

  @override
  Widget build(BuildContext context) {
    final button = RepaintBoundary(
      key: const ValueKey('detail-floating-back'),
      child: WowGlassSurface(
        borderRadius: BorderRadius.circular(WowDesignTokens.pillRadius),
        child: const Material(
          type: MaterialType.transparency,
          child: SizedBox.square(
            dimension: kMinInteractiveDimension,
            child: BackButton(),
          ),
        ),
      ),
    );
    final controls = visible;
    if (controls == null || MediaQuery.accessibleNavigationOf(context)) {
      return button;
    }
    return ValueListenableBuilder<bool>(
      valueListenable: controls,
      child: button,
      builder: (context, show, child) => IgnorePointer(
        ignoring: !show,
        child: ExcludeFocus(
          excluding: !show,
          child: AnimatedOpacity(
            opacity: show ? 1 : 0,
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : WowDesignTokens.fastMotion,
            child: child,
          ),
        ),
      ),
    );
  }
}

IconData sourceNavigationIcon(String value) => switch (value) {
  'home' => Icons.home_outlined,
  'discover' => Icons.explore_outlined,
  'following' => Icons.people_outline,
  'people' => Icons.people_outline,
  'updates' => Icons.dynamic_feed_outlined,
  'favorites' => Icons.favorite_border,
  'creators' => Icons.person_outline,
  'subscriptions' => Icons.bookmarks_outlined,
  'activity' => Icons.notifications_outlined,
  'folder' => Icons.folder_outlined,
  'albums' => Icons.photo_album_outlined,
  'settings' => Icons.settings_outlined,
  'qrcode' => Icons.qr_code_scanner,
  'web' => Icons.language,
  'key' => Icons.key_outlined,
  'login' => Icons.login,
  _ => Icons.photo_library_outlined,
};

class SourceFailure extends StatelessWidget {
  const SourceFailure(
    this.error, {
    this.retry,
    this.settings,
    this.original,
    super.key,
  });
  final Object error;
  final VoidCallback? retry, settings, original;
  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline, size: 40),
            const SizedBox(height: 16),
            Text(sourceError(error), textAlign: TextAlign.center),
            const SizedBox(height: 16),
            Wrap(
              spacing: 12,
              children: [
                if (retry != null)
                  FilledButton(onPressed: retry, child: Text(ht('hRetry659'))),
                if (settings != null)
                  OutlinedButton(
                    onPressed: settings,
                    child: Text(ht('hSourceSettings310')),
                  ),
                if (original != null)
                  TextButton(
                    onPressed: original,
                    child: Text(ht('hViewOnOriginalSite377')),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class GalleryUnsupportedMedia extends StatelessWidget {
  const GalleryUnsupportedMedia(
    this.registry,
    this.work,
    this.asset, {
    this.compact = false,
    this.showBadges = true,
    this.onNaturalSize,
    this.onFileReady,
    super.key,
  });
  final SourceRegistry registry;
  final SourceWork work;
  final Map<String, dynamic> asset;
  final bool compact;
  final bool showBadges;
  final ValueChanged<Size>? onNaturalSize;
  final ValueChanged<File>? onFileReady;
  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final asset = registry.presentUi(work.instanceId, this.asset);
    final hint = sourceThumbnailHint(asset);
    final media = SourceMediaItem.fromJson(asset);
    if (compact) {
      final recoverVideo =
          media.kind == SourceMediaKind.video &&
          context
                  .getInheritedWidgetOfExactType<ThumbnailRecoveryScope>()
                  ?.lookup !=
              null;
      return Stack(
        fit: StackFit.expand,
        children: [
          if (hint != null || recoverVideo)
            SourceImage(
              registry: registry,
              ref: AssetRef(work.ref, '${asset['id']}', quality: 'thumbnail'),
              asset: {if (hint != null) 'thumbnailResource': hint},
              coverOnly: true,
              retainFrameOnResize: true,
              loadingPlaceholder: const SizedBox.expand(),
              onNaturalSize: onNaturalSize,
              onFileReady: onFileReady,
              fit: BoxFit.cover,
            )
          else
            const Center(child: Icon(Icons.image_not_supported_outlined)),
          if (showBadges && media.kind != SourceMediaKind.video)
            Positioned(
              bottom: 4,
              right: 4,
              child: SourceMediaBadge(work.instanceId, hostLabel(media.label)),
            ),
          if (showBadges && (media.durationMs ?? 0) > 0)
            Positioned(
              bottom: 4,
              right: media.kind == SourceMediaKind.video ? 4 : null,
              left: media.kind == SourceMediaKind.video ? null : 4,
              child: SourceMediaBadge(
                work.instanceId,
                videoTime(Duration(milliseconds: media.durationMs!.toInt())),
              ),
            ),
        ],
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (hint != null)
            SizedBox(
              height: 220,
              child: SourceImage(
                registry: registry,
                ref: AssetRef(work.ref, '${asset['id']}', quality: 'thumbnail'),
                asset: {'thumbnailResource': hint},
              ),
            ),
          const Icon(Icons.play_disabled_outlined),
          Text(
            media.playbackUnavailableReason ??
                ht('hPlaybackUnavailable7', [hostLabel(media.label)]),
          ),
          if (work.pageUrl != null)
            TextButton.icon(
              onPressed: () => launchUrl(
                Uri.parse(work.pageUrl!),
                mode: LaunchMode.externalApplication,
              ),
              icon: const Icon(Icons.open_in_new),
              label: Text(ht('hViewOnOriginalSite377')),
            ),
        ],
      ),
    );
  }
}

enum SourceImageFailurePhase { read, decode }

class SourceImageFailure implements Exception {
  const SourceImageFailure(this.phase, this.cause);
  final SourceImageFailurePhase phase;
  final Object cause;
}

/// Scoped to the nearest mixed gallery. Carries identity only, never a media
/// address. A cached page owner may supply its missing live resource once.
class ThumbnailRecoveryScope extends InheritedWidget {
  const ThumbnailRecoveryScope({
    required this.pending,
    required this.request,
    this.lookup,
    required super.child,
    super.key,
  });
  final bool Function(WorkRef) pending;
  final ValueChanged<WorkRef> request;

  /// Optional bounded, permission-checked lookup for a restored live head.
  final Future<Map<String, dynamic>?> Function(AssetRef, CancelToken)? lookup;

  // The same controller survives while its stream state changes.
  @override
  bool updateShouldNotify(ThumbnailRecoveryScope oldWidget) => true;
}

class SourceImage extends StatefulWidget {
  const SourceImage({
    required this.registry,
    required this.ref,
    this.asset,
    this.acceptedWork,
    this.cancellation,
    this.fit = BoxFit.contain,
    this.failure,
    this.failureBuilder,
    this.onImageResult,
    this.onFileReady,
    this.naturalSize = false,
    this.onNaturalSize,
    this.fallbackThumbnailHint,
    this.fallbackAspectRatio,
    this.cacheWidth,
    this.cacheHeight,
    this.retainFrameOnResize = false,
    this.coverOnly = false,
    this.fadeSlowThumbnail = true,
    this.firstFrameOnly = false,
    this.loadingPlaceholder,
    this.retainedThumbnail,
    super.key,
  });
  final SourceRegistry registry;
  final AssetRef ref;
  final Map<String, dynamic>? asset;
  final SourceWork? acceptedWork;
  final CancelToken? cancellation;
  final BoxFit fit;
  final Widget? failure;
  final Widget Function(Object error)? failureBuilder;
  final ValueChanged<Object?>? onImageResult;
  final ValueChanged<File>? onFileReady;
  final Widget? loadingPlaceholder;

  /// Already decoded pixels of this thumbnail, owned by the active route.
  /// Resolve the resource as usual so access failures still revoke the preview.
  /// A successful read does not replace these pixels with a different rendition.
  final Widget? retainedThumbnail;

  /// A handoff already has visible pixels. Starting a reveal at zero opacity
  /// after removing them would expose the background for another frame.
  final bool fadeSlowThumbnail;
  final bool naturalSize;

  /// Reports header dimensions from the displayed file, independent of layout.
  final ValueChanged<Size>? onNaturalSize;

  /// Used when the asset has no direct thumbnail resource. The registry
  /// validates this hint just as it does a resource declared on the asset.
  final Map<String, dynamic>? fallbackThumbnailHint;
  final double? fallbackAspectRatio;
  final int? cacheWidth, cacheHeight;
  final bool retainFrameOnResize;
  final bool coverOnly;
  final bool firstFrameOnly;
  @override
  State<SourceImage> createState() => _SourceImageState();
}

class _SourceImageState extends State<SourceImage> {
  CacheLease? _lease;
  ThumbnailReadToken? _cardRead;
  bool _live = true;
  bool _inView = true;
  bool _paused = false;
  bool get _card =>
      widget.retainFrameOnResize &&
      widget.ref.quality == 'thumbnail' &&
      widget.cancellation == null;
  @override
  void dispose() {
    _cardRead?.cancel();
    _lease?.release();
    super.dispose();
  }

  Future<File>? _file;
  File? _syncFile;
  File? _resolvedFile;
  bool _slowThumbnail = false;
  Size? _size;
  int _generation = 0;
  bool _reportedResult = false;
  Object? _lastResult;
  bool _retryableFailure = false;
  Map<String, dynamic>? _usedHint;
  bool _canRetry(Object? error) =>
      error != null &&
      !(error is PluginExecutionException &&
          const {
            'auth',
            'forbidden',
            'permission',
            'auth_changed',
            'cancelled',
            'rate_limit',
          }.contains(error.code));
  bool _hasFreshHint() {
    if (widget.ref.quality != 'thumbnail' ||
        widget.cancellation?.isCancelled == true) {
      return false;
    }
    final next = _thumbnailHint();
    return next != null &&
        !const DeepCollectionEquality().equals(_usedHint, next);
  }

  void _reportResult(Object? error) {
    _retryableFailure = _canRetry(
      error is SourceImageFailure ? error.cause : error,
    );
    final previous = _lastResult;
    final same =
        identical(previous, error) ||
        (previous is SourceImageFailure &&
            error is SourceImageFailure &&
            previous.phase == error.phase &&
            identical(previous.cause, error.cause));
    final missing =
        _retryableFailure &&
        widget.ref.quality == 'thumbnail' &&
        _usedHint == null &&
        error is SourceImageFailure &&
        error.phase == SourceImageFailurePhase.read;
    if ((!missing && widget.onImageResult == null) ||
        (_reportedResult && same)) {
      return;
    }
    _reportedResult = true;
    _lastResult = error;
    final generation = _generation;
    final callback = widget.onImageResult;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || generation != _generation) return;
      if (missing && widget.cancellation?.isCancelled != true) {
        context
            .getInheritedWidgetOfExactType<ThumbnailRecoveryScope>()
            ?.request(widget.ref.work);
      }
      callback?.call(error);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_card) {
      _live = PrimaryPageScope.maybeOf(context)?.selected ?? true;
      _inView = TickerMode.valuesOf(context).enabled;
      // A restored card with no address must not start a full resolution
      // after leaving the viewport while its creator page is still pending.
      if (!_live || (!_inView && _thumbnailHint() == null)) {
        if (_lease == null && !_paused) {
          _paused = true;
          _generation++;
          _cardRead?.cancel();
          _file = null;
        }
        return;
      }
      if (_inView) _cardRead?.promote();
      if (_paused && (_inView || _thumbnailHint() != null)) {
        _load();
        return;
      }
    }
    if (_generation != 0) return;
    if (widget.retainFrameOnResize &&
        widget.ref.quality == 'thumbnail' &&
        widget.cancellation == null &&
        Scrollable.recommendDeferredLoadingForContext(context)) {
      _deferThumbnail();
    } else {
      _load();
    }
  }

  // During fast flings, let short-lived grid cells leave before issuing
  // media requests. Keep the delay bounded even during sustained movement.
  void _deferThumbnail() {
    final generation = ++_generation;
    final id = widget.ref.work.instanceId;
    final authority = widget.registry.browseSessionContext(id);
    final revision = widget.registry.store.secrets.revision(id);
    var remaining = 3;
    void resume(Duration _) {
      if (!mounted || generation != _generation) return;
      if (--remaining > 0 &&
          Scrollable.recommendDeferredLoadingForContext(context)) {
        WidgetsBinding.instance.addPostFrameCallback(resume);
        WidgetsBinding.instance.scheduleFrame();
        return;
      }
      if (authority != widget.registry.browseSessionContext(id) ||
          revision != widget.registry.store.secrets.revision(id)) {
        return;
      }
      setState(_load);
    }

    WidgetsBinding.instance.addPostFrameCallback(resume);
  }

  @override
  void didUpdateWidget(SourceImage old) {
    super.didUpdateWidget(old);
    final previous = old.ref;
    final current = widget.ref;
    final sameAsset =
        old.registry == widget.registry &&
        previous.work.instanceId == current.work.instanceId &&
        previous.work.id == current.work.id &&
        previous.id == current.id &&
        previous.quality == current.quality &&
        previous.variantId == current.variantId;
    final thumbnailHintChanged =
        sameAsset &&
        widget.ref.quality == 'thumbnail' &&
        !const DeepCollectionEquality().equals(_usedHint, _thumbnailHint());
    if (!sameAsset ||
        old.coverOnly != widget.coverOnly ||
        old.cancellation != widget.cancellation ||
        thumbnailHintChanged ||
        (_retryableFailure && _hasFreshHint())) {
      if (!sameAsset) {
        _size = null;
      }
      _load(preserveSyncFile: sameAsset);
    } else if ((!old.naturalSize && widget.naturalSize) ||
        (old.onNaturalSize == null && widget.onNaturalSize != null)) {
      unawaited(_readSize());
    } else if (old.onFileReady == null &&
        widget.onFileReady != null &&
        _resolvedFile != null) {
      final file = _resolvedFile!;
      final generation = _generation;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || generation != _generation) return;
        widget.onFileReady?.call(file);
      });
    }
  }

  Map<String, dynamic>? _thumbnailHint() {
    final asset = widget.asset;
    Map<String, dynamic>? hint;
    if (widget.ref.quality == 'thumbnail') {
      if (asset != null) {
        hint = jsonMap(asset['thumbnailResource']);
        if (hint.isEmpty) {
          final url = asset['thumbnailUrl'] ?? asset['previewUrl'];
          hint = url is String && url.startsWith('http')
              ? {'kind': 'http', 'locator': url, 'mimeType': asset['mimeType']}
              : null;
        }
      }
      hint ??= widget.fallbackThumbnailHint;
    }
    return hint;
  }

  void _load({bool preserveSyncFile = false}) {
    final latency = Stopwatch()..start();
    final previousSyncFile = preserveSyncFile ? _syncFile : null;
    _slowThumbnail = false;
    _retryableFailure = false;
    _resolvedFile = null;
    final hint = _usedHint = _thumbnailHint();
    final generation = ++_generation;
    _cardRead?.cancel();
    _cardRead = null;
    _lease?.release();
    _lease = null;
    _paused = _card && (!_live || (!_inView && hint == null));
    if (_paused) {
      _file = null;
      _syncFile = null;
      return;
    }
    final syncHit = widget.acceptedWork == null
        ? widget.registry.peekCachedMediaSync(widget.ref, hint: hint)
        : null;
    _syncFile = syncHit ?? previousSyncFile;
    if (_syncFile != null) {
      _lease = widget.registry.retainMedia(_syncFile!);
      if (syncHit != null) {
        _resolvedFile = syncHit;
        if (widget.onFileReady != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted || generation != _generation) return;
            widget.onFileReady?.call(syncHit);
          });
        }
      }
    }
    if (_card) {
      final asset = widget.ref;
      final scope = context
          .getInheritedWidgetOfExactType<ThumbnailRecoveryScope>();
      final lookup = scope?.lookup;
      _cardRead = ThumbnailReadToken(
        prefetch: !_inView,
        coverOnly: widget.coverOnly,
        recover: lookup == null || hint != null || !_inView
            ? null
            : (token) => lookup(asset, token),
      );
    }
    final token = widget.cancellation ?? _cardRead;
    if (widget.cancellation != null && token != null) {
      unawaited(
        token.whenCancel.then((_) {
          if (!mounted ||
              generation != _generation ||
              !identical(token, widget.cancellation)) {
            return;
          }
          ++_generation;
          _lease?.release();
          _lease = null;
        }),
      );
    }
    _reportedResult = false;
    final reading =
        widget.acceptedWork != null && widget.ref.quality != 'thumbnail'
        ? widget.registry.mediaForWork(
            widget.acceptedWork!,
            widget.ref,
            cancellation: token,
          )
        : widget.registry.media(widget.ref, hint: hint, cancellation: token);
    // A sanitized snapshot has no media address. A live hint may arrive
    // before its first read fails. Only use a new hint for this same card.
    _file = reading
        .catchError((Object error, StackTrace stack) {
          if (mounted &&
              generation == _generation &&
              _canRetry(error) &&
              _hasFreshHint()) {
            _usedHint = _thumbnailHint();
            return widget.registry.media(
              widget.ref,
              hint: _usedHint,
              cancellation: token,
            );
          }
          Error.throwWithStackTrace(error, stack);
        })
        .then((file) {
          if (mounted &&
              generation == _generation &&
              token?.isCancelled != true) {
            _slowThumbnail =
                widget.fadeSlowThumbnail &&
                widget.ref.quality == 'thumbnail' &&
                latency.elapsed > WowDesignTokens.badgeMotion;
            final previousLease = _lease;
            _lease = widget.registry.retainMedia(file);
            previousLease?.release();
            _resolvedFile = file;
            _syncFile = file;
            widget.onFileReady?.call(file);
          }
          return file;
        });
    if (widget.naturalSize || widget.onNaturalSize != null) {
      final pending = _file!;
      final measured = _readSize();
      if (widget.retainFrameOnResize && !widget.naturalSize) {
        // Let just this card reserve the measured bounds before its first
        // decode. Other cards can paint while this file is still in flight.
        _file = pending.then((file) async {
          await measured;
          return file;
        });
      } else {
        unawaited(measured);
      }
    }
  }

  Future<void> _readSize() async {
    final file = _file;
    if (file == null) return;
    final generation = _generation;
    bool current() =>
        mounted &&
        generation == _generation &&
        widget.cancellation?.isCancelled != true;
    final Size size;
    try {
      final resolved = await file;
      if (!current()) return;
      size = await galleryImageSize(resolved);
    } catch (_) {
      // Leave read and decode failures to the normal image error UI.
      return;
    }
    if (!current()) return;
    if (widget.naturalSize && _size != size) {
      setState(() => _size = size);
    }
    widget.onNaturalSize?.call(size);
  }

  Widget _loading() =>
      widget.loadingPlaceholder ??
      const Center(
        child: SizedBox(
          width: 24,
          height: 24,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final image = FutureBuilder<File>(
      key: ValueKey((
        widget.ref.work.instanceId,
        widget.ref.work.id,
        widget.ref.id,
      )),
      future: _file,
      builder: (context, state) {
        if (_paused || widget.cancellation?.isCancelled == true) {
          return const SizedBox.shrink();
        }
        if (state.connectionState == ConnectionState.done && state.hasError) {
          final failure = SourceImageFailure(
            SourceImageFailurePhase.read,
            state.error!,
          );
          _reportResult(failure);
          if (_retryableFailure &&
              _cardRead?.recover == null &&
              widget.ref.quality == 'thumbnail' &&
              _usedHint == null &&
              context
                      .dependOnInheritedWidgetOfExactType<
                        ThumbnailRecoveryScope
                      >()
                      ?.pending(widget.ref.work) ==
                  true) {
            return _loading();
          }
          if (widget.failureBuilder != null) {
            return widget.failureBuilder!(failure);
          }
          if (widget.failure != null) return widget.failure!;
          return Semantics(
            label: ht('hImageFailedToLoad502'),
            child: Center(
              child: IconButton(
                tooltip: ht('hRetryImage663'),
                icon: const Icon(Icons.broken_image_outlined),
                onPressed: () => setState(_load),
              ),
            ),
          );
        }
        if (widget.ref.quality == 'thumbnail' &&
            widget.retainedThumbnail != null) {
          if (state.hasData) _reportResult(null);
          return widget.retainedThumbnail!;
        }
        final resolvedFile = state.hasData ? state.data! : _syncFile;
        if (resolvedFile == null) return _loading();
        if (widget.cancellation case final token?) {
          return CancellableSourceFileImage(
            file: resolvedFile,
            cancellation: token,
            fadeIn: _slowThumbnail,
            fit: widget.fit,
            cacheWidth:
                widget.cacheWidth ??
                (widget.ref.quality == 'thumbnail' ? 600 : null),
            cacheHeight: widget.cacheHeight,
            firstFrameOnly: widget.firstFrameOnly,
            loading: widget.loadingPlaceholder,
            onReady: () => _reportResult(null),
            failureBuilder: (error, stack) {
              final failure = SourceImageFailure(
                SourceImageFailurePhase.decode,
                error,
              );
              _reportResult(failure);
              return widget.failureBuilder?.call(failure) ??
                  widget.failure ??
                  const Icon(Icons.broken_image_outlined);
            },
          );
        }
        return Image(
          // Only a new decode of this same bound file may keep the old frame.
          key: widget.retainFrameOnResize
              ? ValueKey((
                  resolvedFile.path,
                  _generation,
                  widget.registry.browseSessionContext(
                    widget.ref.work.instanceId,
                  ),
                ))
              : null,
          gaplessPlayback: true,
          image: widget.cacheHeight != null
              ? ResizeImage(
                  FileImage(resolvedFile),
                  width: widget.cacheWidth,
                  height: widget.cacheHeight,
                  policy: ResizeImagePolicy.fit,
                )
              : ResizeImage.resizeIfNeeded(
                  widget.cacheWidth ??
                      (widget.ref.quality == 'thumbnail' ? 600 : null),
                  null,
                  FileImage(resolvedFile),
                ),
          fit: widget.fit,
          frameBuilder: (context, child, frame, synchronous) {
            // The Image key already pins the file, request and session.
            // Keep its previous frame while a resize obtains a new decode.
            if (frame == null) {
              return widget.retainFrameOnResize
                  ? child
                  : widget.loadingPlaceholder ?? child;
            }
            _reportResult(null);
            if (!_slowThumbnail || synchronous) return child;
            return ThumbnailReveal(key: ValueKey(_generation), child: child);
          },
          errorBuilder: (context, error, stack) {
            if (_syncFile != null && !state.hasData) {
              // Evict stale sync hot-hit so the pending async read recovers cleanly.
              _syncFile = null;
            }
            final failure = SourceImageFailure(
              SourceImageFailurePhase.decode,
              error,
            );
            _reportResult(failure);
            return widget.failureBuilder?.call(failure) ??
                widget.failure ??
                const Icon(Icons.broken_image_outlined);
          },
        );
      },
    );
    if (!widget.naturalSize) return image;
    final width =
        _size?.width ?? (widget.asset?['width'] as num? ?? 1).toDouble();
    final height =
        _size?.height ?? (widget.asset?['height'] as num? ?? 1).toDouble();
    final assetWidth = (widget.asset?['width'] as num?)?.toDouble();
    final assetHeight = (widget.asset?['height'] as num?)?.toDouble();
    final unknown =
        assetWidth == null ||
        assetHeight == null ||
        !assetWidth.isFinite ||
        !assetHeight.isFinite ||
        assetWidth <= 0 ||
        assetHeight <= 0;
    final ratio = _size == null && unknown && widget.fallbackAspectRatio != null
        ? widget.fallbackAspectRatio!
        : width / height;
    return AspectRatio(
      aspectRatio: ratio.isFinite && ratio > 0 ? ratio : 1,
      child: image,
    );
  }
}

class SourceWorkCard extends ConsumerWidget {
  const SourceWorkCard(
    this.registry,
    this.work, {
    this.fixed = false,
    this.sequence,
    this.preview,
    this.previewContext,
    this.displayOverride,
    this.onCreatorTap,
    this.imageOverride,
    this.onOpen,
    this.onDetailNavigate,
    this.onMediaOpening,
    this.seen,
    super.key,
  });
  final SourceRegistry registry;
  final SourceWork work;
  final bool fixed;
  final GalleryWorkSequence? sequence;
  final GalleryDetailPreview? preview;

  /// Originating page authority for lazy capture. Never substitute the
  /// current account if a retained card no longer matches its origin.
  final String? previewContext;
  final Map<String, dynamic>? displayOverride;
  final VoidCallback? onCreatorTap;
  final Widget? imageOverride;
  final VoidCallback? onOpen;
  final ValueChanged<GalleryDetailRouteData>? onDetailNavigate;
  final VoidCallback? onMediaOpening;
  final bool? seen;
  Future<void> _action(
    BuildContext context,
    WidgetRef ref,
    String action, {
    GalleryPreviewOrigin? Function(String assetId)? captureEditorSource,
  }) async {
    final actionContext = registry.browseSessionContext(work.instanceId);
    bool currentContext() =>
        context.mounted &&
        actionContext == registry.browseSessionContext(work.instanceId);
    try {
      if (action.startsWith('interaction:')) {
        final description = await registry.describe(
          registry.store.find(work.instanceId),
        );
        final interaction = description.interactions
            .where((v) => v.id == action.substring(12) && v.scope == 'work')
            .firstOrNull;
        if (interaction != null && context.mounted && currentContext()) {
          await performGalleryInteraction(
            context,
            registry,
            work.instanceId,
            work.id,
            interaction,
            entity: registry.gallery.present(work).data,
          );
        }
      } else if (action == 'replies') {
        final current = registry.cachedDescription(work.instanceId);
        if (context.mounted &&
            currentContext() &&
            current != null &&
            SourceComments(current, work.id).read != null) {
          await openGalleryComments(context, registry, work.ref);
        }
      } else if (action == 'favorite-group') {
        final description = await registry.describe(
          registry.store.find(work.instanceId),
        );
        final form = galleryLongPressAction(description, 'favorite');
        if (form != null && context.mounted && currentContext()) {
          await showGalleryAction(
            context,
            registry,
            work.ref,
            form,
            entity: registry.gallery.present(work).data,
          );
        }
      } else if (action == 'local-favorite') {
        await editLocalFavorite(context, ref, registry, work);
      } else if (action == 'host-seen') {
        await showSeenWorkDialog(
          context,
          registry,
          work.ref,
          current: currentContext,
        );
      } else if (action == 'host-star') {
        await ref.read(libraryActivityProvider(registry)).run(
          libraryWorkKey(work.ref),
          'star',
          () async {
            final library = await ref.read(localFavoritesProvider.future);
            if (!currentContext()) return;
            await importLibraryWork(
              registry,
              work,
              toggleStar: true,
              library: library,
            );
          },
        );
      } else if (action == 'host-import') {
        await ref.read(libraryActivityProvider(registry)).run(
          libraryWorkKey(work.ref),
          'import',
          () async {
            final library = await ref.read(localFavoritesProvider.future);
            if (!currentContext()) return;
            await importLibraryWork(registry, work, library: library);
          },
        );
      } else if (action == 'host-remove') {
        await ref.read(libraryActivityProvider(registry)).run(
          libraryWorkKey(work.ref),
          'remove',
          () async {
            final library = await ref.read(localFavoritesProvider.future);
            if (!currentContext()) return;
            final existing = library.find(work.ref);
            if (existing == null) return;
            if (library.isInRecycleBin(existing)) {
              await library.remove(work.ref);
            } else {
              await library.moveToRecycleBin(work.ref);
            }
          },
        );
      } else if (action == 'host-creator') {
        final creatorRef = CreatorRef(
          work.instanceId,
          '${work.creator['lookupKey'] ?? work.creator['id']}',
        );
        final library = await ref.read(creatorLibraryProvider.future);
        if (!currentContext()) return;
        final saved = library.forRef(creatorRef);
        if (saved != null) {
          if (context.mounted) await context.push(hostCreatorPath(saved.id));
        } else {
          await ref.read(libraryActivityProvider(registry)).run(
            libraryCreatorKey(creatorRef),
            'import',
            () async {
              final creator = await registry.call(work.instanceId, 'creator', {
                'id': creatorRef.id,
              });
              if (currentContext() && context.mounted) {
                await addHostCreator(context, registry, creatorRef, creator);
              }
            },
          );
        }
      } else if (action == 'edit') {
        final instance = registry.store.find(work.instanceId);
        final sourcePkg = await registry.package(instance.pluginId);
        if (!currentContext() ||
            !EditorSourcePolicy.allows(sourcePkg.manifest)) {
          return;
        }
        final complete = work.mediaComplete
            ? work
            : await registry.getWork(work.ref);
        if (!currentContext() || !context.mounted) return;
        final id = complete.assets.firstOrNull?['id']?.toString();
        final origin = id == null || MediaQuery.disableAnimationsOf(context)
            ? null
            : captureEditorSource?.call(id);
        origin?.isVisible = currentContext;
        await GalleryMediaHandoff.open(
          context,
          origin: origin,
          builder: (handoff) =>
              SourceImageEditorScreen(registry, complete, 0, handoff: handoff),
        );
      } else if (action == 'download') {
        final complete = await registry.getWork(work.ref);
        if (!currentContext()) return;
        final downloads = await ref.read(sourceDownloadsProvider.future);
        if (currentContext()) await downloads.enqueue(complete);
      } else if (action == 'share' && work.pageUrl != null) {
        await SharePlus.instance.share(
          ShareParams(text: registry.gallery.shareText(work)),
        );
      } else if (action == 'favorite') {
        final description = await registry.describe(
          registry.store.find(work.instanceId),
        );
        if (!currentContext()) return;
        if (!description.capabilities.supports('favorite')) {
          throw FormatException(ht('hThisSourceDoesNotSupportFavorites129'));
        }
        if (context.mounted) {
          await toggleGalleryBookmark(
            context,
            registry,
            registry.gallery.present(work),
            description,
          );
        }
      } else if (action.startsWith('block-')) {
        final kind = action.substring(6);
        await registry.gallery.block(
          work.instanceId,
          kind,
          kind == 'work' ? work.id : '${work.creator['id']}',
        );
      }
    } catch (error) {
      if (currentContext() && context.mounted) {
        showWowToast(context, sourceError(error), tone: WowToastTone.error);
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    HostStrings.bind(context);
    return ListenableBuilder(
      listenable: Listenable.merge([
        registry.gallery.presentation,
        ref.watch(sourceDownloadsProvider).asData?.value.savedMedia,
        ref.watch(localFavoritesProvider).asData?.value,
        if (work.creator['id'] != null)
          ref.watch(creatorLibraryProvider).asData?.value,
        ref.watch(libraryActivityProvider(registry)),
      ]),
      builder: (context, _) {
        final saved = ref
            .watch(sourceDownloadsProvider)
            .asData
            ?.value
            .savedMedia;
        final current = registry.gallery.present(work);
        final cardContext = registry.browseSessionContext(work.instanceId);
        final settings = {
          ...registry.gallery.display(work.instanceId),
          ...GalleryPreferences.cardOverrides(displayOverride),
        };
        final dynamicColorEnabled = settings['cardStyle'] == 'dynamicColor';
        final colorCacheKey =
            '${current.instanceId}|${current.id}|${current.displayCover?['id']}';
        Widget buildCard(Color? sampledColor, ValueChanged<File>? onFileReady) {
          final image = GalleryRestrictedPreview(
            registry,
            current,
            child:
                imageOverride ??
                SourceArtwork(
                  registry,
                  current,
                  quality: '${settings['previewQuality']}',
                  fixed: fixed || settings['layout'] == 'list',
                  coverFit: settings['coverFit'] == 'contain'
                      ? BoxFit.contain
                      : BoxFit.cover,
                  showBadges: settings['showMediaBadges'] != false,
                  showVideoDuration: false,
                  onFileReady: onFileReady,
                ),
          );
          void navigate(GalleryDetailRouteData data) {
            try {
              if (onDetailNavigate != null) {
                onDetailNavigate!(data);
              } else {
                context.push(workPath(current.ref), extra: data);
              }
            } catch (_) {
              data.transition?.dispose();
              data.videoHandoff?.close();
              rethrow;
            }
          }

          bool openLocalMedia(
            SourceWork openedWork,
            int page,
            GalleryPreviewOrigin? origin,
            GalleryPreviewOrigin? Function(String assetId)? returnCapture,
          ) {
            final description = registry.cachedDescription(
              openedWork.instanceId,
            );
            final asset = openedWork.mediaItems.elementAtOrNull(page);
            // Photo-inspector sources with platform permission use the reader
            // directly. Network shares and navigable collection rows keep detail.
            if (description?.presentation.workDetailPreset !=
                    'photo_inspector' ||
                description?.auth.kind != 'permission' ||
                asset == null ||
                (!asset.imageSupported &&
                    !galleryVideoAvailable(
                      registry,
                      openedWork.assets[page],
                    ))) {
              return false;
            }
            unawaited(
              openGalleryViewer(
                context,
                registry,
                openedWork,
                page,
                sequence: sequence,
                origin: origin,
                returnCapture: returnCapture == null
                    ? null
                    : () => returnCapture(asset.id),
                autoPlayVideo: true,
              ),
            );
            return true;
          }

          void open({
            GalleryPreviewOrigin? origin,
            GalleryPreviewOrigin? Function(String assetId)? returnCapture,
            SourceWork? targetWork,
            WorkMultiPagePrefetcher? prefetcher,
            String? assetId,
            int pageIndex = 0,
            GalleryVideoHandoff? videoHandoff,
          }) {
            if (!context.mounted ||
                (targetWork == null
                    ? !PrimaryPageScope.canInteract(context)
                    : PrimaryPageScope.maybeOf(context)?.selected == false) ||
                registry.browseSessionContext(work.instanceId) != cardContext) {
              origin?.dispose();
              videoHandoff?.close();
              return;
            }
            if (onOpen != null && onDetailNavigate == null) {
              origin?.dispose();
              if (videoHandoff == null) {
                onOpen!();
              } else {
                unawaited(
                  videoHandoff.player.stop().whenComplete(() {
                    videoHandoff.close();
                    if (context.mounted &&
                        registry.browseSessionContext(work.instanceId) ==
                            cardContext) {
                      onOpen!();
                    }
                  }),
                );
              }
              return;
            }
            final target = targetWork ?? current;
            if (openLocalMedia(target, pageIndex, origin, returnCapture)) {
              videoHandoff?.close();
              return;
            }
            navigate(
              GalleryDetailRouteData.fromCard(
                registry,
                target,
                sequence: sequence,
                preview: targetWork == null
                    ? preview ??
                          (previewContext == null
                              ? null
                              : GalleryDetailPreview.capture(
                                  registry,
                                  work,
                                  previewContext,
                                ))
                    : GalleryDetailPreview.capture(
                        registry,
                        target,
                        cardContext,
                        prefetcher: prefetcher,
                      ),
                origin: origin,
                returnCapture: returnCapture,
                assetId: assetId,
                videoHandoff: videoHandoff,
              ),
            );
          }

          final library = ref.watch(localFavoritesProvider).asData?.value;
          final imported = library?.find(work.ref);
          final source = registry.store.metadata(current.instanceId);
          final selection = WorkSelectionScope.readOf(context);
          List<PopupMenuItem<String>> buildMenuItems(WidgetRef menuRef) {
            final current = registry.gallery.present(work);
            final policy = SourceMediaPolicy(
              registry.cachedDescription(current.instanceId),
            );
            final mayEdit =
                source != null &&
                source.enabled &&
                registry.packages.isEnabled(source.pluginId) &&
                current.mediaItems.isNotEmpty &&
                policy.forItem(current.mediaItems.first, SourceMediaUse.edit);
            final editManifest = mayEdit
                ? inspectedManifest(menuRef, registry, source.pluginId)
                : null;
            final library = menuRef.watch(localFavoritesProvider).asData?.value;
            final imported = library?.find(work.ref);
            final activity = menuRef.watch(libraryActivityProvider(registry));
            final busy = activity.busy(libraryWorkKey(work.ref));
            final creatorRef = current.creator['id'] == null
                ? null
                : CreatorRef(
                    current.instanceId,
                    '${current.creator['lookupKey'] ?? current.creator['id']}',
                  );
            final savedCreator = creatorRef == null
                ? null
                : menuRef
                      .watch(creatorLibraryProvider)
                      .asData
                      ?.value
                      .forRef(creatorRef);
            final creatorBusy =
                creatorRef != null &&
                activity.busy(libraryCreatorKey(creatorRef));
            return <PopupMenuItem<String>>[
              GalleryEntityAction(
                value: 'host-seen',
                icon: HostActionIcon(
                  current.instanceId,
                  Icons.visibility_outlined,
                ),
                label: ht('hSeenMenu'),
              ),
              for (final action
                  in registry
                          .cachedDescription(work.instanceId)
                          ?.interactions
                          .where(
                            (v) =>
                                v.scope == 'work' && v.appliesTo(current.data),
                          ) ??
                      <SourceInteraction>[])
                GalleryEntityAction(
                  value: 'interaction:${action.id}',
                  domain: ActionDomain.site,
                  enabled:
                      action.enabled &&
                      context.mounted &&
                      GalleryInteractionScope.isReady(context) &&
                      !registry.interactionBusy(
                        work.instanceId,
                        action.scope,
                        work.id,
                      ),
                  selected: current.data[action.stateKey] == true,
                  icon: SourceBrandMark(
                    current.instanceId,
                    icon: interactionIcon(
                      action,
                      current.data[action.stateKey] == true,
                    ),
                    selected: current.data[action.stateKey] == true,
                    bare: true,
                  ),
                  label:
                      '${current.data[action.stateKey] == true ? ht('hCancel393') : ''}${action.label}',
                ),
              if (registry.cachedDescription(work.instanceId)
                  case final description?
                  when SourceComments(description, work.id).read != null &&
                      (description.commentEditor.isNotEmpty ||
                          SourceComments(description).page != null))
                GalleryEntityAction(
                  value: 'replies',
                  domain: ActionDomain.site,
                  icon: SourceBrandMark(
                    current.instanceId,
                    icon: Icons.chat_bubble_outline,
                    bare: true,
                  ),
                  label: ht('hViewReplies109'),
                ),
              if (galleryActionAppliesTo(
                registry.cachedDescription(work.instanceId),
                'favorite',
                current.data,
              ))
                if (galleryLongPressAction(
                      registry.cachedDescription(work.instanceId),
                      'favorite',
                    )
                    case final Map<String, dynamic> form)
                  GalleryEntityAction(
                    value: 'favorite-group',
                    domain: ActionDomain.site,
                    icon: SourceBrandMark(
                      current.instanceId,
                      icon: Icons.collections_bookmark_outlined,
                      bare: true,
                    ),
                    label: '${form['label']}',
                  ),
              GalleryEntityAction(
                value: imported == null ? 'host-import' : 'local-favorite',
                enabled: !busy && library != null,
                selected: imported != null,
                icon: HostActionIcon(
                  current.instanceId,
                  imported == null
                      ? Icons.photo_library_outlined
                      : Icons.photo_library,
                  selected: imported != null,
                  busy: activity.action(libraryWorkKey(work.ref)) == 'import',
                ),
                label: imported == null
                    ? ht('hAddWorkToLibrary691')
                    : ht('hInLibraryManageCategories586'),
              ),
              GalleryEntityAction(
                value: 'host-star',
                enabled: !busy && library != null,
                selected: imported?.starred == true,
                icon: HostActionIcon(
                  current.instanceId,
                  imported?.starred == true ? Icons.star : Icons.star_outline,
                  selected: imported?.starred == true,
                  busy: activity.action(libraryWorkKey(work.ref)) == 'star',
                ),
                label: imported?.starred == true
                    ? ht('hUnstar398')
                    : ht('hStar68'),
              ),
              if (imported != null)
                GalleryEntityAction(
                  value: 'host-remove',
                  enabled: !busy,
                  icon: HostActionIcon(
                    current.instanceId,
                    Icons.remove_circle_outline,
                  ),
                  label: ht('hRemoveFromLibrary569'),
                ),
              if (source != null && current.creator['id'] != null)
                GalleryEntityAction(
                  value: 'host-creator',
                  enabled:
                      !creatorBusy &&
                      menuRef.watch(creatorLibraryProvider).hasValue,
                  selected: savedCreator != null,
                  icon: HostActionIcon(
                    current.instanceId,
                    savedCreator == null
                        ? Icons.person_add_alt
                        : Icons.person_pin,
                    selected: savedCreator != null,
                    busy: creatorBusy,
                  ),
                  label: savedCreator == null
                      ? ht('hAddCreatorToLibrary703')
                      : ht('hInLibraryViewCreator585'),
                ),
              if (source != null &&
                  current.data.containsKey('isFavorite') &&
                  galleryTargetInteractions(
                    registry.cachedDescription(work.instanceId),
                    'favorite',
                  ).isEmpty)
                GalleryEntityAction(
                  value: 'favorite',
                  domain: ActionDomain.site,
                  selected: current.isFavorite,
                  icon: SourceBrandMark(
                    current.instanceId,
                    icon: current.isFavorite
                        ? Icons.favorite
                        : Icons.favorite_outline,
                    selected: current.isFavorite,
                    bare: true,
                  ),
                  label: ht('hFavorites35', [
                    current.isFavorite ? ht('hCancel393') : '',
                    registry.store.metadata(current.instanceId)?.name ??
                        ht('hSite624'),
                  ]),
                ),
              if (editManifest != null &&
                  EditorSourcePolicy.allows(editManifest))
                GalleryEntityAction(
                  value: 'edit',
                  icon: const Icon(Icons.edit_outlined),
                  label: ht('hEditImage'),
                ),
              if (source != null &&
                  source.enabled &&
                  registry.packages.isEnabled(source.pluginId) &&
                  policy.canSaveImages(current))
                GalleryEntityAction(
                  value: 'download',
                  icon: const Icon(Icons.download_outlined),
                  label: ht('hDownloadWork533'),
                ),
              if (selection != null)
                GalleryEntityAction(
                  value: 'multi-select',
                  icon: const Icon(Icons.library_add_check_outlined),
                  label: ht('hSelectionContinueMultiSelect'),
                ),
              if (current.pageUrl != null)
                GalleryEntityAction(
                  value: 'share',
                  icon: const Icon(Icons.share_outlined),
                  label: ht('hShareWork205'),
                ),
              GalleryEntityAction(
                value: 'block-work',
                icon: const Icon(Icons.visibility_off_outlined),
                label: ht('hBlockWork369'),
              ),
              if (current.creator['id'] != null)
                GalleryEntityAction(
                  value: 'block-creator',
                  icon: const Icon(Icons.person_off_outlined),
                  label: ht('hBlockCreator370'),
                ),
            ];
          }

          final fields = galleryCardFields(
            registry.cachedDescription(current.instanceId),
          );
          final timestamps = <Widget>[
            if (settings['showTime'] == true &&
                !fields.any(
                  (field) =>
                      field.type == 'date' &&
                      field.dataKey == 'postedAt' &&
                      current.data['timestampKind'] != 'indexed',
                ) &&
                DateTime.tryParse('${current.data['postedAt'] ?? ''}') != null)
              Text(
                HostStrings.dateValue(current.data['postedAt']),
                style: Theme.of(context).textTheme.labelSmall,
              ),
            if (settings['showTime'] == true &&
                imported != null &&
                DateTime.tryParse(imported.savedAt) != null)
              Text(
                '${ht('hBrowseLibraryAdded')} · ${HostStrings.dateValue(imported.savedAt)}',
                style: Theme.of(context).textTheme.labelSmall,
              ),
          ];
          final localStates = <Widget>[
            if (settings['showLocalStatus'] != false) ...[
              if (imported != null)
                WowCardStatusIcon(
                  Icons.photo_library,
                  tooltip: ht('hBrowseInLibrary'),
                ),
              if (imported?.starred == true)
                WowCardStatusIcon(Icons.star, tooltip: ht('hBrowseStarred')),
              if (saved?.contains(work.ref) == true)
                WowCardStatusIcon(
                  Icons.download_done,
                  tooltip: ht('hBrowseSaved'),
                ),
            ],
            if (current.isFavorite && settings['showSourceBadge'] != false)
              WowCardStatusIcon(
                Icons.favorite,
                tooltip: ht('hSiteFavorites626'),
              ),
          ];
          if (seen != null && settings['showLocalStatus'] != false) {
            final badge = WowCardStatusIcon(
              Icons.visibility,
              tooltip: ht('hSeen'),
            );
            if (settings['layout'] == 'list' || settings['layout'] == 'post') {
              // These badges occupy a metadata row rather than an image overlay.
              // Reserve its geometry so a mark cannot move the reading pixels.
              localStates.add(
                Visibility(
                  visible: seen == true,
                  maintainSize: true,
                  maintainAnimation: true,
                  maintainState: true,
                  child: badge,
                ),
              );
            } else if (seen == true) {
              localStates.add(badge);
            }
          }
          final liveMenuItems = Consumer(
            builder: (context, menuRef, _) => ListenableBuilder(
              listenable: Listenable.merge([
                registry.gallery,
                menuRef.watch(localFavoritesProvider).asData?.value,
                if (work.creator['id'] != null)
                  menuRef.watch(creatorLibraryProvider).asData?.value,
                menuRef.watch(libraryActivityProvider(registry)),
              ]),
              builder: (context, _) =>
                  GalleryEntityMenuItems(buildMenuItems(menuRef)),
            ),
          );
          bool validCard() =>
              context.mounted &&
              PrimaryPageScope.maybeOf(context)?.selected != false &&
              cardContext == registry.browseSessionContext(work.instanceId);

          // Snapshot creation walks source metadata. Defer it until an action
          // surface actually opens so rebuilding a browse page stays cheap.
          late final liveSource = registry.store.findOrNull(current.instanceId);
          late final entity = liveSource == null
              ? null
              : ExternalEntity.work(liveSource, current);

          Future<void> runAction(
            String value, {
            GalleryPreviewOrigin? Function(String assetId)? captureEditorSource,
          }) async {
            if (!validCard()) return;
            if (value == 'multi-select') {
              selection?.toggle(current);
              return;
            }
            await _action(
              context,
              ref,
              value,
              captureEditorSource: captureEditorSource,
            );
          }

          Future<void> openMenu() async {
            if (!validCard() || !PrimaryPageScope.canInteract(context)) return;
            await showGalleryEntityMenu(
              context,
              registry,
              entity,
              items: const [],
              liveItems: liveMenuItems,
              isCurrent: validCard,
              onSelected: (value) => unawaited(runAction(value)),
            );
          }

          final badgeColor = galleryBadgeColor(
            context,
            ref,
            current.instanceId,
          );
          final cardTags = <String, GalleryCardTagWidgets>{
            if (current.isAiGenerated)
              'showAiBadge': (
                cover: const WowCoverTag(label: 'AI'),
                footer: const WowStatusBadge(label: 'AI'),
              ),
            if (current.rating != null)
              'showRatingBadge': (
                cover: WowCoverTag(label: current.rating!.toUpperCase()),
                footer: WowStatusBadge(label: current.rating!.toUpperCase()),
              ),
            if (current.type == 'ugoira' || current.type == 'animation')
              'showAnimationBadge': (
                cover: WowCoverTag(label: ht('hAnimation179')),
                footer: WowStatusBadge(label: ht('hAnimation179')),
              ),
            if (current.series.isNotEmpty)
              'showSeriesBadge': (
                cover: GestureDetector(
                  onTap: () => showGallerySeriesSheet(
                    context,
                    registry: registry,
                    instanceId: current.instanceId,
                    seriesId: '${current.series['id']}',
                    title: '${current.series['title'] ?? ''}',
                    currentWorkRef: current.ref,
                  ),
                  child: WowCoverTag(
                    label: '${current.series['title'] ?? ht('hSeries522')}',
                    icon: Icons.collections_bookmark_outlined,
                    accentColor: badgeColor,
                  ),
                ),
                footer: InkWell(
                  borderRadius: BorderRadius.circular(
                    WowDesignTokens.pillRadius,
                  ),
                  onTap: () => showGallerySeriesSheet(
                    context,
                    registry: registry,
                    instanceId: current.instanceId,
                    seriesId: '${current.series['id']}',
                    title: '${current.series['title'] ?? ''}',
                    currentWorkRef: current.ref,
                  ),
                  child: WowStatusBadge(
                    label: ht('hSeries523', [current.series['title']]),
                    icon: Icons.collections_bookmark_outlined,
                    color: badgeColor,
                  ),
                ),
              ),
          };
          if (settings['layout'] == 'post') {
            final menuItems = buildMenuItems(ref);
            final session = registry.browseSessionContext(current.instanceId);
            bool valid() =>
                context.mounted &&
                PrimaryPageScope.maybeOf(context)?.selected != false &&
                session == registry.browseSessionContext(current.instanceId);
            final description = registry.cachedDescription(current.instanceId);
            final quick = <GalleryEntityAction>[];
            for (final item in menuItems.whereType<GalleryEntityAction>()) {
              final interaction = description?.interactions
                  .where((a) => item.value == 'interaction:${a.id}')
                  .firstOrNull;
              if (interaction != null &&
                  {
                    'heart',
                    'like',
                    'bookmark',
                    'favorite',
                    'vote',
                    'repost',
                  }.contains(interaction.icon) &&
                  quick.length < 3) {
                quick.insert(
                  interaction.icon == 'repost' ? 0 : quick.length,
                  GalleryEntityAction(
                    value: item.value,
                    domain: item.domain,
                    countKey: interaction.countKey,
                    icon:
                        interaction.accepts(current.data[interaction.stateKey])
                        ? item.icon
                        : Badge(
                            backgroundColor: Theme.of(
                              context,
                            ).colorScheme.surfaceContainerHighest,
                            textColor: Theme.of(
                              context,
                            ).colorScheme.onSurfaceVariant,
                            label: const Text('?'),
                            child: item.icon,
                          ),
                    enabled: item.enabled,
                    selected: item.selected,
                    label:
                        interaction.accepts(current.data[interaction.stateKey])
                        ? item.label
                        : '${interaction.label} · ${ht('hPostUnknownState')}',
                  ),
                );
              }
            }
            final secondary = menuItems.whereType<GalleryEntityAction>().where(
              (a) => a.value == 'replies' || a.value == 'share',
            );
            quick.insertAll(
              0,
              secondary
                  .take(1)
                  .map(
                    (item) => GalleryEntityAction(
                      value: item.value,
                      domain: item.domain,
                      icon: item.icon,
                      label: item.label,
                      enabled: item.enabled,
                      countKey: item.value == 'replies' ? 'replies' : null,
                    ),
                  ),
            );
            return WowBadgeColorScope(
              color: badgeColor,
              child: GalleryPostCard(
                key: ValueKey((current.instanceId, current.id)),
                registry: registry,
                work: current,
                settings: settings,
                dynamicColor: sampledColor,
                cardTags: cardTags,
                unavailable: imported == null
                    ? null
                    : Card(
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                imported.title,
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                              if (imported.creator.isNotEmpty)
                                Text(imported.creator),
                              SourceBrandBadge(
                                imported.ref.instanceId,
                                imported.sourceName,
                              ),
                              Text(ht('hSourceUnavailableRecordsRetained303')),
                              WorkLibraryActions(
                                registry,
                                SourceWork.fromJson(imported.ref.instanceId, {
                                  ...imported.snapshot,
                                  'id': imported.ref.id,
                                  'title': imported.title,
                                }),
                              ),
                            ],
                          ),
                        ),
                      ),
                sequence: sequence,
                onMediaOpening: onMediaOpening,
                sourceBadge: SourceBrandBadge(
                  current.instanceId,
                  source?.name ?? '${current.data['sourceName'] ?? ''}',
                ),
                timestamps: timestamps,
                cardFields: fields,
                badges: localStates,
                actions: quick,
                onAction: (value) {
                  if (valid()) unawaited(_action(context, ref, value));
                },
                onMore: () {
                  if (!valid()) return;
                  final instance = registry.store.findOrNull(
                    current.instanceId,
                  );
                  unawaited(
                    showGalleryEntityMenu(
                      context,
                      registry,
                      instance == null
                          ? null
                          : ExternalEntity.work(instance, current),
                      items: menuItems,
                      liveItems: liveMenuItems,
                      isCurrent: valid,
                      onSelected: (value) {
                        if (valid()) unawaited(_action(context, ref, value));
                      },
                    ),
                  );
                },
                onDetail: () {
                  if (valid()) open();
                },
                onDetailFromMedia: onOpen != null && onDetailNavigate == null
                    ? null
                    : (visibleWork, page, origin, returnCapture) {
                        if (!valid()) {
                          origin?.dispose();
                          return;
                        }
                        if (openLocalMedia(
                          visibleWork,
                          page,
                          origin,
                          returnCapture,
                        )) {
                          return;
                        }
                        navigate(
                          GalleryDetailRouteData.fromCard(
                            registry,
                            visibleWork,
                            preview: GalleryDetailPreview.capture(
                              registry,
                              visibleWork,
                              session,
                            ),
                            sequence: sequence,
                            origin: origin,
                            returnCapture: returnCapture,
                            assetId: visibleWork.assets
                                .elementAtOrNull(page)?['id']
                                ?.toString(),
                          ),
                        );
                      },
                onLongPress: openMenu,
                onCreator:
                    current.creator['id'] == null &&
                        current.creator['lookupKey'] == null
                    ? null
                    : onCreatorTap ??
                          () {
                            final creatorId =
                                '${current.creator['lookupKey'] ?? current.creator['id']}';
                            context.push(
                              creatorPath(current.instanceId, creatorId),
                              extra: CreatorRoutePreview.capture(
                                registry: registry,
                                ref: CreatorRef(current.instanceId, creatorId),
                                creator: current.creator,
                                fallbackWorkRef: current.ref,
                              ),
                            );
                          },
              ),
            );
          }
          final isVideoCard =
              current.type == 'video' ||
              current.mediaItems.firstOrNull?.kind == SourceMediaKind.video;
          final cardData = galleryCardMetadata(
            context,
            current,
            fields,
            settings,
            video: isVideoCard,
            includeFallbackVideoMetrics: galleryIncludeFallbackVideoMetrics(
              registry.cachedDescription(current.instanceId),
              video: isVideoCard,
            ),
          );
          return GalleryPreviewAnchor.withBounds(
            key: ValueKey((
              current.instanceId,
              current.id,
              current.displayCover?['id'],
            )),
            media: image,
            builder: (media, capture, captureBounds) => WorkSelectionCardWrapper(
              work: current,
              captureOrigin: capture,
              captureMediaRect: captureBounds,
              waitForPreviewRelease: onOpen != null && onDetailNavigate == null,
              onOpenDetail:
                  (
                    origin, {
                    work,
                    assetId,
                    pageIndex = 0,
                    videoHandoff,
                    prefetcher,
                  }) => open(
                    prefetcher: prefetcher,
                    origin: origin ?? (pageIndex == 0 ? capture() : null),
                    targetWork: work,
                    assetId: assetId,
                    pageIndex: pageIndex,
                    videoHandoff: videoHandoff,
                    returnCapture: (assetId) =>
                        current.displayCover?['id']?.toString() == assetId
                        ? capture()
                        : null,
                  ),
              onOpenMoreMenu: openMenu,
              peekActions: WorkPeekActionsConfig(
                entity: () => entity,
                liveItems: liveMenuItems,
                isCurrent: validCard,
                onAction: runAction,
                onExternalAction: (choice) async {
                  final target = entity;
                  if (target == null || !validCard()) return;
                  await showGalleryExternalAction(
                    context,
                    registry,
                    target,
                    choice,
                    isCurrent: validCard,
                  );
                },
              ),
              child: GalleryCardView(
                settings: settings,
                badgeColor: badgeColor,
                dynamicColor: sampledColor,
                cardData: cardData,
                cardTags: cardTags,
                media: media,
                title: current.title,
                pageCount: current.pageCount,
                creatorName: current.creator.isEmpty
                    ? null
                    : '${current.creator['displayName'] ?? current.creator['name'] ?? ''}',
                sourceBadge: SourceBrandBadge(
                  current.instanceId,
                  source?.name ??
                      '${current.data['sourceName'] ?? ht('rExtraSourceNotLinked23')}',
                ),
                repost: current.data['repostedBy'] is! Map
                    ? null
                    : GalleryRepostContext(current, compact: true),
                onTap: () {
                  if (selection != null && selection.showSelectionBar) {
                    selection.toggle(current);
                    return;
                  }
                  open(
                    origin: capture(),
                    returnCapture: (assetId) =>
                        current.displayCover?['id']?.toString() == assetId
                        ? capture()
                        : null,
                  );
                },
                onLongPress: () {
                  if (!validCard() || !PrimaryPageScope.canInteract(context)) {
                    return;
                  }
                  if (selection != null) {
                    selection.startDragSelect(current);
                    return;
                  }
                  unawaited(openMenu());
                },
                onCreatorTap:
                    onCreatorTap ??
                    () {
                      final creatorId =
                          '${current.creator['lookupKey'] ?? current.creator['id']}';
                      context.push(
                        creatorPath(current.instanceId, creatorId),
                        extra: CreatorRoutePreview.capture(
                          registry: registry,
                          ref: CreatorRef(current.instanceId, creatorId),
                          creator: current.creator,
                          fallbackWorkRef: current.ref,
                        ),
                      );
                    },
                timestamps: timestamps,
                localStates: localStates,
                statuses: [
                  if (current.data['sourceUnavailable'] == true)
                    Text(ht('hSourceUnavailableRecordsRetained303')),
                ],
              ),
            ),
          );
        }

        return _SourceCardColorHost(
          enabled: dynamicColorEnabled,
          cacheKey: colorCacheKey,
          builder: (context, color, onFileReady) =>
              buildCard(color, onFileReady),
        );
      },
    );
  }
}

class _SourceCardColorHost extends StatefulWidget {
  const _SourceCardColorHost({
    required this.enabled,
    required this.cacheKey,
    required this.builder,
  });

  final bool enabled;
  final String cacheKey;
  final Widget Function(
    BuildContext context,
    Color? color,
    ValueChanged<File>? onFileReady,
  )
  builder;

  @override
  State<_SourceCardColorHost> createState() => _SourceCardColorHostState();
}

class _SourceCardColorHostState extends State<_SourceCardColorHost> {
  Color? _color;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _color = widget.enabled
        ? GalleryCardColorCache.instance.peek(widget.cacheKey)
        : null;
  }

  @override
  void didUpdateWidget(_SourceCardColorHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.cacheKey != widget.cacheKey ||
        oldWidget.enabled != widget.enabled) {
      _generation++;
      _color = widget.enabled
          ? GalleryCardColorCache.instance.peek(widget.cacheKey)
          : null;
    }
  }

  void _onFileReady(File file) {
    if (!widget.enabled || _color != null) return;
    final key = widget.cacheKey;
    final gen = _generation;
    unawaited(
      file
          .readAsBytes()
          .then((bytes) async {
            final sampled = await GalleryCardColorCache.instance
                .extractFromBytes(key, bytes);
            if (!mounted ||
                gen != _generation ||
                !widget.enabled ||
                sampled == null) {
              return;
            }
            setState(() => _color = sampled);
          })
          .catchError((Object _) {}),
    );
  }

  @override
  Widget build(BuildContext context) => widget.builder(
    context,
    widget.enabled ? _color : null,
    widget.enabled ? _onFileReady : null,
  );
}

class SourceArtwork extends StatefulWidget {
  const SourceArtwork(
    this.registry,
    this.work, {
    required this.quality,
    this.fixed = false,
    this.coverFit = BoxFit.cover,
    this.showBadges = true,
    this.showVideoDuration = true,
    this.imageKey,
    this.onImageResult,
    this.onFileReady,
    super.key,
  });
  final SourceRegistry registry;
  final SourceWork work;
  final String quality;
  final bool fixed;
  final BoxFit coverFit;
  final bool showBadges;
  // SourceWorkCard places video duration in its own media overlay.
  final bool showVideoDuration;
  final Key? imageKey;
  final ValueChanged<Object?>? onImageResult;
  final ValueChanged<File>? onFileReady;
  @override
  State<SourceArtwork> createState() => _SourceArtworkState();
}

class _SourceArtworkState extends State<SourceArtwork> {
  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final work = widget.work;
    final asset = work.displayCover;
    final media = asset == null ? null : SourceMediaItem.fromJson(asset);
    final image = media?.previewSupported == true;
    final quality =
        !image ||
            !work.mediaComplete ||
            widget.quality == 'medium' ||
            work.declaredMangaCover != null
        ? 'thumbnail'
        : widget.quality;
    final assetId = asset?['id']?.toString();
    final identity = (
      widget.registry.browseSessionContext(work.instanceId),
      work.id,
      assetId,
      quality,
    );
    final video = media?.kind == SourceMediaKind.video || work.type == 'video';
    final hasCover =
        image || video || (asset != null && sourceThumbnailHint(asset) != null);
    double? dimensions(Map<String, dynamic>? source) {
      final w = source?['width'], h = source?['height'];
      if (w is! num ||
          h is! num ||
          !w.isFinite ||
          !h.isFinite ||
          w <= 0 ||
          h <= 0) {
        return null;
      }
      final value = w / h;
      return value.isFinite && value > 0 ? value : null;
    }

    final gallery = widget.registry.gallery;
    // Video dimensions describe the stream, which may be portrait even
    // when its thumbnail is landscape. Prefer the measured jacket.
    final declared = hasCover ? dimensions(asset) : null;
    final measured = gallery.coverRatio(work.instanceId, identity);
    final videoRatio = video
        ? GalleryPreferences.videoCoverRatio(
            widget.registry.cachedDescription(work.instanceId),
          )
        : null;
    final ratio =
        videoRatio ??
        (video ? measured ?? declared : declared ?? measured) ??
        (work.type != 'manga' ? dimensions(work.data) : null) ??
        (video
            ? 16 / 9
            : work.type == 'manga'
            ? 3 / 4
            : 1.0);
    final ValueChanged<Size>? onSize =
        hasCover &&
            videoRatio == null &&
            measured == null &&
            (declared == null || video) &&
            (!widget.fixed || widget.showBadges)
        ? (size) {
            final next = size.width / size.height;
            if (!mounted ||
                !next.isFinite ||
                next <= 0 ||
                widget.registry.browseSessionContext(work.instanceId) !=
                    identity.$1) {
              return;
            }
            gallery.rememberCoverRatio(work.instanceId, identity, next);
            if ((ratio - next).abs() > 0.001) setState(() {});
          }
        : null;
    final tall = ratio < 1 / 3;
    return AspectRatio(
      aspectRatio: widget.fixed
          ? 1
          : tall
          ? 1
          : ratio,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (asset == null && work.data['type'] != 'post')
            const Icon(Icons.image_outlined)
          else if (asset == null)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 32, 12, 12),
              child: Align(
                alignment: Alignment.topLeft,
                child: Text(
                  work.description ?? work.title,
                  maxLines: 8,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            )
          else if (!image)
            GalleryUnsupportedMedia(
              widget.registry,
              work,
              asset,
              compact: true,
              showBadges:
                  widget.showBadges &&
                  (widget.showVideoDuration ||
                      media?.kind != SourceMediaKind.video),
              onNaturalSize: onSize,
              onFileReady: widget.onFileReady,
            )
          else
            LayoutBuilder(
              builder: (context, bounds) {
                final dpr = MediaQuery.devicePixelRatioOf(context);
                // Card quality still selects the source bytes. Only decode
                // the pixels this cell can display, in stable cache buckets.
                int bucket(double extent) =>
                    ((extent * dpr / 64).ceil() * 64).clamp(64, 1088);
                return SourceImage(
                  key: widget.imageKey,
                  registry: widget.registry,
                  onImageResult: widget.onImageResult,
                  onFileReady: widget.onFileReady,
                  onNaturalSize: onSize,
                  ref: AssetRef(work.ref, '$assetId', quality: quality),
                  asset: asset,
                  acceptedWork: quality == 'thumbnail'
                      ? null
                      : widget.registry.acceptedCard(work),
                  cacheWidth: bucket(bounds.maxWidth),
                  cacheHeight: bucket(bounds.maxHeight),
                  retainFrameOnResize: true,
                  loadingPlaceholder: const SizedBox.expand(),
                  fallbackThumbnailHint:
                      quality == 'thumbnail' &&
                          asset['thumbnailUrl'] == null &&
                          asset['previewUrl'] == null &&
                          asset['mediumUrl'] != null
                      ? sourceThumbnailHint(asset)
                      : null,
                  fit: galleryCardMediaFit(widget.fixed, widget.coverFit),
                );
              },
            ),
          if (tall && widget.showBadges)
            Positioned(
              bottom: 6,
              left: 6,
              child: SourceMediaBadge(work.instanceId, ht('hLongImage631')),
            ),
        ],
      ),
    );
  }
}

Map<String, dynamic>? sourceThumbnailHint(Map<String, dynamic> asset) {
  final resource = jsonMap(asset['thumbnailResource']);
  final isImage = SourceMediaItem.fromJson(asset).previewSupported;
  if (resource.isNotEmpty &&
      (isImage || '${resource['mimeType']}'.startsWith('image/'))) {
    return resource;
  }
  final url = isImage
      ? asset['thumbnailUrl'] ?? asset['mediumUrl'] ?? asset['previewUrl']
      : asset['thumbnailUrl'];
  return url is String && url.startsWith('http')
      ? {
          'kind': 'http',
          'locator': url,
          'mimeType': isImage
              ? asset['mimeType']
              : asset['thumbnailMimeType'] ?? 'image/jpeg',
        }
      : null;
}

class GalleryRestrictedPreview extends StatefulWidget {
  const GalleryRestrictedPreview(
    this.registry,
    this.work, {
    required this.child,
    this.compact = false,
    this.onReveal,
    super.key,
  });
  final SourceRegistry registry;
  final SourceWork work;
  final Widget child;
  final bool compact;
  final VoidCallback? onReveal;
  @override
  State<GalleryRestrictedPreview> createState() =>
      _GalleryRestrictedPreviewState();
}

class _GalleryRestrictedPreviewState extends State<GalleryRestrictedPreview> {
  bool _revealed = false;
  @override
  void didUpdateWidget(GalleryRestrictedPreview old) {
    super.didUpdateWidget(old);
    if (old.work.id != widget.work.id ||
        old.work.instanceId != widget.work.instanceId ||
        old.work.rating != widget.work.rating ||
        old.registry != widget.registry) {
      _revealed = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    // Catalogs can supply the original snapshot even after the detail
    // request has tightened its rating in the gallery presentation layer.
    final work = isRestrictedPreviewWork(widget.registry, widget.work)
        ? widget.work
        : widget.registry.gallery.forDisplay(widget.work);
    if (!_revealed && isRestrictedPreviewWork(widget.registry, work)) {
      final contents = Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          mainAxisSize: widget.compact ? MainAxisSize.min : MainAxisSize.max,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.visibility_off_outlined),
            Text(
              ht('hTapToReveal6', [work.rating]),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      );
      final mask = Material(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        child: InkWell(
          onTap: () {
            widget.onReveal?.call();
            setState(() => _revealed = true);
          },
          child: widget.compact
              ? SingleChildScrollView(child: contents)
              : contents,
        ),
      );
      return widget.compact ? mask : AspectRatio(aspectRatio: 1, child: mask);
    }
    return widget.child;
  }
}
