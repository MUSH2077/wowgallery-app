import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/core/host_strings.dart';
import 'package:wowgallery/features/source_host/source_settings.dart';
import 'package:wowgallery/features/source_host/source_qr_login.dart';
import 'package:wowgallery/l10n/app_localizations.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/source_store.dart';
import 'package:wowgallery/plugins/source_auth.dart';
import 'source_auth_settings_test.dart' show AuthRegistry;

class LoginMethodsRegistry extends AuthRegistry {
  LoginMethodsRegistry(super.store);
  final requests = <String>[];
  @override
  Future<Map<String, dynamic>> descriptor(
    String id, {
    bool status = true,
  }) async => {
    'operations': ['beginAuth', 'completeAuth'],
    'auth': {
      'kind': 'webview',
      'label': 'Test login',
      'methods': [
        {'id': 'qrcode', 'label': 'QR code', 'icon': 'qrcode'},
        {'id': 'cookie', 'label': 'Cookie', 'icon': 'key'},
        {'id': 'web', 'label': 'Website', 'icon': 'web'},
      ],
    },
  };
  @override
  Future<SourcePackage> package(String id) async => SourcePackage(
    PluginManifest.fromJson({
      'id': 'sample',
      'name': 'Sample',
      'version': '1.0.0',
      'sdkMajor': 1,
      'sdk': {'min': '1.20.0', 'maxExclusive': '2.0.0'},
      'publisher': 'test',
      'entry': 'main.dart',
      'requiredHostCapabilities': ['auth.methods', 'auth.qr'],
      'permissions': ['auth', 'http'],
      'domains': ['example.com'],
    }),
    '',
  );
  @override
  Future<Map<String, dynamic>> call(
    String id,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  }) async {
    cancellation?.check();
    if (operation == 'describe') return descriptor(id);
    requests.add(operation);
    if (operation == 'beginAuth') {
      if (parameters['method'] == 'cookie') {
        return {
          'kind': 'form',
          'label': 'Cookie',
          'fields': [
            {'key': 'cookie', 'label': 'Session', 'secret': true},
          ],
        };
      }
      return {
        'kind': 'qr',
        'label': 'QR code',
        'url': 'https://example.com/confirm',
        'method': 'qrcode',
        'token': 'synthetic-token',
        'expiresIn': 180,
      };
    }
    if (operation == 'completeAuth') {
      throw const PluginExecutionException('Waiting', code: 'auth_pending');
    }
    throw StateError(operation);
  }
}

void main() {
  Future<LoginMethodsRegistry> fixture() async {
    SharedPreferences.setMockInitialValues({});
    final registry = LoginMethodsRegistry(
      SourceStore(
        await SharedPreferences.getInstance(),
        SourceSecrets(
          read: (_) async => null,
          write: (_, __) async {},
          delete: (_) async {},
        ),
      ),
    );
    await registry.store.save(
      const SourceInstance(
        id: 'sample.one',
        pluginId: 'sample',
        name: 'Sample',
      ),
    );
    return registry;
  }

  testWidgets(
    'QR confirmation refuses cleartext URLs before rendering or polling',
    (tester) async {
      final registry = await fixture();
      final flow = await SourceAuthentication(
        registry,
      ).begin('sample.one', method: 'qrcode');
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRegistryProvider.overrideWith((ref) async => registry),
          ],
          child: MaterialApp(
            home: SourceQrLogin('sample.one', {
              ...flow,
              'url': 'http://example.com/confirm',
            }),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(QrImageView), findsNothing);
      expect(registry.requests, ['beginAuth']);
      expect(find.textContaining('来源请求地址无效'), findsOneWidget);
    },
  );
  testWidgets(
    'QR created while paused waits for foreground and stops after disposal',
    (tester) async {
      final registry = await fixture();
      final flow = await SourceAuthentication(
        registry,
      ).begin('sample.one', method: 'qrcode');
      final binding = tester.binding;
      // Live Android pumping needs a warm-up frame while lifecycle scheduling
      // is paused. This draws the fixture without resuming the app or polling.
      void schedulePausedFrame([Duration delay = Duration.zero]) {
        if (binding is LiveTestWidgetsFlutterBinding) {
          Timer(delay, binding.scheduleWarmUpFrame);
        }
      }

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      addTearDown(
        () => binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed),
      );
      schedulePausedFrame();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRegistryProvider.overrideWith((ref) async => registry),
          ],
          child: MaterialApp(home: SourceQrLogin('sample.one', flow)),
        ),
      );
      schedulePausedFrame();
      await tester.pump();
      schedulePausedFrame(const Duration(seconds: 5));
      await tester.pump(const Duration(seconds: 5));
      expect(registry.requests, ['beginAuth']);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(registry.requests, ['beginAuth', 'completeAuth']);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 4));
      expect(registry.requests, ['beginAuth', 'completeAuth']);
    },
  );
  for (final language in ['zh', 'en']) {
    testWidgets(
      'login choices, secret form and cancellable QR at 320dp / 2x in $language',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 1000);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        SharedPreferences.setMockInitialValues({});
        final registry = LoginMethodsRegistry(
          SourceStore(
            await SharedPreferences.getInstance(),
            SourceSecrets(
              read: (_) async => null,
              write: (_, __) async {},
              delete: (_) async {},
            ),
          ),
        );
        await registry.store.save(
          const SourceInstance(
            id: 'sample.one',
            pluginId: 'sample',
            name: 'Sample',
          ),
        );
        HostStrings.locale = Locale(language);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sourceRegistryProvider.overrideWith((ref) async => registry),
            ],
            child: MaterialApp(
              locale: Locale(language),
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(2)),
                child: child!,
              ),
              home: const SourceSettings('sample.one', section: 'account'),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        for (final (method, icon) in [
          ('qrcode', Icons.qr_code_scanner),
          ('web', Icons.language),
          ('cookie', Icons.key_outlined),
        ]) {
          final button = find.byKey(ValueKey('source-login-method:$method'));
          expect(button, findsOneWidget);
          expect(tester.widget(button), isA<FilledButton>());
          expect(
            find.descendant(of: button, matching: find.byIcon(icon)),
            findsOneWidget,
          );
        }
        expect(find.byType(BottomSheet), findsNothing);
        expect(find.text('Test login'), findsNothing);
        expect(registry.requests, isEmpty);
        final cookie = find.byKey(const ValueKey('source-login-method:cookie'));
        await tester.ensureVisible(cookie);
        await tester.pumpAndSettle();
        await tester.tap(cookie);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(
          tester.widget<TextField>(find.byType(TextField).last).obscureText,
          true,
        );
        await tester.tap(find.text(language == 'en' ? 'Cancel' : '取消'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        final qr = find.byKey(const ValueKey('source-login-method:qrcode'));
        await tester.ensureVisible(qr);
        await tester.pumpAndSettle();
        await tester.tap(qr);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.byType(SourceQrLogin), findsOneWidget);
        await tester.scrollUntilVisible(
          find.text('Waiting'),
          250,
          scrollable: find
              .descendant(
                of: find.byType(SourceQrLogin),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tester.pump();
        expect(find.text('Waiting'), findsOneWidget);
        expect(
          registry.requests.where((r) => r == 'completeAuth'),
          hasLength(1),
        );
        await tester.tap(find.byType(BackButton));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        final count = registry.requests.length;
        await tester.pump(const Duration(seconds: 4));
        expect(registry.requests.length, count);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
