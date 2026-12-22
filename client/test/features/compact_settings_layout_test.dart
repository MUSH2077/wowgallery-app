import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/core/host_strings.dart';
import 'package:wowgallery/core/theme.dart';
import 'package:wowgallery/features/source_host/settings_summary.dart';
import 'package:wowgallery/features/source_host/mixed_participant_picker.dart';
import 'mixed_participant_picker_test.dart'
    show stateParticipants, stateCatalog;

void main() {
  for (final language in ['en', 'zh']) {
    for (final appearance in ['light', 'dark', 'black']) {
      for (final size in [const Size(320, 640), const Size(800, 360)]) {
        testWidgets('$language $appearance ${size.width} at double text', (
          tester,
        ) async {
          HostStrings.locale = Locale(language);
          addTearDown(() => HostStrings.locale = const Locale('zh'));
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          await tester.pumpWidget(
            MaterialApp(
              theme: appearance == 'light'
                  ? buildLightTheme()
                  : buildDarkTheme(amoled: appearance == 'black'),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(2)),
                child: child!,
              ),
              home: Scaffold(
                body: SingleChildScrollView(
                  child: Column(
                    children: [
                      SettingsMetrics([
                        (label: ht('hOpsWorks'), value: '12,345', onTap: null),
                        (
                          label: ht('hOpsCreators'),
                          value: '1,200',
                          onTap: null,
                        ),
                      ]),
                      MixedParticipantPicker(
                        creators: stateParticipants(),
                        catalog: stateCatalog(),
                        isSelected: (_, __) => false,
                        onChanged:
                            (_, __, ___, {required bool author}) async {},
                        onLink: (_, __) async {},
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
          await tester.enterText(
            find.byKey(const ValueKey('mixed-participant-search')),
            'Alpha',
          );
          await tester.pumpAndSettle();
          expect(find.text('External link'), findsNothing);
          expect(find.textContaining(ht('hOpsSignInRequired')), findsOneWidget);
          expect(find.textContaining(ht('hOpsSourceDisabled')), findsOneWidget);
          expect(
            find.textContaining(ht('hMixedPendingConfirmation')),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
        });
      }
    }
  }
}
