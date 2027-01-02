import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wowgallery/core/host_strings.dart';
import 'package:wowgallery/features/source_host/action_surface_resolver.dart';
import 'package:wowgallery/features/source_host/external_entity_actions.dart';
import 'package:wowgallery/plugins/host_bridge.dart';
import 'package:wowgallery/plugins/platform_bridge.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/source_store.dart';

void main() {
  test('ActionSurfaceResolver demotes host-star out of primary tier', () {
    expect(
      ActionSurfaceResolver.defaultTierForId('host-star'),
      ActionTier.overflow,
    );
    expect(
      ActionSurfaceResolver.defaultTierForId('host-import'),
      ActionTier.primary,
    );
  });

  testWidgets(
    'GalleryWorkPeekActionBar excludes host-star and bottom share button',
    (tester) async {
      late Directory dir;
      late SourceRegistry registry;
      await tester.runAsync(() async {
        SharedPreferences.setMockInitialValues({});
        dir = await Directory.systemTemp.createTemp('peek-bar-');
        const paths = MethodChannel('plugins.flutter.io/path_provider');
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(paths, (_) async => dir.path);
        final secrets = <String, String>{};
        final store = SourceStore(
          await SharedPreferences.getInstance(),
          SourceSecrets(
            read: (k) async => secrets[k],
            write: (k, v) async => secrets[k] = v,
            delete: (k) async => secrets.remove(k),
          ),
        );
        registry = SourceRegistry(
          store,
          PluginPackages(
            dir,
            store.preferences,
            validate: (_) async {},
            bundled: const {},
          ),
          SourceHostBridge(
            store,
            platformCall: PlatformSourceBridge(store).call,
          ),
          PlatformSourceBridge(store),
          useHostPersistence: false,
        );
      });

      try {
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) {
                HostStrings.bind(context);
                return Scaffold(
                  body: Center(
                    child: GalleryWorkPeekActionBar(
                      registry: registry,
                      entity: null,
                      liveItems: GalleryEntityMenuItems([
                        GalleryEntityAction(
                          value: 'host-import',
                          icon: const Icon(Icons.photo_library_outlined),
                          label: '入库',
                        ),
                        GalleryEntityAction(
                          value: 'host-star',
                          icon: const Icon(Icons.star_outline),
                          label: '标星',
                        ),
                        GalleryEntityAction(
                          value: 'share',
                          icon: const Icon(Icons.share_outlined),
                          label: '分享',
                        ),
                        GalleryEntityAction(
                          value: 'download',
                          icon: const Icon(Icons.download_outlined),
                          label: '下载',
                        ),
                      ]),
                      onOpen: () {},
                      onSelected: (_) {},
                      onExternalAction: (_) {},
                    ),
                  ),
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byIcon(Icons.open_in_new), findsNothing);
        expect(find.byKey(const Key('card-preview-open')), findsNothing);
        expect(find.byIcon(Icons.photo_library_outlined), findsOneWidget);
        expect(find.byIcon(Icons.download_outlined), findsOneWidget);
        expect(find.byIcon(Icons.star_outline), findsNothing);
        expect(find.byIcon(Icons.share_outlined), findsNothing);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await registry.closePlayback();
          await registry.disposeCache();
          const paths = MethodChannel('plugins.flutter.io/path_provider');
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(paths, null);
          if (dir.existsSync()) await dir.delete(recursive: true);
        });
      }
    },
  );
}
