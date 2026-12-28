import 'package:wowgallery/shared/widgets/wow_toast.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/source_downloads.dart';
import 'package:wowgallery/features/source_host/source_download_screen.dart';
import 'package:wowgallery/features/source_host/source_local_scope.dart';
import 'package:wowgallery/shared/widgets/gallery_card_view.dart';

import '../support/download_list_fixture.dart';

void main() {
  testWidgets('grid task menu accepts an edge tap outside its visual disc', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final f = await DownloadListFixture.create(history: 10, active: 0);
    addTearDown(f.dispose);
    await tester.pumpWidget(f.app());
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.grid_view_rounded));
    await tester.pumpAndSettle();
    final menu = find.byType(PopupMenuButton<String>).first;
    final rect = tester.getRect(menu);
    expect(rect.width, greaterThanOrEqualTo(48));
    expect(rect.height, greaterThanOrEqualTo(48));
    await tester.tapAt(rect.centerLeft + const Offset(2, 0));
    await tester.pumpAndSettle();
    expect(find.byType(PopupMenuItem<String>), findsWidgets);
    await tester.tapAt(const Offset(3, 3));
    await tester.pumpAndSettle();
    expect(f.queue.value, hasLength(10));
  });
  testWidgets(
    'notification clears the focused download query and keeps rows fixed',
    (tester) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final f = await DownloadListFixture.create(history: 10, active: 0);
      addTearDown(f.dispose);
      await tester.pumpWidget(f.app());
      await tester.pumpAndSettle();
      final query = find.byKey(const ValueKey('download-query'));
      await tester.tap(query);
      tester.view.viewInsets = const FakeViewPadding(bottom: 230);
      await tester.pumpAndSettle();
      final cover = find.byKey(const ValueKey('gallery-list-cover')).first;
      final before = tester.getRect(cover);
      showWowToast(tester.element(query), 'Ready');
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.byType(WowToast)).dy,
        greaterThanOrEqualTo(tester.getBottomLeft(query).dy),
      );
      expect(tester.getRect(cover), before);
      hideWowToast();
      await tester.pumpAndSettle();
    },
  );

  for (final scale in [1.0, 2.0]) {
    testWidgets(
      'download selection keeps the cover and title fixed at $scale',
      (tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final f = await DownloadListFixture.create(history: 10, active: 0);
        addTearDown(f.dispose);
        await tester.pumpWidget(f.app(textScale: scale));
        await tester.pumpAndSettle();
        final top = find.byKey(const ValueKey('download-select-all'));
        final title = find.text(f.queue.value.last.fileName);
        final cover = find.byKey(const ValueKey('gallery-list-cover')).first;
        final before = tester.getRect(cover);
        final titleBefore = tester.getRect(title);
        expect(tester.getCenter(top).dy, lessThan(tester.getTopLeft(cover).dy));
        await tester.tap(top);
        await tester.pumpAndSettle();
        expect(find.byIcon(Icons.deselect_rounded), findsOneWidget);
        expect(find.byTooltip('取消全选'), findsOneWidget);
        expect(tester.getRect(cover), before);
        expect(tester.getRect(title), titleBefore);
        await tester.tap(top);
        await tester.pumpAndSettle();
        expect(tester.getRect(cover), before);
        expect(find.byIcon(Icons.select_all_rounded), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'terminal failure and persistence errors reach the page immediately',
    (tester) async {
      final f = await DownloadListFixture.create(history: 1000);
      addTearDown(f.dispose);
      await tester.pumpWidget(f.app());
      await tester.pumpAndSettle();
      f.progress(50);
      f.registry.attempts.single.fail();
      await tester.pump();
      expect(f.queue.value.last.status, 'failed');
      expect(find.textContaining('下载失败，请重试'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      f.queue.persistenceError = '下载状态保存失败，请检查设备存储后重试';
      f.queue.notifyListeners();
      await tester.pump();
      expect(find.text('下载状态保存失败，请检查设备存储后重试'), findsOneWidget);
      expect(f.queue.value, hasLength(1001));
    },
  );
  test(
    'progress notifies only its task and terminal updates keep the latest snapshot',
    () async {
      final f = await DownloadListFixture.create(history: 1000, active: 2);
      addTearDown(f.dispose);
      final first = f.queue.taskListenable('active-0');
      final second = f.queue.taskListenable('active-1');
      var structure = 0, firstChanges = 0, secondChanges = 0;
      f.queue.addListener(() => structure++);
      first.addListener(() => firstChanges++);
      second.addListener(() => secondChanges++);
      final before = f.queue.value;
      f.registry.attempts[0].progress!(50, 100);
      expect(first.value!.progress, 0.5);
      expect(second.value!.progress, 0.06);
      expect(before.firstWhere((task) => task.id == 'active-0').progress, 0.06);
      expect(
        f.queue.value.firstWhere((task) => task.id == 'active-0').progress,
        0.5,
      );
      expect([structure, firstChanges, secondChanges], [0, 1, 0]);
      f.registry.attempts[1].progress!(75, 100);
      await f.queue.action('active-0', 'cancel');
      expect(first.value!.status, 'cancelled');
      expect(first.value!.progress, 0.5);
      expect(
        f.store.load().firstWhere((task) => task.id == 'active-1').progress,
        0.75,
      );
      f.registry.attempts[0].progress!(99, 100);
      expect(
        first.value!.progress,
        0.5,
        reason: 'Late cancelled callbacks must not change the record',
      );
    },
  );

  test(
    'detached task subscriptions stop callbacks and removal publishes null',
    () async {
      final f = await DownloadListFixture.create(history: 10);
      addTearDown(f.dispose);
      final task = f.queue.taskListenable('active-0');
      var changes = 0;
      void listener() => changes++;
      task.addListener(listener);
      task.removeListener(listener);
      f.progress(20);
      expect(changes, 0);
      expect(task.value!.progress, 0.21);
      task.addListener(listener);
      f.queue.value = f.queue.value
          .where((record) => record.id != 'active-0')
          .toList();
      expect(task.value, isNull);
      expect(changes, 1);
      task.removeListener(listener);
    },
  );

  for (final language in ['zh', 'en']) {
    testWidgets('narrow $language layout supports long names and 2x text', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final f = await DownloadListFixture.create(history: 1000);
      addTearDown(f.dispose);
      f.queue.value = [
        ...f.queue.value,
        SourceDownload(
          id: 'long',
          ref: const AssetRef(WorkRef('sample.one', 'long'), 'page'),
          fileName: '${'Long name 文件名 ' * 20}.png',
          mimeType: 'image/png',
          status: 'paused',
        ),
      ];
      await tester.pumpWidget(f.app(language: language, textScale: 2));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.drag(find.byType(ListView), const Offset(0, -350));
      await tester.pumpAndSettle();
      f.progress(30);
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('bulk actions and visible rows remain scoped to the instance', (
    tester,
  ) async {
    final f = await DownloadListFixture.create(history: 1000);
    addTearDown(f.dispose);
    f.queue.value = [
      ...f.queue.value,
      for (final instance in ['sample.one', 'sample.two'])
        SourceDownload(
          id: '$instance-failed',
          ref: AssetRef(WorkRef(instance, 'failed'), 'page'),
          fileName: '$instance failed.png',
          mimeType: 'image/png',
          status: 'failed',
        ),
    ];
    await tester.pumpWidget(
      f.app(
        child: SourceLocalScope(
          instanceId: 'sample.one',
          index: 2,
          onSelected: (_) {},
          child: const SourceDownloadScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('sample.one failed.png'), findsOneWidget);
    expect(find.text('sample.two failed.png'), findsNothing);
    expect(find.byKey(const ValueKey('download-queue-actions')), findsNothing);
    final all = find.byKey(const ValueKey('download-select-all'));
    Future<void> selectStatus(String name) async {
      final filter = find.byKey(ValueKey('download-filter-$name'));
      await tester.ensureVisible(filter);
      await tester.tap(filter);
      await tester.pumpAndSettle();
      await tester.tap(all);
      await tester.pumpAndSettle();
    }

    await selectStatus('failed');
    await tester.tap(find.widgetWithText(TextButton, '重试 / 继续'));
    await tester.pumpAndSettle();
    expect(
      f.queue.value.firstWhere((task) => task.id == 'sample.one-failed').status,
      'queued',
    );
    expect(
      f.queue.value.firstWhere((task) => task.id == 'sample.two-failed').status,
      'failed',
    );
    await selectStatus('completed');
    await tester.tap(find.widgetWithText(TextButton, '仅移除记录'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '仅移除记录'));
    await tester.pumpAndSettle();
    expect(
      f.queue.value.where(
        (task) =>
            task.status == 'completed' &&
            task.ref.work.instanceId == 'sample.one',
      ),
      isEmpty,
    );
    expect(
      f.queue.value.where(
        (task) =>
            task.status == 'completed' &&
            task.ref.work.instanceId == 'sample.two',
      ),
      hasLength(500),
    );
  });

  testWidgets(
    'progress and a pushed route preserve the download scroll position',
    (tester) async {
      final f = await DownloadListFixture.create(history: 1000);
      addTearDown(f.dispose);
      await tester.pumpWidget(f.app());
      await tester.pumpAndSettle();
      final scroll = downloadListScrollable(tester);
      scroll.position.jumpTo(1200);
      await tester.pumpAndSettle();
      final position = scroll.position.pixels;
      expect(position, greaterThan(0), reason: 'Exercise the scrolled list');
      final firstHistory = tester
          .widgetList<Text>(find.byType(Text))
          .map((text) => text.data)
          .whereType<String>()
          .firstWhere((text) => text.startsWith('Historical image'));
      f.progress(35);
      await tester.pump();
      expect(downloadListScrollable(tester).position.pixels, position);
      final navigator = Navigator.of(tester.element(find.byType(ListView)));
      navigator.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('Temporary page')),
        ),
      );
      await tester.pumpAndSettle();
      f.progress(45);
      navigator.pop();
      await tester.pumpAndSettle();
      expect(downloadListScrollable(tester).position.pixels, position);
      expect(find.text(firstHistory), findsOneWidget);
    },
  );
  testWidgets('one progress tick does not reformat historical rows', (
    tester,
  ) async {
    final formatted = <String>{};
    final f = await DownloadListFixture.create(
      history: 1000,
      formatted: formatted.add,
    );
    addTearDown(f.dispose);
    await tester.pumpWidget(f.app());
    await tester.pumpAndSettle();
    formatted.clear();
    f.progress(25);
    await tester.pump();
    expect(
      tester
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value,
      0.26,
    );
    expect(formatted, isEmpty);
  });
  for (final count in [1000, 10000]) {
    testWidgets('$count history records format only visible rows', (
      tester,
    ) async {
      final formatted = <String>{};
      final f = await DownloadListFixture.create(
        history: count,
        formatted: formatted.add,
      );
      addTearDown(f.dispose);
      await tester.pumpWidget(f.app());
      await tester.pumpAndSettle();
      expect(formatted.length, lessThan(60));
      expect(find.text('Active image 正在下载 0.png'), findsOneWidget);
      expect(find.byType(GalleryCardView).evaluate().length, lessThan(60));
      formatted.clear();
      f.progress(25);
      await tester.pump();
      final active = find.widgetWithText(
        GalleryCardView,
        'Active image 正在下载 0.png',
      );
      final bar = find.descendant(
        of: active,
        matching: find.byType(LinearProgressIndicator),
      );
      expect(tester.widget<GalleryCardView>(active).settings['layout'], 'list');
      expect(tester.widget<LinearProgressIndicator>(bar).value, 0.26);
      expect(
        tester.getRect(bar).bottom,
        closeTo(tester.getRect(active).bottom - 4, 1),
      );
      expect(
        formatted,
        isEmpty,
        reason: 'A progress update must not reformat history rows',
      );
    });
  }
}
