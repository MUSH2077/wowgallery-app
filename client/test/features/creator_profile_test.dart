import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/features/source_host/creator_library_screen.dart';
import 'package:wowgallery/plugins/creator_library.dart';
import 'package:wowgallery/plugins/source_registry.dart';

import 'source_host_test.dart' show fixture;

Future<void> openCreatorProfile(
  WidgetTester tester, {
  bool longProfile = false,
  double scale = 1,
}) async {
  final directory = Directory.systemTemp.createTempSync('creator-profile-');
  addTearDown(() => directory.deleteSync(recursive: true));
  final library = CreatorLibraryStore(directory);
  final creator = await tester.runAsync(() async {
    final creator = await library.add('测试创作者');
    await library.rename(creator.id, '测试创作者已修改');
    if (longProfile) {
      await library.update(creator.id, {
        'aliases': [for (var i = 0; i < 60; i++) '创作者别名 $i'],
      });
    }
    return creator;
  });
  final registry = await fixture();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sourceRegistryProvider.overrideWith((ref) async => registry),
        creatorLibraryProvider.overrideWith((ref) async => library),
      ],
      child: MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: MixedCreatorScreen(creator!.id),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('资料'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('host creator with edit history can open its profile', (
    tester,
  ) async {
    await openCreatorProfile(tester);
    expect(tester.takeException(), isNull);
    expect(find.text('本地修改记录'), findsOneWidget);
  });

  for (final scale in [1.0, 1.6]) {
    testWidgets(
      'profile restores scroll and expanded history independently ($scale)',
      (tester) async {
        tester.view.physicalSize = const Size(426, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await openCreatorProfile(tester, longProfile: true, scale: scale);
        final history = find.text('本地修改记录');
        await tester.ensureVisible(history);
        await tester.pumpAndSettle();
        await tester.tap(history);
        await tester.pumpAndSettle();
        final historyAlias = find.descendant(
          of: find.byType(ExpansionTile),
          matching: find.text('别名'),
        );
        expect(historyAlias, findsOneWidget);
        final position = tester.getTopLeft(history).dy;
        await tester.tap(find.text('作品'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('资料'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(historyAlias, findsOneWidget);
        expect(tester.getTopLeft(history).dy, closeTo(position, 1));
      },
    );
  }
}
