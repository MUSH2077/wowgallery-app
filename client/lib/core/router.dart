import '../shared/widgets/wow_motion_kit.dart';
import 'design_tokens.dart';
import 'host_strings.dart';
import '../features/source_host/creator_messages.dart';
import '../features/source_host/creator_alert_settings.dart';
import '../features/source_host/creator_route_preview.dart';
import '../features/source_host/gallery_sequence.dart';
import '../features/source_host/gallery_detail_preview.dart';
import '../features/source_host/gallery_detail_transition.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import '../features/source_host/host_home.dart';
import '../features/source_host/global_search_screen.dart';
import '../features/source_host/source_search_screen.dart';
import '../features/source_host/source_browser.dart';
import '../features/source_host/primary_navigation_pages.dart';
import '../features/source_host/source_session.dart';
import '../features/source_host/source_settings.dart';
import '../features/source_host/source_detail.dart';
import '../features/source_host/plugin_manager.dart';
import '../features/source_host/host_settings.dart';
import '../features/source_host/gallery_library.dart';
import '../features/source_host/source_widgets.dart';
import '../plugins/source_registry.dart';
import '../features/source_host/creator_library_screen.dart';
import '../features/image_search/image_search_services_screen.dart';
import '../features/image_search/image_search_home_screen.dart';

/// Only historical URLs use the former site/server convention.
String? legacySourceRedirect(Uri uri) {
  final path = uri.path;
  final segments = uri.pathSegments;
  final query = uri.queryParameters;
  String source(String id) => '/sources/${Uri.encodeComponent('$id.default')}';
  if (path == '/sources') return '/';
  if (path == '/connect' ||
      path == '/login' ||
      path == '/change-password' ||
      path == '/settings/server') {
    return '${source('auto-gallery')}/settings';
  }
  if (path == '/remote') {
    if (query['tab'] == 'more') return '/settings';
    final id = query['source'];
    return id == null
        ? '/'
        : Uri(
            path: source(id),
            queryParameters: {
              if (query['query'] != null || query['q'] != null)
                'query': query['query'] ?? query['q']!,
              if (query['tab'] == 'ranking') 'entry': 'ranking',
            },
          ).toString();
  }
  if (path.startsWith('/remote/settings')) {
    return legacySourceRedirect(
          uri.replace(path: path.replaceFirst('/remote', '')),
        ) ??
        '/settings';
  }
  if (segments.length == 3 &&
      segments[0] == 'settings' &&
      segments[1] == 'sites') {
    return '${source(segments[2])}/settings';
  }
  if (path.startsWith('/settings/') &&
      !(segments.length == 2 &&
          HostSettingsSection.values.any((s) => s.name == segments[1]))) {
    return '/settings';
  }
  if (segments.length == 4 &&
      segments[0] == 'remote' &&
      segments[1] == 'creators') {
    return '${source(segments[2])}/creators/${Uri.encodeComponent(segments[3])}';
  }
  if (segments.length == 4 &&
      segments[0] == 'remote' &&
      segments[2] == 'series') {
    return '${source(segments[1])}/browse/series?id=${Uri.encodeQueryComponent(segments[3])}';
  }
  if (segments.length == 3 && segments[0] == 'remote') {
    return '${source(segments[1])}/works/${Uri.encodeComponent(segments[2])}';
  }
  if (segments.length == 2 && segments[0] == 'works') {
    return '${source('auto-gallery')}/works/${Uri.encodeComponent(segments[1])}';
  }
  if (segments.length == 2 && segments[0] == 'creators') {
    return '${source('auto-gallery')}/creators/${Uri.encodeComponent(segments[1])}';
  }
  const entries = {
    'gallery': 'home',
    'discover': 'home',
    'creators': 'creators',
    'favorites': 'favorites',
    'activity': 'activity',
  };
  if (segments.length == 1 && entries.containsKey(path.substring(1))) {
    if (path == '/gallery' && query['creator_id'] != null) {
      return Uri(
        path: '${source('auto-gallery')}/browse/creatorWorks',
        queryParameters: {
          'id': query['creator_id']!,
          if (query['query'] != null) 'query': query['query']!,
        },
      ).toString();
    }
    return Uri(
      path: source('auto-gallery'),
      queryParameters: {
        'entry': entries[path.substring(1)]!,
        if (query['tag'] != null) 'tag': query['tag']!,
        if (query['query'] != null) 'query': query['query']!,
      },
    ).toString();
  }
  return null;
}

