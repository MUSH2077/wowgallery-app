import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/gallery_interactions.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_downloads.dart';
import '../features/source_host_test.dart' show FixtureRegistry, fixture;
import 'source_downloads_test.dart' show PausedQueue;

class _BookmarkRegistry extends FixtureRegistry {
  _BookmarkRegistry(super.store, this.mode);
  final String mode;
  late final spec = SourceDescription.fromJson({
    'operations': [
      'favorite',
      'follow',
      'interactionInfo',
      'resolveMedia',
      'getWork',
    ],
    'interactions': [
      if (mode != 'direct')
        {
          'scope': 'work',
          'id': 'favorite',
          'operation': 'favorite',
          'label': 'Favorite',
          'read': 'interactionInfo',
          'stateKey': 'isFavorite',
          'accountCredential': 'userId',
        },
    ],
  });
  @override
  SourceDescription? cachedDescription(String id) => spec;
  @override
  Future<SourceDescription> specification(
    String id, {
    PluginCancellation? cancellation,
  }) async => spec;
  @override
  Future<Map<String, dynamic>?> pendingInteraction(
    String a,
    String b,
    String c,
    String d,
  ) async => null;
  @override
  Future<Map<String, dynamic>> call(
    String id,
    String op,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  }) async {
    calls.add(op);
    if (op == 'interactionInfo') return {'isFavorite': mode == 'remove'};
    if (op == 'favorite') {
      if (mode == 'stale') {
        await store.save(store.find(id).copyWith(config: const {}));
      }
      if (mode == 'direct') return {'ok': true};
      return {
        'confirmed': mode != 'pending',
        'isFavorite': parameters['value'],
      };
    }
    return {'ok': true};
  }
}

void main() {
  for (final mode in ['direct', 'journal', 'pending', 'stale', 'remove']) {
    testWidgets('bookmark through the production entry point $mode', (
      tester,
    ) async {
      final r = _BookmarkRegistry((await fixture()).store, mode);
      const id = 'sample.one';
      await r.store.save(
        r.store
            .find(id)
            .copyWith(
              config: const {
                'followAfterBookmark': true,
                'downloadAfterBookmark': true,
                'bookmarkAfterDownload': true,
              },
            ),
      );
      final queue = PausedQueue(r, SourceDownloadStore(r.store.preferences));
      addTearDown(queue.dispose);
      final work = SourceWork.fromJson(id, {
        'id': '42',
        'creator': {'id': 'artist'},
        'assets': [
          {'id': 'image', 'mimeType': 'image/jpeg'},
        ],
      });
      late BuildContext intentContext;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [sourceDownloadsProvider.overrideWith((_) async => queue)],
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) {
                  intentContext = context;
                  return const SizedBox();
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final first = toggleGalleryBookmark(intentContext, r, work, r.spec);
      await toggleGalleryBookmark(intentContext, r, work, r.spec);
      await first;
      await tester.pumpAndSettle();
      expect(r.calls.where((op) => op == 'favorite'), hasLength(1));
      final expected = ['direct', 'journal'].contains(mode) ? 1 : 0;
      expect(r.calls.where((op) => op == 'follow'), hasLength(expected));
      expect(queue.value, hasLength(expected));
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpWidget(const SizedBox());
    });
  }
}
