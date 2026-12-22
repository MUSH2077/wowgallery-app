import 'dart:convert';
import 'package:wowgallery/shared/widgets/wow_toast.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:wowgallery/core/host_strings.dart';
import 'package:wowgallery/core/preference_store.dart';
import 'package:wowgallery/core/preferences.dart';
import 'package:wowgallery/features/source_host/host_settings.dart';
import 'package:wowgallery/features/source_host/download_file_name_setting.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/source_store.dart';
import '../core/preferences_commit_test.dart' show ControlledPreferences;
import 'source_host_test.dart' show FixtureRegistry;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ControlledPreferences storage;
  late SharedPreferences prefs;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    storage = ControlledPreferences();
    SharedPreferencesStorePlatform.instance = storage;
    prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      'wowgallery_preferences_local_v1',
      jsonEncode(loadLocalAppPreferences(prefs).toJson()),
    );
  });
  for (final language in ['en', 'zh']) {
    testWidgets(
      'failed setting keeps confirmed selection and unsaved input ($language)',
      (tester) async {
        HostStrings.locale = Locale(language);
        addTearDown(() => HostStrings.locale = const Locale('zh'));
        final registry = FixtureRegistry(
          SourceStore(
            prefs,
            SourceSecrets(
              read: (_) async => null,
              write: (_, _) async {},
              delete: (_) async {},
            ),
          ),
        );
        final container = ProviderContainer(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            sourceRegistryProvider.overrideWith((ref) async => registry),
          ],
        );
        addTearDown(container.dispose);
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              home: HostSettings(section: HostSettingsSection.downloads),
            ),
          ),
        );
        await tester.pumpAndSettle();
        storage.rejectKey = 'wowgallery_preferences_local_v1';
        await tester.tap(find.byType(DropdownButtonFormField<int>));
        await tester.pumpAndSettle();
        await tester.tap(find.text('4').last);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(container.read(localPreferencesProvider).downloadConcurrency, 2);
        expect(find.text(ht('hOpsPreferenceFailed')), findsOneWidget);
        expect(
          tester
              .widget<DropdownButtonFormField<int>>(
                find.byType(DropdownButtonFormField<int>),
              )
              .initialValue,
          2,
        );
        expect(
          tester
              .state<FormFieldState<int>>(
                find.byType(DropdownButtonFormField<int>),
              )
              .value,
          2,
        );
        expect(tester.takeException(), isNull);
        hideWowToast();
        await tester.pumpAndSettle();
        final setting = find.byKey(const ValueKey('download-filename-setting'));
        await tester.ensureVisible(setting);
        await tester.tap(setting);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('download-template-input')),
          'pending_{title}',
        );
        storage.rejectKey = 'wowgallery_preferences_local_v1';
        await tester.tap(find.byKey(const ValueKey('download-template-save')));
        await tester.pumpAndSettle();
        expect(find.byType(DownloadFileNameEditor), findsOneWidget);
        expect(find.text('pending_{title}'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(DownloadFileNameEditor),
            matching: find.text(ht('hOpsPreferenceFailed')),
          ),
          findsOneWidget,
        );
        expect(
          container.read(localPreferencesProvider).downloadFileNameTemplate,
          '{source}_{workId}_{page}',
        );
        await tester.tap(find.byKey(const ValueKey('download-template-save')));
        await tester.pumpAndSettle();
        expect(find.byType(DownloadFileNameEditor), findsNothing);
        expect(
          container.read(localPreferencesProvider).downloadFileNameTemplate,
          'pending_{title}',
        );
      },
      timeout: const Timeout(Duration(seconds: 30)),
    );
  }
}
