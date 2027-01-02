import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/core/host_strings.dart';
import 'package:wowgallery/features/source_host/gallery_series_sheet.dart';
import 'package:wowgallery/l10n/app_localizations.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'package:wowgallery/plugins/source_store.dart';
import 'package:wowgallery/shared/widgets/gallery_card_view.dart';
import 'package:wowgallery/shared/widgets/gallery_options_sheet.dart';

import 'source_host_test.dart' show FixtureRegistry;

class _SeriesRegistry extends FixtureRegistry {
  _SeriesRegistry(super.store, this.seriesHandler);
  final Future<Map<String, dynamic>> Function(Map<String, dynamic> args)
  seriesHandler;
  final seriesCalls = <(String, Map<String, dynamic>)>[];

  @override
  Future<Map<String, dynamic>> call(
    String id,
    String op,
    Map<String, dynamic> args, {
    PluginCancellation? cancellation,
  }) async {
    seriesCalls.add((op, {...args}));
    if (op == 'describe') {
      return {
        'operations': ['browse', 'series', 'watchSeries', 'getWork'],
        'entries': [
          {'id': 'home', 'label': 'Home'},
        ],
      };
    }
    if (op == 'series') return seriesHandler(args);
    if (op == 'watchSeries') return {'ok': true};
    return super.call(id, op, args, cancellation: cancellation);
  }
}

Future<(_SeriesRegistry, SourceStore)> _makeRegistry(
  Future<Map<String, dynamic>> Function(Map<String, dynamic> args) handler,
) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final store = SourceStore(
    prefs,
    SourceSecrets(
      read: (_) async => null,
      write: (_, __) async {},
      delete: (_) async {},
    ),
  );
  await store.save(
    const SourceInstance(id: 'sample.one', pluginId: 'sample', name: 'Sample'),
  );
  return (_SeriesRegistry(store, handler), store);
}

void main() {
  testWidgets(
    'GallerySeriesBannerBar opens unified sheet in default list mode for standard {series, items}',
    (tester) async {
      HostStrings.locale = const Locale('zh');
      final (registry, _) = await _makeRegistry((_) async {
        return {
          'series': {'id': 's1', 'title': 'Test Series', 'count': 2},
          'items': [
            {'id': 'w1', 'title': 'Chapter One', 'pageCount': 1},
            {'id': 'w2', 'title': 'Chapter Two', 'pageCount': 3},
          ],
        };
      });

      SourceWork? picked;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRegistryProvider.overrideWith((_) async => registry),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('zh'),
            home: Scaffold(
              body: Builder(
                builder: (context) => GallerySeriesBannerBar(
                  title: 'Test Series',
                  badgeText: '2',
                  onTap: () => showGallerySeriesSheet(
                    context,
                    registry: registry,
                    instanceId: 'sample.one',
                    seriesId: 's1',
                    title: 'Test Series',
                    onSelectWork: (work) => picked = work,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byType(GallerySeriesBannerBar));
      await tester.pumpAndSettle();

      expect(find.byType(GalleryOptionsButton), findsOneWidget);
      expect(find.byType(GalleryCardView), findsNWidgets(2));
      expect(find.text('Chapter One'), findsOneWidget);
      expect(find.text('Chapter Two'), findsOneWidget);
      // List mode is default inside series sheets and never renders '1P'.
      expect(find.text('1P'), findsNothing);
      expect(find.text('3P'), findsOneWidget);
      // watchSeries toggle is rendered when supported.
      expect(find.text(ht('hFollowUpdates673')), findsOneWidget);

      await tester.tap(find.text('Chapter Two'));
      await tester.pumpAndSettle();
      expect(picked?.id, 'w2');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'showGallerySeriesSheet normalizes Bilibili-style ordered records payload',
    (tester) async {
      HostStrings.locale = const Locale('zh');
      final (registry, _) = await _makeRegistry((_) async {
        return {
          'records': [
            {
              'id': 'ugc:123',
              'kind': 'orderedHeader',
              'title': 'Ordered Season',
            },
            {
              'id': 'ep1',
              'kind': 'orderedEntry',
              'contentType': 'work',
              'work': {'id': 'bv1', 'title': 'Episode 1', 'type': 'video'},
            },
            {
              'id': 'note',
              'kind': 'orderedEntry',
              'contentType': 'text',
              'text': 'Section divider',
            },
            {
              'id': 'ep2',
              'kind': 'orderedEntry',
              'contentType': 'work',
              'work': {'id': 'bv2', 'title': 'Episode 2', 'type': 'video'},
            },
          ],
        };
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRegistryProvider.overrideWith((_) async => registry),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('zh'),
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () => showGallerySeriesSheet(
                    context,
                    registry: registry,
                    instanceId: 'sample.one',
                    seriesId: 'ugc:123',
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(find.text('Ordered Season'), findsOneWidget);
      expect(find.text('Episode 1'), findsOneWidget);
      expect(find.text('Episode 2'), findsOneWidget);
      expect(find.byType(GalleryCardView), findsNWidgets(2));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'showGallerySeriesSheet auto-loads first section of two-stage orderedCollection and switches sections',
    (tester) async {
      HostStrings.locale = const Locale('zh');
      final (registry, _) = await _makeRegistry((args) async {
        final sectionId = args['sectionId'];
        if (sectionId == null) {
          return {
            'records': [
              {
                'id': 'ugc:99:BV1test',
                'kind': 'orderedHeader',
                'title': 'Two-Stage Season',
              },
              {
                'id': 'sec1',
                'kind': 'orderedCollection',
                'title': 'Season One',
                'parameters': {'sectionId': '101'},
              },
              {
                'id': 'sec2',
                'kind': 'orderedCollection',
                'title': 'Extras',
                'parameters': {'sectionId': '102'},
              },
            ],
          };
        }
        if (sectionId == '101') {
          return {
            'records': [
              {
                'id': 'ep1',
                'kind': 'orderedEntry',
                'contentType': 'work',
                'work': {'id': 'bv101', 'title': 'First Part', 'type': 'video'},
              },
            ],
          };
        }
        return {
          'records': [
            {
              'id': 'ep2',
              'kind': 'orderedEntry',
              'contentType': 'work',
              'work': {'id': 'bv102', 'title': 'Bonus Clip', 'type': 'video'},
            },
          ],
        };
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRegistryProvider.overrideWith((_) async => registry),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('zh'),
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () => showGallerySeriesSheet(
                    context,
                    registry: registry,
                    instanceId: 'sample.one',
                    seriesId: 'ugc:99:BV1test',
                  ),
                  child: const Text('Open Two-Stage'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Open Two-Stage'));
      await tester.pumpAndSettle();

      expect(find.text('Two-Stage Season'), findsOneWidget);
      expect(find.byKey(const ValueKey('series-section-rail')), findsOneWidget);
      expect(find.text('First Part'), findsOneWidget);
      expect(find.text('Bonus Clip'), findsNothing);

      await tester.tap(find.text('Extras'));
      await tester.pumpAndSettle();
      expect(find.text('Bonus Clip'), findsOneWidget);
      expect(find.text('First Part'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