GoRoute _sourceRoute({
  required String path,
  required Widget Function(BuildContext, GoRouterState) builder,
}) => GoRoute(
  path: path,
  builder: (context, state) => SourceSessionHost(
    state.pathParameters['instance']!,
    builder(context, state),
    key: ValueKey(state.pathParameters['instance']),
  ),
);

GoRoute _primaryRoute(String path, {String? section}) => GoRoute(
  path: path,
  pageBuilder: (context, state) {
    final instance = state.pathParameters['instance'];
    // Declarative root destinations share a page. Imperative pushes retain the
    // unique key assigned by go_router, including pushes above an existing root.
    final key = state.pageKey.value == state.fullPath
        ? ValueKey('primary:${instance ?? 'host'}')
        : state.pageKey;
    return NoTransitionPage<void>(
      key: key,
      child: instance == null
          ? HostPrimaryPages(
              path: state.uri.path,
              parameters: state.uri.queryParameters,
            )
          : SourceSessionHost(
              instance,
              SourcePrimaryPages(
                instanceId: instance,
                section: section,
                parameters: state.uri.queryParameters,
              ),
              key: ValueKey(instance),
            ),
    );
  },
);

/// Called only once the privacy gate and router are ready. A push keeps the
/// underlying branch URI, so inspect the top page before opening the inbox.
void openCreatorMessages(GoRouter router) {
  if (router.routerDelegate.currentConfiguration.isNotEmpty &&
      router.state.uri.path == '/messages') {
    return;
  }
  router.push<void>('/messages');
}

Page<void> _searchTransitionPage(
  BuildContext context,
  GoRouterState state,
  Widget child,
) {
  final reduced = MediaQuery.disableAnimationsOf(context);
  return CustomTransitionPage<void>(
    key: state.pageKey,
    child: child,
    transitionDuration: reduced
        ? Duration.zero
        : WowDesignTokens.standardMotion,
    reverseTransitionDuration: reduced
        ? Duration.zero
        : WowDesignTokens.standardReverseMotion,
    transitionsBuilder: (context, animation, _, page) =>
        wowPageTransition(context, animation, page),
  );
}

