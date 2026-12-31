import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/gallery_grid.dart';
import 'package:wowgallery/features/source_host/local_favorites_screen.dart';
import 'package:wowgallery/library/host_database.dart';
import 'package:wowgallery/plugins/local_favorites.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import '../../benchmark/library_capacity.dart';
import 'source_host_test.dart' show fixture;

class AuthorOptionsStore extends LocalFavoriteStore {
  AuthorOptionsStore(super.directory);
  @override
  Future<LibraryListOptions> listOptions() async => LibraryListOptions(
    categories: categories,
    sources: {'capacity.one': 'Capacity one', 'capacity.two': 'Capacity two'},
    authors: {
      for (var i = 0; i < 1000; i++)
        'capacity.one:$i': 'Author ${i.toString().padLeft(5, '0')}',
      'capacity.two:999': 'Author 00999',
    },
  );
}

void main() {
  testWidgets(
    'closed filters bound label layout and distant equal-name authors keep instance identity',
    (tester) async {
      tester.view.physicalSize = const Size(440, 920);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final dir = Directory.systemTemp.createTempSync('library-filter-layout-');
      final store = AuthorOptionsStore(dir);
      final registry = await fixture();
      addTearDown(() async {
        store.dispose();
        await registry.disposeCache();
        registry.bridge.http.close(force: true);
        await tester.runAsync(() async {
          final actual = await dir.resolveSymbolicLinks();
          final parent = await Directory.systemTemp.resolveSymbolicLinks();
          if (!actual.startsWith(
            '$parent${Platform.pathSeparator}library-filter-layout-',
          )) {
            throw StateError('Unowned test directory');
          }
          await dir.delete(recursive: true);
        });
      });
      final library = jsonMap(capacityFixture(40)['library']);
      final works = jsonMaps(library['items']);
      for (final (index, title) in [(38, 'One match'), (39, 'Two match')]) {
        final snapshot = jsonMap(works[index]['snapshot']);
        snapshot['creator'] = {'id': '999', 'name': 'Author 00999'};
        works[index]['snapshot'] = snapshot;
        works[index]['title'] = title;
      }
      library['items'] = works;
      await tester.runAsync(() async {
        await store.file.writeAsString(jsonEncode(library));
        await store.load();
      });
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localFavoritesProvider.overrideWith((ref) async => store),
            sourceRegistryProvider.overrideWith((ref) async => registry),
          ],
          child: const MaterialApp(home: LocalFavoritesScreen()),
        ),
      );
      await tester.pumpAndSettle();
      int totalWidgets() => find
          .byWidgetPredicate((_) => true, skipOffstage: false)
          .evaluate()
          .length;
      final beforeOptions = totalWidgets();
      await tester.tap(find.byTooltip('浏览选项'));
      await tester.pumpAndSettle();
      int labels() => find
          .byWidgetPredicate(
            (w) => w is RichText && w.text.toPlainText().startsWith('Author '),
            skipOffstage: false,
          )
          .evaluate()
          .length;
      // A rendering budget at the public screen, independent of the chosen
      // dropdown implementation or machine speed.
      expect(
        labels(),
        lessThan(100),
        reason: 'A closed field must not lay out every hidden author',
      );
      final afterOptions = totalWidgets();
      expect(
        afterOptions - beforeOptions,
        lessThan(10000),
        reason: 'Closed filters must not mount full menu rows for every author',
      );
      expect(
        afterOptions,
        lessThan(13000),
        reason: 'Closed filters must keep total mounted widgets bounded',
      );
      await tester.ensureVisible(find.text('全部作者'));
      await tester.tap(find.text('全部作者'));
      await tester.pumpAndSettle();
      final scroll = tester
          .state<ScrollableState>(find.byType(Scrollable).last)
          .position;
      scroll.jumpTo(scroll.maxScrollExtent);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Author 00999').last);
      await tester.pumpAndSettle();
      expect(labels(), lessThan(100));
      List<SourceWork> displayed() => tester
          .widget<SourceWorkSliver>(find.byType(SourceWorkSliver))
          .mixedWorks!;
      expect(displayed().map((w) => w.ref.toJson()), [
        {'instanceId': 'capacity.two', 'id': '19'},
      ]);
      await tester.tap(find.text('Author 00999').last);
      await tester.pumpAndSettle();
      final choices = find.text('Author 00999');
      await tester.tap(choices.at(choices.evaluate().length - 2));
      await tester.pumpAndSettle();
      expect(displayed().map((w) => w.ref.toJson()), [
        {'instanceId': 'capacity.one', 'id': '19'},
      ]);
      await tester.tap(find.text('Author 00999').last);
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(displayed().single.instanceId, 'capacity.one');
      Navigator.of(
        tester.element(find.byType(SingleChildScrollView).last),
      ).pop();
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(find.byKey(const Key('library-group-count'))).data,
        '1 / 40',
      );
      expect(displayed().single.title, 'One match');
      expect(registry.calls, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );
}
