import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/shared/widgets/wow_selection_bar.dart';
import 'package:wowgallery/features/source_host/download_management.dart';
import 'package:wowgallery/features/source_host/primary_navigation.dart';
import 'package:wowgallery/features/source_host/source_local_scope.dart';
import 'package:wowgallery/features/source_host/source_download_screen.dart';
import 'package:wowgallery/plugins/source_downloads.dart';
import 'package:wowgallery/plugins/platform_bridge.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/shared/widgets/wow_components.dart';

import '../../integration_test/support/source_qa_wait.dart';
import '../support/download_list_fixture.dart';
import '../plugins/source_download_commit_test.dart' show SaveGate;
import 'source_host_test.dart' show fixture, FixtureRegistry;

class TargetRegistry extends FixtureRegistry {
  TargetRegistry(super.store);
  SourceWork? work;
  Completer<SourceWork>? pending;
  final requested = <WorkRef>[];
  int generation = 0;
  @override
  String browseSessionContext(String id) => '$id/$generation';
  @override
  Future<SourceWork> getWork(
    WorkRef ref, {
    PluginCancellation? cancellation,
  }) async {
    requested.add(ref);
    return pending == null ? work! : pending!.future;
  }
}

SourceDownload record(
  String asset, {
  String? variant,
  String quality = 'original',
  String format = 'original',
}) => SourceDownload(
  id: 'record',
  ref: AssetRef(
    const WorkRef('sample.one', 'work'),
    asset,
    quality: quality,
    variantId: variant,
  ),
  fileName: 'record.png',
  mimeType: 'image/png',
  status: 'completed',
  format: format,
);

SourceWork targetWork({bool animation = false}) =>
    SourceWork.fromJson('sample.one', {
      'id': 'work',
      if (animation) 'animation': {'assetId': 'frames'},
      'assets': [
        {'id': 'page-1', 'mimeType': 'image/png'},
        {'id': 'page-2', 'mimeType': 'image/png'},
        {
          'id': 'video',
          'mediaKind': 'video',
          'mimeType': 'video/mp4',
          'variants': [
            {
              'id': 'small',
              'mimeType': 'video/mp4',
              'purposes': ['playback', 'download'],
            },
            {
              'id': 'download-only',
              'mimeType': 'video/mp4',
              'purposes': ['download'],
            },
          ],
        },
      ],
    });

