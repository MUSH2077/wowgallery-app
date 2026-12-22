import 'dart:async';
import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:wowgallery/core/preference_store.dart';
import 'package:wowgallery/core/preferences.dart';
import 'package:wowgallery/core/network/system_proxy.dart';

const _document = 'wowgallery_preferences_local_v1';

class ControlledPreferences extends InMemorySharedPreferencesStore {
  ControlledPreferences() : super.empty();
  String? rejectKey;
  bool throws = false;
  bool Function(String, Object)? reject;
  Completer<void>? started, release;
  @override
  Future<bool> setValue(String type, String key, Object value) async {
    if (reject?.call(key, value) == true) return false;
    if (key == 'flutter.$rejectKey') {
      rejectKey = null;
      if (throws) throw StateError('Synthetic storage failure');
      return false;
    }
    if (key == 'flutter.$_document' && started != null) {
      final entered = started!;
      started = null;
      entered.complete();
      await release!.future;
    }
    return super.setValue(type, key, value);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SharedPreferences prefs;
  late ControlledPreferences storage;
  late ProviderContainer container;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    storage = ControlledPreferences();
    SharedPreferencesStorePlatform.instance = storage;
    prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _document,
      jsonEncode(loadLocalAppPreferences(prefs).toJson()),
    );
    container = ProviderContainer(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
    );
  });
  tearDown(() => container.dispose());

  test(
    'pending canonical save exposes only confirmed runtime values',
    () async {
      final controller = container.read(localPreferencesProvider.notifier);
      storage.started = Completer<void>();
      final entered = storage.started!;
      storage.release = Completer<void>();
      final saving = controller.change(
        (p) => p.copyWith(downloadConcurrency: 4),
      );
      await entered.future;
      expect(loadLocalAppPreferences(prefs).downloadConcurrency, 2);
      storage.release!.complete();
      await saving;
      expect(loadLocalAppPreferences(prefs).downloadConcurrency, 4);
    },
  );

  test(
    'legacy-only settings retain restart authority when compensation also fails',
    () async {
      await prefs.remove(_document);
      await prefs.setBool('wowgallery_remote_show_ai_badge', true);
      final before = container.read(localPreferencesProvider);
      storage.reject = (key, value) =>
          key == 'flutter.wowgallery_download_concurrency' ||
          key == 'flutter.wowgallery_remote_show_ai_badge' && value == true;
      await expectLater(
        container
            .read(localPreferencesProvider.notifier)
            .change(
              (p) => p.copyWith(showAiBadge: false, downloadConcurrency: 4),
            ),
        throwsA(isA<PartialLocalSaveFailure>()),
      );
      await prefs.reload();
      expect(loadLocalAppPreferences(prefs).toJson(), before.toJson());
      expect(
        container.read(localPreferencesProvider).toJson(),
        before.toJson(),
      );
    },
  );

  test('rapid changes merge against the latest confirmed settings', () async {
    final controller = container.read(localPreferencesProvider.notifier);
    storage.started = Completer<void>();
    final started = storage.started!;
    storage.release = Completer<void>();
    final first = controller.change(
      (current) => current.copyWith(downloadConcurrency: 4),
    );
    await started.future;
    final second = controller.change(
      (current) => current.copyWith(downloadWifiOnly: true),
    );
    storage.release!.complete();
    await Future.wait([first, second]);
    expect(container.read(localPreferencesProvider).downloadConcurrency, 4);
    expect(container.read(localPreferencesProvider).downloadWifiOnly, isTrue);
    await prefs.reload();
    expect(loadLocalAppPreferences(prefs).downloadConcurrency, 4);
    expect(loadLocalAppPreferences(prefs).downloadWifiOnly, isTrue);
  });

  test(
    'a rejected edit does not discard queued unrelated edits or proxy state',
    () async {
      final controller = container.read(localPreferencesProvider.notifier);
      storage.rejectKey = _document;
      final first = expectLater(
        controller.change((p) => p.copyWith(downloadConcurrency: 4)),
        throwsStateError,
      );
      final second = controller.change(
        (p) => p.copyWith(downloadWifiOnly: true),
      );
      final third = controller.change(
        (p) => p.copyWith(proxyMode: ProxyMode.direct),
      );
      await Future.wait([first, second, third]);
      expect(container.read(localPreferencesProvider).downloadConcurrency, 2);
      expect(container.read(localPreferencesProvider).downloadWifiOnly, isTrue);
      expect(
        container.read(localPreferencesProvider).proxyMode,
        ProxyMode.direct,
      );
      await prefs.reload();
      expect(loadLocalAppPreferences(prefs).downloadWifiOnly, isTrue);
      expect(loadLocalAppPreferences(prefs).proxyMode, ProxyMode.direct);
    },
  );

  test('same-field edits commit in invocation order', () async {
    final controller = container.read(localPreferencesProvider.notifier);
    await Future.wait([
      controller.change((p) => p.copyWith(downloadConcurrency: 4)),
      controller.change((p) => p.copyWith(downloadConcurrency: 1)),
      controller.change((p) => p.copyWith(downloadConcurrency: 3)),
    ]);
    await prefs.reload();
    expect(loadLocalAppPreferences(prefs).downloadConcurrency, 3);
  });

  for (final key in [_document, 'wowgallery_download_concurrency']) {
    for (final throws in [false, true]) {
      test(
        'failed setting write $key (throws=$throws) stays visible as failure and retries',
        () async {
          final before = container.read(localPreferencesProvider);
          storage.rejectKey = key;
          storage.throws = throws;
          await expectLater(
            container
                .read(localPreferencesProvider.notifier)
                .update(before.copyWith(downloadConcurrency: 4)),
            throwsA(anything),
          );
          expect(
            container.read(localPreferencesProvider).downloadConcurrency,
            2,
          );
          await prefs.reload();
          expect(loadLocalAppPreferences(prefs).downloadConcurrency, 2);
          await container
              .read(localPreferencesProvider.notifier)
              .update(before.copyWith(downloadConcurrency: 4));
          await prefs.reload();
          expect(loadLocalAppPreferences(prefs).downloadConcurrency, 4);
          expect(prefs.getInt('wowgallery_download_concurrency'), 4);
        },
      );
    }
  }
}
