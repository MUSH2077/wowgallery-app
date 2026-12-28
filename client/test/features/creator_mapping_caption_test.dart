import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/core/host_strings.dart';
import 'package:wowgallery/features/source_host/creator_library_screen.dart';
import 'package:wowgallery/l10n/app_localizations.dart';
import 'package:wowgallery/plugins/creator_library.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_registry.dart';

import 'source_host_test.dart' show FixtureRegistry, fixture;

/// Hold discovery open so the real service reports a stable in-flight phase.
class _PendingDiscovery extends FixtureRegistry {
  _PendingDiscovery(super.store);
  final reply = Completer<Map<String, dynamic>>();

  @override
  Future<SourceDescription> specification(
    String id, {
    PluginCancellation? cancellation,
  }) async => id == 'sample.one'
      ? SourceDescription.fromJson({
          'operations': ['discoverCreatorLinks'],
          'creatorIntegration': {'discoveryOperation': 'discoverCreatorLinks'},
        })
      : super.specification(id, cancellation: cancellation);

  @override
  Future<Map<String, dynamic>> call(
    String id,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  }) => operation == 'discoverCreatorLinks'
      ? reply.future
      : super.call(id, operation, parameters, cancellation: cancellation);
}

void main() {
  for (final (lang, single, batch) in [
    ('zh', '映射检查 · 查找候选账号', '映射检查 0/2'),
    ('en', 'Mapping checks · Finding candidates', 'Mappings 0/2'),
  ]) {
    for (final count in [1, 2]) {
      testWidgets('mapping banner has one localized title ($lang, $count)', (
        tester,
      ) async {
        final locale = Locale(lang);
        final previous = HostStrings.locale;
        HostStrings.locale = locale;
        addTearDown(() => HostStrings.locale = previous);
        await tester.binding.setSurfaceSize(const Size(360, 780));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final root = Directory.systemTemp.createTempSync('mapping-label-');
        addTearDown(() => root.deleteSync(recursive: true));
        final library = CreatorLibraryStore(root);
        final ids = (await tester.runAsync(
          () async => [
            for (var i = 0; i < count; i++)
              (await library.add('Creator $i')).id,
          ],
        ))!;
        final registry = _PendingDiscovery((await fixture()).store);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sourceRegistryProvider.overrideWith((ref) async => registry),
              creatorLibraryProvider.overrideWith((ref) async => library),
            ],
            child: MaterialApp(
              locale: locale,
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              home: const CreatorLibraryScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final service = registry.creatorMapping(library)..setForeground(true);
        try {
          service.refreshSelected(ids);
          await tester.pump();
          final pill = find.byKey(const Key('creator-mapping-progress'));
          final expected = count == 1 ? single : batch;
          expect(
            find.descendant(of: pill, matching: find.text(expected)),
            findsOneWidget,
          );
          final ring = tester.widget<CircularProgressIndicator>(
            find.descendant(
              of: pill,
              matching: find.byType(CircularProgressIndicator),
            ),
          );
          expect(ring.semanticsLabel, expected.split(' · ').last);
          expect(ring.value, count == 1 ? isNull : 0.0);
        } finally {
          service.setForeground(false);
          registry.reply.complete({'matches': []});
          await tester.pumpWidget(const SizedBox.shrink());
        }
      });
    }
  }
}
