import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/core/host_strings.dart';
import 'package:wowgallery/features/source_host/download_file_name_setting.dart';

Widget _largeText(BuildContext context, Widget? child) => MediaQuery(
  data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(2)),
  child: child!,
);
void _smallScreen(WidgetTester tester) {
  tester.view.physicalSize = const Size(320, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void main({Future<void> Function(WidgetTester, String)? capture}) {
  for (final language in ['en', 'zh']) {
    testWidgets(
      'template validation previews variables and keyboard save ($language)',
      (tester) async {
        _smallScreen(tester);
        HostStrings.locale = Locale(language);
        addTearDown(() => HostStrings.locale = const Locale('zh'));
        var calls = 0;
        String? saved;
        await tester.pumpWidget(
          MaterialApp(
            builder: _largeText,
            home: Scaffold(
              body: DownloadFileNameSetting(
                template: '{source}_{workId}_{page}',
                save: (value) async {
                  calls++;
                  saved = value;
                },
              ),
            ),
          ),
        );
        await tester.tap(
          find.byKey(const ValueKey('download-filename-setting')),
        );
        await tester.pumpAndSettle();
        expect(find.text('sample_12345_1.jpg'), findsOneWidget);
        expect(find.text('sample_12345_7.png'), findsOneWidget);
        expect(find.text('sample_12345_3.mp4'), findsOneWidget);
        await capture?.call(tester, 'download_template_${language}_previews');
        await tester.enterText(
          find.byKey(const ValueKey('download-template-input')),
          '{unknown}',
        );
        await tester.pump();
        expect(find.text(ht('hDownloadTemplateUnknown')), findsOneWidget);
        expect(
          tester
              .widget<FilledButton>(
                find.byKey(const ValueKey('download-template-save')),
              )
              .onPressed,
          isNull,
        );
        expect(calls, 0);
        await tester.enterText(
          find.byKey(const ValueKey('download-template-input')),
          'prefix_',
        );
        await tester.ensureVisible(find.widgetWithText(ActionChip, '{page}'));
        await tester.tap(find.widgetWithText(ActionChip, '{page}'));
        await tester.pumpAndSettle();
        expect(find.text('prefix_1.jpg'), findsOneWidget);
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        expect(calls, 1);
        expect(saved, 'prefix_{page}');
        expect(find.byType(DownloadFileNameEditor), findsNothing);
      },
    );

    testWidgets(
      'unsaved template supports cancel keep editing and system back ($language)',
      (tester) async {
        _smallScreen(tester);
        HostStrings.locale = Locale(language);
        addTearDown(() => HostStrings.locale = const Locale('zh'));
        var calls = 0;
        await tester.pumpWidget(
          MaterialApp(
            builder: _largeText,
            home: Scaffold(
              body: DownloadFileNameSetting(
                template: '{title}',
                save: (_) async {
                  calls++;
                },
              ),
            ),
          ),
        );
        await tester.tap(
          find.byKey(const ValueKey('download-filename-setting')),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('download-template-input')),
          'draft_{title}',
        );
        await tester.tap(find.text(ht('hCancel393')).last);
        await tester.pumpAndSettle();
        expect(find.text(ht('hDownloadTemplateDiscard')), findsOneWidget);
        await tester.tap(find.text(ht('hDownloadTemplateKeepEditing')));
        await tester.pumpAndSettle();
        expect(find.text('draft_{title}'), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await tester.tap(find.text(ht('hDownloadTemplateDiscardAction')));
        await tester.pumpAndSettle();
        expect(find.byType(DownloadFileNameEditor), findsNothing);
        expect(calls, 0);
      },
    );
  }
}
