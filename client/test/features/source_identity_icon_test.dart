import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/source_branding.dart';
import 'package:wowgallery/features/source_host/source_identity_icon.dart';
import 'package:wowgallery/shared/images/source_icon_tint.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'source_host_test.dart' show fixture;

void main() {
  testWidgets(
    'effective source branding changes the icon and equal brands share decoded bytes without requests',
    (tester) async {
      final registry = await fixture();
      var brand = SourceBranding.fromJson({'color': '#0066FF'});
      final pixels = (40 * tester.view.devicePixelRatio).round();
      // Begin real isolate I/O outside the widget test's fake clock.
      await tester.runAsync(
        () => SourceIconCache.shared.image(0xff0066ff, pixels),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRegistryProvider.overrideWith((ref) async => registry),
            sourceBrandingProvider(
              'sample.one',
            ).overrideWith((ref) async => brand),
            sourceBrandingProvider(
              'sample.two',
            ).overrideWith((ref) async => brand),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: Row(
                children: [
                  SourceIdentityIcon('sample.one'),
                  SourceIdentityIcon('sample.two'),
                  SourceBrandMark('sample.one', icon: Icons.download_outlined),
                  SourceBrandBadge('sample.one', 'Site'),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pumpAndSettle();
      // Query by the identity's instance instead of the adjacent name/text.
      Uint8List iconBytes(String id) {
        final icon = find.byWidgetPredicate(
          (w) => w is SourceIdentityIcon && w.instanceId == id,
        );
        return (tester
                    .widget<Image>(
                      find.descendant(of: icon, matching: find.byType(Image)),
                    )
                    .image
                as MemoryImage)
            .bytes;
      }

      final blue = iconBytes('sample.one');
      expect(identical(blue, iconBytes('sample.two')), isTrue);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(Scaffold)),
      );
      brand = SourceBranding.fromJson({'color': '#B45309'});
      await tester.runAsync(
        () => SourceIconCache.shared.image(0xffb45309, pixels),
      );
      container.invalidate(sourceBrandingProvider('sample.one'));
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pumpAndSettle();
      expect(iconBytes('sample.one'), isNot(blue));
      expect(iconBytes('sample.two'), blue);
      expect(find.byIcon(Icons.download_outlined), findsOneWidget);
      expect(find.text('Site'), findsOneWidget);
      expect(registry.calls, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'missing branding shows original icon; disabled status is functional and 2x narrow rows fit',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(2)),
              child: child!,
            ),
            home: Scaffold(
              body: ListView(
                children: [
                  ListTile(
                    leading: const SourceIdentityIcon.branding(null),
                    title: const Text('Source / 来源'),
                  ),
                  ListTile(
                    leading: const SourceIdentityIcon.branding(
                      null,
                      enabled: false,
                    ),
                    title: const Text('Disabled / 已停用'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsNWidgets(2));
      expect(find.byIcon(Icons.pause_circle_filled), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
