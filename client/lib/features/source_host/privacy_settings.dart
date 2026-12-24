import 'dart:async';
import 'dart:io';

import '../../plugins/creator_update_channel.dart';
import '../../plugins/creator_updates.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/host_strings.dart';
import '../../core/preferences.dart';
import '../../core/privacy_channel.dart';
import 'confirmed_settings_dropdown.dart';
import 'settings_location.dart';
import 'settings_search_catalog.dart';
import 'settings_template.dart';
import 'source_widgets.dart';
import '../../shared/widgets/wow_toast.dart';

class PrivacySettings extends ConsumerWidget {
  const PrivacySettings({super.key});

  String _timeoutLabel(int seconds) => switch (seconds) {
    0 => ht('hPrivacyAppLockTimeoutImmediate'),
    60 => ht('hPrivacyAppLockTimeout1Min'),
    300 => ht('hPrivacyAppLockTimeout5Min'),
    _ => ht('hPrivacyAppLockTimeout15Min'),
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    HostStrings.bind(context);
    final preferences = ref.watch(localPreferencesProvider);

    Future<void> update(
      LocalAppPreferences Function(LocalAppPreferences) change,
    ) async {
      try {
        await ref.read(localPreferencesProvider.notifier).change(change);
      } catch (error) {
        if (context.mounted) {
          showWowToast(context, sourceError(error), tone: WowToastTone.error);
        }
      }
    }

    Future<void> toggleAppLock(bool enable) async {
      if (!enable) {
        await update((current) => current.copyWith(appLockEnabled: false));
        return;
      }
      final supported = await PrivacyChannel.canAuthenticate();
      if (!supported) {
        if (context.mounted) {
          showWowToast(
            context,
            ht('hPrivacyAppLockUnavailable'),
            tone: WowToastTone.error,
          );
        }
        return;
      }
      final authenticated = await PrivacyChannel.authenticate(
        title: ht('hPrivacyAppLockPromptTitle'),
        subtitle: ht('hPrivacyAppLockPromptSubtitle'),
      );
      if (!authenticated) {
        if (context.mounted) {
          showWowToast(
            context,
            ht('hPrivacyAppLockFailed'),
            tone: WowToastTone.error,
          );
        }
        return;
      }
      await update((current) => current.copyWith(appLockEnabled: true));
    }

    return SourceScaffold(
      title: ht('hPrivacy'),
      index: 4,
      showNavigation: false,
      body: SettingsPageBody(
        children: [
          SettingsGroup(
            hostSettingTitle('app.appLock'),
            children: [
              SettingAnchor(
                'app.appLock',
                child: SwitchListTile(
                  key: const ValueKey('privacy-app-lock'),
                  title: Text(hostSettingTitle('app.appLock')),
                  subtitle: Text(ht('hPrivacyAppLockHint')),
                  value: preferences.appLockEnabled,
                  onChanged: toggleAppLock,
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: SettingAnchor(
                  'app.appLockTimeout',
                  child: ConfirmedSettingsDropdown<int>(
                    key: const ValueKey('privacy-app-lock-timeout'),
                    value: preferences.appLockTimeoutSeconds,
                    decoration: InputDecoration(
                      labelText: hostSettingTitle('app.appLockTimeout'),
                    ),
                    items: [
                      for (final seconds
                          in LocalAppPreferences.appLockTimeoutOptions)
                        DropdownMenuItem(
                          value: seconds,
                          child: Text(_timeoutLabel(seconds)),
                        ),
                    ],
                    onChanged: (value) => update(
                      (current) =>
                          current.copyWith(appLockTimeoutSeconds: value),
                    ),
                  ),
                ),
              ),
            ],
          ),
          SettingsGroup(
            ht('hPrivacy'),
            children: [
              SettingAnchor(
                'app.secureScreen',
                child: SwitchListTile(
                  key: const ValueKey('privacy-secure-screen'),
                  title: Text(hostSettingTitle('app.secureScreen')),
                  subtitle: Text(ht('hPrivacySecureScreenHint')),
                  value: preferences.secureScreen,
                  onChanged: (value) async {
                    await update(
                      (current) => current.copyWith(secureScreen: value),
                    );
                    unawaited(PrivacyChannel.setSecureScreen(value));
                  },
                ),
              ),
              SettingAnchor(
                'app.incognitoMode',
                child: SwitchListTile(
                  key: const ValueKey('privacy-incognito-mode'),
                  title: Text(hostSettingTitle('app.incognitoMode')),
                  subtitle: Text(ht('hPrivacyIncognitoHint')),
                  value: preferences.incognitoMode,
                  onChanged: (value) => update(
                    (current) => current.copyWith(incognitoMode: value),
                  ),
                ),
              ),
              SettingAnchor(
                'app.doubleBackToExit',
                child: SwitchListTile(
                  key: const ValueKey('privacy-double-back-exit'),
                  title: Text(hostSettingTitle('app.doubleBackToExit')),
                  subtitle: Text(ht('hPrivacyDoubleBackExitHint')),
                  value: preferences.doubleBackToExit,
                  onChanged: (value) => update(
                    (current) => current.copyWith(doubleBackToExit: value),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class AppPrivacyGuard extends ConsumerStatefulWidget {
  const AppPrivacyGuard({
    required this.child,
    this.now = DateTime.now,
    this.onMessages,
    super.key,
  });

  final Widget child;
  final DateTime Function() now;
  final VoidCallback? onMessages;

  @override
  ConsumerState<AppPrivacyGuard> createState() => _AppPrivacyGuardState();
}

class _AppPrivacyGuardState extends ConsumerState<AppPrivacyGuard>
    with WidgetsBindingObserver {
  bool _locked = false;
  bool _authenticating = false;
  DateTime? _backgroundedAt;
  bool _pendingOpen = false;
  bool get _ready =>
      mounted &&
      !_locked &&
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  // An intent can arrive before the first frame or during authentication.
  // Consume it once, after the lifecycle observer has applied the lock.
  void _afterUnlock({bool refresh = false}) {
    if (widget.onMessages == null || !Platform.isAndroid) return;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!_ready) return;
      final open = await CreatorUpdateChannel.flag('consumeOpen');
      _pendingOpen = open || _pendingOpen;
      if (!_ready) return;
      if (_pendingOpen) {
        _pendingOpen = false;
        widget.onMessages!();
      }
      final updates = ref.read(creatorUpdatesProvider).asData?.value;
      if (updates == null) return;
      if (refresh) {
        await updates.reconcile();
        if (_ready) await updates.checkDue();
      } else if (open) {
        await updates.reload();
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.onMessages != null && Platform.isAndroid) {
      CreatorUpdateChannel.bridge.setMethodCallHandler((call) async {
        if (!mounted) return false;
        switch (call.method) {
          case 'open':
            _afterUnlock();
            return true;
          case 'cancel':
            ref.read(creatorUpdatesProvider).asData?.value?.cancelWorker();
            return true;
          case 'check':
            final service = await ref.read(creatorUpdatesProvider.future);
            if (!mounted || service == null) return false;
            return service.checkDue(
              background: true,
              run: call.arguments as int?,
            );
          default:
            return false;
        }
      });
      ref.read(creatorUpdatesProvider);
      _afterUnlock();
    }
    final initial = ref.read(localPreferencesProvider);
    unawaited(PrivacyChannel.setSecureScreen(initial.secureScreen));
    if (initial.appLockEnabled) {
      _locked = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _locked) unawaited(_promptUnlock());
      });
    }
    ref.listenManual(localPreferencesProvider, (previous, next) {
      if (previous?.secureScreen != next.secureScreen) {
        unawaited(PrivacyChannel.setSecureScreen(next.secureScreen));
      }
      if (!next.appLockEnabled && _locked && mounted) {
        setState(() => _locked = false);
        _afterUnlock(refresh: true);
      }
    });
  }

  @override
  void dispose() {
    if (widget.onMessages != null && Platform.isAndroid) {
      CreatorUpdateChannel.bridge.setMethodCallHandler(null);
    }
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final prefs = ref.read(localPreferencesProvider);
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      if (!_authenticating) {
        _backgroundedAt ??= widget.now();
      }
      return;
    }
    if (state == AppLifecycleState.resumed) {
      _afterUnlock(refresh: true);
      final backgroundedAt = _backgroundedAt;
      _backgroundedAt = null;
      if (!prefs.appLockEnabled || _locked || _authenticating) return;
      if (backgroundedAt == null) return;
      final elapsed = widget.now().difference(backgroundedAt).inSeconds;
      if (elapsed >= prefs.appLockTimeoutSeconds) {
        setState(() => _locked = true);
        unawaited(_promptUnlock());
      }
    }
  }

  Future<void> _promptUnlock() async {
    if (_authenticating || !mounted || !_locked) return;
    _authenticating = true;
    try {
      final ok = await PrivacyChannel.authenticate(
        title: ht('hPrivacyAppLockPromptTitle'),
        subtitle: ht('hPrivacyAppLockPromptSubtitle'),
      );
      if (mounted && ok) {
        setState(() => _locked = false);
        _afterUnlock(refresh: true);
      }
    } finally {
      _authenticating = false;
      _backgroundedAt = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Stack(
      fit: StackFit.expand,
      children: [
        ExcludeSemantics(
          excluding: _locked,
          child: ExcludeFocus(
            excluding: _locked,
            child: IgnorePointer(ignoring: _locked, child: widget.child),
          ),
        ),
        if (_locked)
          PopScope(
            canPop: false,
            child: Material(
              key: const ValueKey('app-privacy-lock-overlay'),
              color: theme.colorScheme.surface,
              child: SafeArea(
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 360),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.lock_outline,
                            size: 56,
                            color: theme.colorScheme.primary,
                          ),
                          const SizedBox(height: 20),
                          Text(
                            ht('hPrivacyAppLockLockedTitle'),
                            style: theme.textTheme.headlineSmall,
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            ht('hPrivacyAppLockLockedBody'),
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 24),
                          FilledButton.icon(
                            key: const ValueKey('app-privacy-unlock-button'),
                            onPressed: _promptUnlock,
                            icon: const Icon(Icons.fingerprint),
                            label: Text(ht('hPrivacyAppLockUnlock')),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
