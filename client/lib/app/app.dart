import '../core/host_updates.dart';
import '../core/visual_quality_tier.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/router.dart';
import '../core/theme.dart';
import '../shared/widgets/host_action_theme.dart';
import '../shared/widgets/shaders/wow_2d_shaders.dart';
import '../core/network/system_proxy.dart';
import '../core/dynamic_color.dart';
import '../plugins/source_auth.dart';
import '../plugins/source_registry.dart';
import '../plugins/source_user_backup.dart';
import '../core/preferences.dart';
import '../core/localization.dart';
import '../core/host_strings.dart';
import '../l10n/app_localizations.dart';
import '../plugins/platform_bridge.dart' show sourcePlatformChannel;
import '../features/source_host/source_branding.dart';
import '../features/source_host/privacy_settings.dart';
import '../features/source_host/gallery_video.dart' show GalleryPlaybackWindows;

class WowGalleryApp extends ConsumerStatefulWidget {
  const WowGalleryApp({super.key});

  @override
  ConsumerState<WowGalleryApp> createState() => _WowGalleryAppState();
}

class _WowGalleryAppState extends ConsumerState<WowGalleryApp>
    with WidgetsBindingObserver {
  GoRouter? _router;
  bool _routeRefreshPending = false;
  String? _brandInstance;
  Object? _hostInputs, _themeInputs;
  late ThemeData _light, _dark, _hostLight, _hostDark;

  String? _instanceFor(GoRouter router) {
    final segments =
        (router.routerDelegate.currentConfiguration.isEmpty
                ? router.routeInformationProvider.value.uri
                : router.state.uri)
            .pathSegments;
    return segments.length >= 2 && segments.first == 'sources'
        ? segments[1]
        : null;
  }

  String? _nativeLocale;
  SourceUserBackup? _sourceBackup;
  SourceRegistry? _sourceRegistry;

  void _routeChanged() {
    if (_routeRefreshPending) return;
    _routeRefreshPending = true;
    // The initial route can settle while MaterialApp is building its child.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _routeRefreshPending = false;
      if (mounted && _instanceFor(_router!) != _brandInstance) {
        setState(() {});
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        unawaited(ref.read(hostUpdatesProvider).onForeground());
      }
    });
    ref.listenManual(sourceRegistryProvider, (_, next) {
      _sourceBackup?.setForeground(false);
      _sourceRegistry?.setCreatorMappingForeground(false);
      final registry = _sourceRegistry = next.asData?.value;
      final foreground =
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
      registry?.setCreatorMappingForeground(foreground);
      _sourceBackup = registry == null
          ? null
          : ref.read(sourceUserBackupProvider(registry));
      _sourceBackup?.setForeground(foreground);
    }, fireImmediately: true);
  }

  @override
  void dispose() {
    _router?.routerDelegate.removeListener(_routeChanged);
    WidgetsBinding.instance.removeObserver(this);
    _sourceBackup?.setForeground(false);
    _sourceRegistry?.setCreatorMappingForeground(false);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final foreground = state == AppLifecycleState.resumed;
    _sourceBackup?.setForeground(foreground);
    _sourceRegistry?.setCreatorMappingForeground(foreground);
    if (state == AppLifecycleState.resumed) {
      unawaited(SystemProxyManager.instance.refresh());
      unawaited(ref.read(hostUpdatesProvider).onForeground());
    } else {
      ref.read(hostUpdatesProvider).onBackground();
    }
  }

  @override
  void didChangeLocales(List<Locale>? locales) {
    ref.invalidate(effectiveLocaleProvider);
  }

  @override
  Widget build(BuildContext context) {
    final router = ref.watch(routerProvider);
    if (_router != router) {
      _router?.routerDelegate.removeListener(_routeChanged);
      _router = router;
      router.routerDelegate.addListener(_routeChanged);
    }
    final preferences = ref.watch(localPreferencesProvider);
    final locale = ref.watch(effectiveLocaleProvider);
    HostStrings.locale = locale;
    final localeCode = uiLocaleCode(locale);
    if (_nativeLocale != localeCode) {
      _nativeLocale = localeCode;
      unawaited(_updateNativeLocale(localeCode));
    }
    final dynamicAccent = preferences.fixedAccent != 0
        ? Color(preferences.fixedAccent)
        : preferences.dynamicColor
        ? ref.watch(dynamicAccentProvider).asData?.value
        : null;
    final themeMode = switch (preferences.theme) {
      WowThemePreference.system => ThemeMode.system,
      WowThemePreference.light ||
      WowThemePreference.paper ||
      WowThemePreference.darkroom => ThemeMode.light,
      WowThemePreference.dark ||
      WowThemePreference.amoled ||
      WowThemePreference.deepDarkroom => ThemeMode.dark,
    };

    final instance = _brandInstance = _instanceFor(router);
    final brand = instance == null
        ? null
        : ref.watch(sourceBrandingProvider(instance)).asData?.value;
    final grey = preferences.theme == WowThemePreference.darkroom;
    final deep = preferences.theme == WowThemePreference.deepDarkroom;
    final accent = dynamicAccent ?? (grey || deep ? darkroomAccent : wowAccent);
    final paper = preferences.theme == WowThemePreference.paper;
    final amoled = preferences.theme == WowThemePreference.amoled;
    // Recreating equal-looking theme extensions notifies even retained panes.
    // Key by the actual palette, including overrides within the same instance.
    final inputs = (
      accent,
      paper,
      amoled,
      grey,
      deep,
      brand?.color,
      brand?.light.foreground,
      brand?.light.background,
      brand?.dark.foreground,
      brand?.dark.background,
    );
    // A source route changes its own palette, never the host palette below it.
    if (_hostInputs != (accent, paper, amoled, grey, deep)) {
      _hostInputs = (accent, paper, amoled, grey, deep);
      _hostLight = grey
          ? buildDarkroomTheme(accent: accent)
          : paper
          ? buildPaperTheme(accent: accent)
          : buildLightTheme(accent: accent);
      _hostDark = deep
          ? buildDarkroomTheme(deep: true, accent: accent)
          : buildDarkTheme(amoled: amoled, accent: accent);
    }
    if (inputs != _themeInputs) {
      _light = applySourceBranding(_hostLight, brand);
      _dark = applySourceBranding(_hostDark, brand);
      _themeInputs = inputs;
    }
    return MaterialApp.router(
      title: 'WowGallery',
      locale: locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      theme: _light,
      darkTheme: _dark,
      themeMode: themeMode,
      routerConfig: router,
      builder: (context, child) => HostTheme(
        data: Theme.of(context).brightness == Brightness.dark
            ? _hostDark
            : _hostLight,
        child: AppPrivacyGuard(
          onMessages: () => openCreatorMessages(router),
          child: GalleryPlaybackWindows(
            child: SourceAuthLinks(
              router: router,
              child: Consumer(
                builder: (context, ref, _) => WowThemeReveal(
                  revision: preferences.theme,
                  tier: effectiveVisualQualityTier(context, ref),
                  child: child ?? const SizedBox.shrink(),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _updateNativeLocale(String locale) async {
    try {
      await sourcePlatformChannel.invokeMethod<void>('setUiLocale', {
        'locale': locale,
      });
    } on MissingPluginException {
      // The desktop preview and widget tests have no Android service.
    } on PlatformException catch (error) {
      _nativeLocale = null;
      debugPrint('Native locale update failed: ${error.code}');
    }
  }
}