final routerProvider = Provider<GoRouter>((ref) {
  final router = GoRouter(
    initialLocation: '/',
    observers: [ref.read(sourceSessionObserverProvider)],
    redirect: (context, state) => legacySourceRedirect(state.uri),
    routes: [
      GoRoute(
        path: '/image-search',
        builder: (_, _) => const ImageSearchHomeScreen(),
      ),
      GoRoute(
        path: '/image-search/services',
        builder: (_, _) => const ImageSearchServicesScreen(),
      ),
      GoRoute(
        path: '/search',
        redirect: (_, state) => state.uri.queryParameters['instance'] == null
            ? null
            : sourceSearchPath(
                state.uri.queryParameters['instance']!,
                {...state.uri.queryParameters}..remove('instance'),
              ),
        pageBuilder: (context, state) => _searchTransitionPage(
          context,
          state,
          GlobalSearchScreen(
            initialInstance: state.uri.queryParameters['instance'],
            initialQuery: state.uri.queryParameters['query'],
          ),
        ),
      ),
      _primaryRoute('/'),
      _primaryRoute('/sources/:instance'),
      _primaryRoute('/sources/:instance/local', section: 'local'),
      _primaryRoute('/sources/:instance/settings', section: 'settings'),
      _sourceRoute(
        path: '/sources/:instance/settings/:section',
        builder: (context, state) => SourceSettings(
          state.pathParameters['instance']!,
          key: ValueKey(state.uri.path),
          section: state.pathParameters['section'],
        ),
      ),
      _sourceRoute(
        path: '/sources/:instance/history',
        builder: (context, state) => Consumer(
          builder: (context, ref, _) => ref
              .watch(sourceRegistryProvider)
              .when(
                data: (registry) => GalleryLibrary(
                  registry,
                  state.pathParameters['instance']!,
                  section: GalleryLibrarySection.history,
                ),
                loading: () => const Scaffold(
                  body: Center(child: CircularProgressIndicator()),
                ),
                error: (error, _) => Scaffold(body: SourceFailure(error)),
              ),
        ),
      ),
      _sourceRoute(
        path: '/sources/:instance/local-tags',
        builder: (context, state) => Consumer(
          builder: (context, ref, _) => ref
              .watch(sourceRegistryProvider)
              .when(
                data: (registry) => GalleryLibrary(
                  registry,
                  state.pathParameters['instance']!,
                  section: GalleryLibrarySection.tags,
                ),
                loading: () => const Scaffold(
                  body: Center(child: CircularProgressIndicator()),
                ),
                error: (error, _) => Scaffold(body: SourceFailure(error)),
              ),
        ),
      ),
      _sourceRoute(
        path: '/sources/:instance/blocking',
        builder: (context, state) => Consumer(
          builder: (context, ref, _) => ref
              .watch(sourceRegistryProvider)
              .when(
                data: (registry) => GalleryLibrary(
                  registry,
                  state.pathParameters['instance']!,
                  section: GalleryLibrarySection.blocking,
                ),
                loading: () => const Scaffold(
                  body: Center(child: CircularProgressIndicator()),
                ),
                error: (error, _) => Scaffold(body: SourceFailure(error)),
              ),
        ),
      ),
      GoRoute(
        path: '/sources/:instance/works/:id',
        pageBuilder: (context, state) {
          final data = state.extra is GalleryDetailRouteData
              ? state.extra as GalleryDetailRouteData
              : null;
          final child = SourceSessionHost(
            state.pathParameters['instance']!,
            data?.openFeed == true || data?.openPlayer == true
                ? GalleryVideoFlow(
                    WorkRef(
                      state.pathParameters['instance']!,
                      state.pathParameters['id']!,
                    ),
                    data!,
                  )
                : SourceWorkDetail(
                    WorkRef(
                      state.pathParameters['instance']!,
                      state.pathParameters['id']!,
                    ),
                    key: ValueKey(
                      '${state.pathParameters['instance']}/${state.pathParameters['id']}',
                    ),
                    returnToPlayer: data?.returnToPlayer ?? false,
                    onOpened: state.extra is InboxDetailReceipt
                        ? (state.extra as InboxDetailReceipt).opened
                        : null,
                    sequence: state.extra is GalleryDetailRouteData
                        ? (state.extra as GalleryDetailRouteData).sequence
                        : state.extra is GalleryWorkSequence
                        ? state.extra as GalleryWorkSequence
                        : null,
                    preview: state.extra is GalleryDetailRouteData
                        ? (state.extra as GalleryDetailRouteData).preview
                        : null,
                    transition: data?.transition,
                    initialAssetId: data?.initialAssetId,
                    videoHandoff: data?.videoHandoff,
                    episodeDirectory: data?.episodeDirectory,
                    playSelectedEpisode: data?.playSelectedEpisode ?? false,
                  ),
            key: ValueKey(state.pathParameters['instance']),
          );
          final transition = data?.transition;
          final player = data?.openFeed == true || data?.openPlayer == true;
          return CustomTransitionPage<void>(
            key: state.pageKey,
            child: child,
            transitionDuration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : player
                ? WowDesignTokens.fastMotion
                : WowDesignTokens.sharedElementMotion,
            reverseTransitionDuration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : player
                ? WowDesignTokens.fastMotion
                : WowDesignTokens.sharedElementMotion,
            transitionsBuilder: (_, animation, _, child) =>
                GalleryDetailTransitionSurface(
                  animatePreview: !player,
                  transition: transition,
                  animation: animation,
                  child: child,
                ),
          );
        },
      ),
      GoRoute(
        path: '/sources/:instance/creators/:id',
        pageBuilder: (context, state) {
          final instance = state.pathParameters['instance']!;
          final preview = state.extra is CreatorRoutePreview
              ? state.extra as CreatorRoutePreview
              : null;
          final reduced = MediaQuery.disableAnimationsOf(context);
          return CustomTransitionPage<void>(
            key: state.pageKey,
            transitionDuration: reduced
                ? Duration.zero
                : WowDesignTokens.sharedElementMotion,
            reverseTransitionDuration: reduced
                ? Duration.zero
                : WowDesignTokens.standardReverseMotion,
            transitionsBuilder: (context, animation, _, page) =>
                wowPageTransition(context, animation, page),
            child: SourceSessionHost(
              instance,
              SourceCreator(
                CreatorRef(instance, state.pathParameters['id']!),
                preview: preview,
              ),
              key: ValueKey(instance),
            ),
          );
        },
      ),
      GoRoute(
        path: '/sources/:instance/search',
        pageBuilder: (context, state) {
          final instance = state.pathParameters['instance']!;
          return _searchTransitionPage(
            context,
            state,
            SourceSessionHost(
              instance,
              SourceSearchScreen(
                instance,
                parameters: state.uri.queryParameters,
                autoSubmit:
                    state.uri.queryParameters['query']?.isNotEmpty == true,
              ),
              key: ValueKey(instance),
            ),
          );
        },
      ),
      GoRoute(
        path: '/sources/:instance/browse/:operation',
        redirect: (_, state) => state.pathParameters['operation'] == 'search'
            ? sourceSearchPath(
                state.pathParameters['instance']!,
                state.uri.queryParameters,
              )
            : null,
        pageBuilder: (context, state) {
          final instance = state.pathParameters['instance']!;
          return MaterialPage<void>(
            key: state.pageKey,
            child: SourceSessionHost(
              instance,
              SourceBrowser(
                key: ValueKey(state.uri.toString()),
                instanceId: instance,
                operation: state.pathParameters['operation']!,
                title: state.extra is String ? state.extra as String : null,
                parameters: state.uri.queryParameters,
              ),
              key: ValueKey(instance),
            ),
          );
        },
      ),
      GoRoute(path: '/messages', builder: (_, __) => const CreatorMessages()),
      GoRoute(
        path: '/messages/settings',
        builder: (_, __) => const CreatorAlertSettings(),
      ),
      _primaryRoute('/creator-library'),
      GoRoute(
        path: '/creator-library/:id',
        builder: (context, state) => MixedCreatorScreen(
          state.pathParameters['id']!,
          key: ValueKey(state.pathParameters['id']),
        ),
      ),
      GoRoute(
        path: '/local-favorites',
        redirect: (_, __) => '/library?starred=true',
      ),
      _primaryRoute('/library'),
      _primaryRoute('/downloads'),
      _primaryRoute('/settings'),
      GoRoute(
        path: '/settings/:section',
        builder: (context, state) => HostSettings(
          section: HostSettingsSection.values.firstWhere(
            (s) => s.name == state.pathParameters['section'],
          ),
        ),
      ),
      GoRoute(
        path: '/plugins',
        builder: (context, state) => const PluginManager(),
      ),
      GoRoute(path: '/:legacy', builder: (context, state) => const HostHome()),
      GoRoute(
        path: '/:legacy/:section',
        builder: (context, state) => const HostHome(),
      ),
      GoRoute(
        path: '/:legacy/:section/:id',
        builder: (context, state) => const HostHome(),
      ),
      GoRoute(
        path: '/:legacy/:section/:source/:id',
        builder: (context, state) => const HostHome(),
      ),
    ],
    errorBuilder: (context, state) => Scaffold(
      appBar: AppBar(title: Text(ht('hPageUnavailable568'))),
      body: Center(
        child: FilledButton(
          onPressed: () => context.go('/'),
          child: Text(ht('hReturnHome196')),
        ),
      ),
    ),
  );
  ref.onDispose(router.dispose);
  return router;
});