void main() {
  testWidgets('gallery view removes only selected download records', (
    tester,
  ) async {
    final f = await DownloadListFixture.create(history: 3, active: 0);
    addTearDown(f.dispose);
    await tester.pumpWidget(f.app(language: 'en'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Gallery view'));
    await tester.pumpAndSettle();
    final card = find.widgetWithText(
      GalleryWorkCard,
      f.queue.value.last.fileName,
    );
    await tester.ensureVisible(card);
    expect(
      find.descendant(
        of: card,
        matching: find.byKey(const ValueKey('download-liquid-progress')),
      ),
      findsOneWidget,
    );
    expect(find.byType(LinearProgressIndicator), findsNothing);
    final other = find.widgetWithText(
      GalleryWorkCard,
      f.queue.value[1].fileName,
    );
    await tester.ensureVisible(other);
    final gesture = await tester.startGesture(tester.getCenter(card));
    await tester.pump(const Duration(milliseconds: 550));
    final capsule = find.byKey(const ValueKey('download-selection-capsule'));
    expect(capsule, findsOneWidget);
    expect(find.byType(Checkbox), findsNothing);
    await gesture.moveTo(tester.getCenter(other));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    final selectionBar = tester.widget<WowSelectionBar>(
      find.byType(WowSelectionBar),
    );
    expect((selectionBar.capsule as WowSelectionCards).count, 2);
    await tester.tap(capsule);
    await tester.pumpAndSettle();
    final preview = find.byKey(const ValueKey('record-selection-preview'));
    expect(preview, findsOneWidget);
    await tester.drag(preview, const Offset(-450, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Deselect record'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select more'));
    await tester.pumpAndSettle();
    expect(capsule, findsOneWidget);
    expect(f.queue.value, hasLength(3));
    final remove = find.widgetWithText(TextButton, 'Remove record only');
    await tester.ensureVisible(remove);
    await tester.tap(remove);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Remove record only'));
    await tester.pumpAndSettle();
    expect(f.queue.value.map((task) => task.id), ['history-0', 'history-1']);
    expect(f.store.load().map((task) => task.id), ['history-0', 'history-1']);
  });

  testWidgets(
    'default list shares the capsule and clears selection on filter change',
    (tester) async {
      final f = await DownloadListFixture.create(history: 3, active: 0);
      addTearDown(f.dispose);
      await tester.pumpWidget(f.app(language: 'en'));
      await tester.pumpAndSettle();
      final row = find.text(f.queue.value.last.fileName);
      await tester.ensureVisible(row);
      await tester.longPress(row);
      await tester.pumpAndSettle();
      final capsule = find.byKey(const ValueKey('download-selection-capsule'));
      expect(capsule, findsOneWidget);
      expect(find.byType(Checkbox), findsNothing);
      final filter = find.byKey(const ValueKey('download-query'));
      await tester.scrollUntilVisible(
        filter,
        -150,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.enterText(filter, f.queue.value.last.fileName);
      await tester.pumpAndSettle();
      expect(capsule, findsNothing);
      expect(f.store.load(), hasLength(3));
    },
  );

  testWidgets(
    'a limited grant can be extended and retries the recorded thumbnail',
    (tester) async {
      final f = await DownloadListFixture.create(history: 1, active: 0);
      addTearDown(f.dispose);
      const uri = 'content://media/external_primary/images/media/17';
      final task = f.queue.value.single.update(localUri: uri);
      const photos = MethodChannel('com.fluttercandies/photo_manager');
      final calls = <String>[];
      final thumbnailCalls = <MethodCall>[];
      final bytes = img.encodePng(img.Image(width: 8, height: 8));
      var granted = false;
      final supportsLimitedPicker = Platform.isAndroid || Platform.isIOS;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(sourcePlatformChannel, (call) async {
        if (call.method != 'thumbnailSavedDownload') return null;
        // Record inputs here and assert them in the test body.
        thumbnailCalls.add(call);
        calls.add(call.method);
        if (!granted) throw PlatformException(code: 'saved_thumbnail_access');
        return bytes;
      });
      messenger.setMockMethodCallHandler(photos, (call) async {
        calls.add(call.method);
        if (call.method == 'getPermissionState') {
          // photo_manager only presents the picker on its mobile platforms.
          if (!supportsLimitedPicker) granted = true;
          return 4;
        }
        if (call.method == 'presentLimited') granted = true;
        return null;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(sourcePlatformChannel, null);
        messenger.setMockMethodCallHandler(photos, null);
      });
      f.queue.value = [task];
      expect(f.queue.taskListenable(task.id).value?.localUri, uri);
      await tester.pumpWidget(
        KeyedSubtree(
          key: ObjectKey(f),
          child: f.app(language: 'en'),
        ),
      );
      await tester.pumpAndSettle();
      final row = find.byKey(ValueKey(task.id));
      await revealSourceQaTarget(
        tester,
        target: row,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
        maxScrolls: 8,
      );
      final mounted = find.descendant(
        of: row,
        matching: find.byKey(const ValueKey<(String?, bool)>((uri, true))),
      );
      expect(
        mounted,
        findsOneWidget,
        reason: 'Saved thumbnail was not mounted',
      );
      final access = find.descendant(
        of: row,
        matching: find.widgetWithIcon(IconButton, Icons.photo_library_outlined),
      );
      // A missing thumbnail request and an inaccessible grant button need
      // different diagnostics on a narrow device. Keep assertions outside
      // the mocked platform callbacks.
      try {
        await pumpSourceQaReady(
          tester,
          ready: () => access.hitTestable().evaluate().length == 1,
          checkFailures: () => expect(tester.takeException(), isNull),
          timeout: const Duration(seconds: 10),
        );
      } on TestFailure catch (error) {
        final buttons = find.descendant(
          of: row,
          matching: find.byType(IconButton),
        );
        final bounds = [
          for (final button in buttons.evaluate())
            (
              (button.widget as IconButton).tooltip,
              tester.getRect(find.byWidget(button.widget)),
            ),
        ];
        fail(
          '$error; requests=$calls mounted=${mounted.evaluate().length} '
          'access=${access.evaluate().length} row=${tester.getRect(row)} '
          'buttons=$bounds view=${tester.view.physicalSize}/${tester.view.devicePixelRatio}',
        );
      }
      expect(calls, ['thumbnailSavedDownload']);
      expect(
        tester.widget<IconButton>(access).tooltip,
        'Allow access to the saved media preview',
      );
      await tester.tap(access);
      final thumbnail = find.descendant(of: row, matching: find.byType(Image));
      await pumpSourceQaReady(
        tester,
        ready: () => thumbnail.evaluate().length == 1,
        checkFailures: () => expect(tester.takeException(), isNull),
        timeout: const Duration(seconds: 10),
      );
      expect(calls, [
        'thumbnailSavedDownload',
        'getPermissionState',
        if (supportsLimitedPicker) 'presentLimited',
        'thumbnailSavedDownload',
      ]);
      expect(thumbnailCalls.map((call) => call.arguments), [
        for (var attempt = 0; attempt < 2; attempt++)
          {'uri': uri, 'displayName': task.fileName, 'mimeType': task.mimeType},
      ]);
      expect(access, findsNothing);
    },
  );

  for (final action in [
    (label: 'Pause', before: 'queued', after: 'paused'),
    (label: 'Retry / continue', before: 'failed', after: 'queued'),
    (label: 'Cancel', before: 'paused', after: 'cancelled'),
  ]) {
    testWidgets('${action.label} keeps persistence failures visible', (
      tester,
    ) async {
      final f = await DownloadListFixture.create(history: 1, active: 0);
      addTearDown(f.dispose);
      final task = f.queue.value.single.update(status: action.before);
      f.store.records = [task];
      f.queue.value = [task];
      final gate = SaveGate(fail: true)..release.complete();
      f.store.gates.add(gate);
      await tester.pumpWidget(f.app(language: 'en'));
      await tester.pumpAndSettle();
      if (action.label == 'Pause') {
        await tester.tap(find.byKey(ValueKey('primary-pause-${task.id}')));
      } else if (action.label == 'Retry / continue') {
        await tester.tap(find.byKey(ValueKey('primary-retry-${task.id}')));
      } else {
        await tester.tap(find.byType(PopupMenuButton<String>).first);
        await tester.pumpAndSettle();
        await tester.tap(find.text(action.label));
      }
      await tester.pumpAndSettle();
      expect(gate.started.isCompleted, isTrue);
      expect(f.queue.value.single.status, action.after);
      expect(f.store.load().single.status, action.before);
      expect(find.textContaining('Injected storage failure'), findsOneWidget);
      expect(f.registry.attempts, isEmpty);
    });
  }
  for (final change in ['instance', 'source context', 'primary page']) {
    testWidgets(
      'late native preparation cannot open a file after $change changes',
      (tester) async {
        final f = await DownloadListFixture.create(history: 1, active: 0);
        addTearDown(f.dispose);
        f.queue.value = [
          f.queue.value.single.update(
            localUri: 'content://media/external/images/media/1',
          ),
        ];
        final gate = Completer<String>();
        final calls = <String>[];
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(sourcePlatformChannel, (call) async {
          calls.add(call.method);
          if (call.method == 'prepareSavedDownloadOpen') return gate.future;
          if (call.method == 'savedMediaStates') {
            return {'content://media/external/images/media/1': 'available'};
          }
          return null;
        });
        addTearDown(
          () => messenger.setMockMethodCallHandler(sourcePlatformChannel, null),
        );
        var instance = 'sample.one';
        var active = true;
        late StateSetter update;
        await tester.pumpWidget(
          f.app(
            language: 'en',
            child: StatefulBuilder(
              builder: (context, setState) {
                update = setState;
                return Stack(
                  children: [
                    Offstage(
                      offstage: !active,
                      child: PrimaryPageScope(
                        id: 'downloads',
                        selected: active,
                        interactive: active,
                        onDescription: null,
                        child: SourceLocalScope(
                          instanceId: instance,
                          index: 2,
                          onSelected: (_) {},
                          child: const SourceDownloadScreen(),
                        ),
                      ),
                    ),
                    if (!active) const Scaffold(body: Text('Other tab')),
                  ],
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byType(PopupMenuButton<String>).first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Open with another app'));
        await tester.pumpAndSettle();
        expect(calls, contains('prepareSavedDownloadOpen'));
        if (change == 'instance') {
          update(() => instance = 'sample.two');
          await tester.pumpAndSettle();
        } else if (change == 'primary page') {
          update(() => active = false);
          await tester.pumpAndSettle();
          expect(find.text('Other tab'), findsOneWidget);
          expect(
            find.byType(SourceDownloadScreen, skipOffstage: false),
            findsOneWidget,
          );
        } else {
          await f.registry.store.save(
            f.registry.store
                .find('sample.one')
                .copyWith(config: {'mode': 'changed'}),
          );
        }
        gate.complete('stale-token');
        await tester.pumpAndSettle();
        expect(calls, isNot(contains('openSavedDownload')));
        expect(calls, contains('releaseSavedDownload'));
        expect(f.queue.value, hasLength(1));
        expect(f.registry.attempts, isEmpty);
        if (change == 'primary page') {
          expect(find.byType(SnackBar), findsNothing);
        }
      },
    );
  }
  for (final state in ['same page', 'hidden page', 'changed account']) {
    testWidgets('share result before resume is delivered only to the $state', (
      tester,
    ) async {
      final f = await DownloadListFixture.create(history: 1, active: 0);
      addTearDown(f.dispose);
      f.queue.value = [
        f.queue.value.single.update(
          localUri: 'content://media/external/images/media/1',
        ),
      ];
      final active = ValueNotifier(true);
      addTearDown(active.dispose);
      final result = Completer<String>();
      final calls = <String>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const share = MethodChannel('dev.fluttercommunity.plus/share');
      void resume() {
        if (tester.binding.lifecycleState == AppLifecycleState.paused) {
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.hidden,
          );
        }
        if (tester.binding.lifecycleState == AppLifecycleState.hidden) {
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.inactive,
          );
        }
        if (tester.binding.lifecycleState != AppLifecycleState.resumed) {
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
        }
      }

      messenger.setMockMethodCallHandler(sourcePlatformChannel, (call) async {
        calls.add(call.method);
        return switch (call.method) {
          'savedMediaStates' => {
            'content://media/external/images/media/1': 'available',
          },
          'stageSavedDownload' => {
            'token': 'synthetic-share',
            'path': '/synthetic/staged.png',
            'mime': 'image/png',
            'name': 'staged.png',
          },
          _ => null,
        };
      });
      messenger.setMockMethodCallHandler(share, (call) async {
        calls.add(call.method);
        return result.future;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(sourcePlatformChannel, null);
        messenger.setMockMethodCallHandler(share, null);
        resume();
      });
      await tester.pumpWidget(
        f.app(
          language: 'en',
          child: ValueListenableBuilder<bool>(
            valueListenable: active,
            child: const SourceDownloadScreen(),
            builder: (_, selected, child) => Stack(
              children: [
                Offstage(
                  offstage: !selected,
                  child: PrimaryPageScope(
                    id: 'downloads',
                    selected: selected,
                    interactive: selected,
                    onDescription: null,
                    child: child!,
                  ),
                ),
                if (!selected) const Scaffold(body: Text('Other tab')),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(PopupMenuButton<String>).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Share saved file'));
      await tester.pumpAndSettle();
      expect(calls, contains('share'));
      for (final lifecycle in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(lifecycle);
      }
      result.complete('');
      await tester.idle();
      expect(calls, contains('releaseSavedDownload'));
      expect(find.text('Sharing cancelled'), findsNothing);
      if (state == 'hidden page') {
        active.value = false;
      } else if (state == 'changed account') {
        await f.registry.store.save(
          f.registry.store
              .find('sample.one')
              .copyWith(config: {'mode': 'changed'}),
        );
      }
      resume();
      await tester.pumpAndSettle();
      expect(
        find.text('Sharing cancelled'),
        state == 'same page' ? findsOneWidget : findsNothing,
      );
      expect(f.queue.value, hasLength(1));
      expect(f.registry.attempts, isEmpty);
    });
  }
  test('locate uses the exact work, page and playable video version', () async {
    final base = await fixture();
    final registry = TargetRegistry(base.store)..work = targetWork();
    final page = await locateDownload(
      registry,
      record('page-2'),
      media: true,
      current: () => true,
    );
    expect(page.index, 1);
    expect(registry.requested.single.toJson(), {
      'instanceId': 'sample.one',
      'id': 'work',
    });
    final video = await locateDownload(
      registry,
      record('video', variant: 'small'),
      media: true,
      current: () => true,
    );
    expect(video.index, 2);
    for (final variant in ['missing', 'download-only']) {
      await expectLater(
        locateDownload(
          registry,
          record('video', variant: variant),
          media: true,
          current: () => true,
        ),
        throwsA(
          isA<DownloadTargetException>().having(
            (e) => e.messageKey,
            'key',
            'hDownloadVariantUnavailable',
          ),
        ),
      );
    }
    await expectLater(
      locateDownload(
        registry,
        record('missing'),
        media: true,
        current: () => true,
      ),
      throwsA(isA<DownloadTargetException>()),
    );
  });
  test(
    'GIF and ZIP archive references locate only the matching animation',
    () async {
      final base = await fixture();
      final registry = TargetRegistry(base.store)
        ..work = targetWork(animation: true);
      for (final format in ['gif', 'original']) {
        final target = record('frames', quality: 'animation', format: format);
        expect(
          (await locateDownload(
            registry,
            target,
            media: true,
            current: () => true,
          )).index,
          0,
        );
      }
      await expectLater(
        locateDownload(
          registry,
          record('wrong-archive', quality: 'animation'),
          media: true,
          current: () => true,
        ),
        throwsA(isA<DownloadTargetException>()),
      );
    },
  );
  test(
    'missing/disabled source never falls back to another instance',
    () async {
      final base = await fixture();
      final registry = TargetRegistry(base.store)..work = targetWork();
      await base.store.save(
        base.store.find('sample.one').copyWith(enabled: false),
      );
      await expectLater(
        locateDownload(
          registry,
          record('page-2'),
          media: true,
          current: () => true,
        ),
        throwsA(isA<DownloadTargetException>()),
      );
      expect(registry.requested, isEmpty);
    },
  );
  for (final change in ['account', 'page']) {
    test('late work response after $change change is discarded', () async {
      final base = await fixture();
      final registry = TargetRegistry(base.store)
        ..pending = Completer<SourceWork>();
      var current = true;
      final target = locateDownload(
        registry,
        record('page-2'),
        media: true,
        current: () => current,
      );
      final failed = expectLater(
        target,
        throwsA(isA<DownloadTargetException>()),
      );
      if (change == 'account') {
        registry.generation++;
      } else {
        current = false;
      }
      registry.pending!.complete(targetWork());
      await failed;
    });
  }
  testWidgets(
    'download history exposes filename and status filters with a scoped count',
    (tester) async {
      final f = await DownloadListFixture.create(history: 10);
      addTearDown(f.dispose);
      await tester.pumpWidget(f.app());
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('download-query')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('download-status-filter')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('download-result-count')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'all five status filters combine with case-insensitive filename search and counts',
    (tester) async {
      final f = await DownloadListFixture.create(history: 6, active: 0);
      addTearDown(f.dispose);
      final statuses = [
        'queued',
        'running',
        'paused',
        'failed',
        'completed',
        'cancelled',
      ];
      f.queue.value = [
        for (var i = 0; i < 6; i++)
          f.queue.value[i].update(status: statuses[i]),
      ];
      await tester.pumpWidget(f.app(language: 'en'));
      await tester.pumpAndSettle();
      for (final selection in [
        (DownloadFilter.active, 'Active', 2),
        (DownloadFilter.paused, 'Paused', 1),
        (DownloadFilter.failed, 'Failed', 1),
        (DownloadFilter.completed, 'Saved', 1),
        (DownloadFilter.all, 'All statuses', 6),
      ]) {
        final pill = find.byKey(
          ValueKey('download-filter-${selection.$1.name}'),
        );
        await tester.ensureVisible(pill);
        await tester.tap(pill);
        await tester.pumpAndSettle();
        expect(
          find.descendant(of: pill, matching: find.text('${selection.$3}')),
          findsOneWidget,
        );
      }
      await tester.enterText(
        find.byKey(const ValueKey('download-query')),
        '  HISTORICAL IMAGE 历史图片 3.PNG  ',
      );
      await tester.pumpAndSettle();
      expect(find.text('1 / 6'), findsOneWidget);
      expect(find.text('Historical image 历史图片 3.png'), findsOneWidget);
      expect(find.text('Historical image 历史图片 2.png'), findsNothing);
    },
  );

  testWidgets(
    'instance filter count and query survive route return without changing order or scroll',
    (tester) async {
      final f = await DownloadListFixture.create(history: 1000);
      addTearDown(f.dispose);
      await tester.pumpWidget(
        f.app(
          language: 'en',
          child: SourceLocalScope(
            instanceId: 'sample.one',
            index: 2,
            onSelected: (_) {},
            child: const SourceDownloadScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('download-query')),
        'Historical',
      );
      await tester.pumpAndSettle();
      expect(find.text('500 / 501'), findsOneWidget);
      final scroll = downloadListScrollable(tester);
      scroll.position.jumpTo(1200);
      await tester.pumpAndSettle();
      final position = scroll.position.pixels;
      expect(position, greaterThan(0), reason: 'Exercise the scrolled list');
      final navigator = Navigator.of(tester.element(find.byType(ListView)));
      navigator.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('Other page')),
        ),
      );
      await tester.pumpAndSettle();
      navigator.pop();
      await tester.pumpAndSettle();
      expect(downloadListScrollable(tester).position.pixels, position);
      downloadListScrollable(tester).position.jumpTo(0);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('download-query')))
            .controller!
            .text,
        'Historical',
      );
      expect(find.text('500 / 501'), findsOneWidget);
      final allPill = find.byKey(const ValueKey('download-filter-all'));
      expect(allPill, findsOneWidget);
      expect(
        tester
            .widget<Semantics>(
              find
                  .descendant(of: allPill, matching: find.byType(Semantics))
                  .first,
            )
            .properties
            .selected,
        isTrue,
      );
      downloadListScrollable(tester).position.jumpTo(position);
      await tester.pumpAndSettle();
      expect(downloadListScrollable(tester).position.pixels, position);
    },
  );

  testWidgets(
    'missing local file feedback keeps the record and never starts another download',
    (tester) async {
      final f = await DownloadListFixture.create(history: 1, active: 0);
      addTearDown(f.dispose);
      f.queue.value = [
        f.queue.value.single.update(
          localUri: 'content://media/external/images/media/1',
        ),
      ];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(sourcePlatformChannel, (call) async {
            if (call.method == 'savedMediaStates') {
              return {'content://media/external/images/media/1': 'unavailable'};
            }
            throw PlatformException(code: 'saved_file_unavailable');
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(sourcePlatformChannel, null),
      );
      await tester.pumpWidget(f.app(language: 'en'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(PopupMenuButton<String>).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open with another app'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('missing, unreadable or access was revoked'),
        findsOneWidget,
      );
      expect(f.queue.value, hasLength(1));
      expect(f.registry.attempts, isEmpty);
    },
  );

  testWidgets(
    'Plan A list rows expose 1-tap pause and retry actions and hide contextual pills when empty',
    (tester) async {
      final f = await DownloadListFixture.create(history: 0, active: 1);
      addTearDown(f.dispose);
      await tester.pumpWidget(f.app(language: 'en'));
      await tester.pumpAndSettle();
      // No paused/failed/completed tasks -> contextual action pills stay hidden.
      expect(find.text('Retry all failed'), findsNothing);
      expect(find.text('Clear completed'), findsNothing);
      // 1-tap pause directly on the active list row.
      await tester.tap(find.byKey(const ValueKey('primary-pause-active-0')));
      await tester.pumpAndSettle();
      expect(f.queue.value.single.status, 'paused');
      // 1-tap resume directly on the paused list row.
      await tester.tap(find.byKey(const ValueKey('primary-retry-active-0')));
      await tester.pumpAndSettle();
      expect(
        const {'queued', 'running'}.contains(f.queue.value.single.status),
        isTrue,
      );
    },
  );
}
