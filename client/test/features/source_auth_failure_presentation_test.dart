import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/core/host_strings.dart';
import 'package:wowgallery/features/source_host/source_detail.dart';
import 'package:wowgallery/features/source_host/source_widgets.dart';
import 'package:wowgallery/l10n/app_localizations.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_registry.dart';

import 'source_host_test.dart' show FixtureRegistry, fixture;

class _AuthFailureRegistry extends FixtureRegistry {
  _AuthFailureRegistry(super.store, {required this.failDescription});
  final bool failDescription;
  final started = Completer<void>();
  final release = Completer<void>();
  final lateWork = Completer<Map<String, dynamic>>();
  bool triggered = false;
  static const failure = PluginExecutionException(
    'Synthetic sign-in required',
    code: 'auth',
  );

  @override
  Future<Map<String, dynamic>> call(
    String instanceId,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  }) async {
    if (operation == 'describe' && !failDescription) {
      return {
        'operations': ['getWork', 'creator'],
      };
    }
    if (failDescription && operation == 'getWork') return lateWork.future;
    if (!triggered) {
      triggered = true;
      started.complete();
      await release.future;
      await invalidateAccount(
        instanceId,
        authenticationFailure: true,
        accessFailure: failure,
      );
    }
    throw failure;
  }
}

void main() {
  for (final locale in [const Locale('en'), const Locale('zh')]) {
    for (final creator in [false, true]) {
      for (final failDescription in [false, true]) {
        testWidgets(
          '${locale.languageCode} ${creator ? 'creator' : 'work'} preserves '
          '${failDescription ? 'first-description' : 'content'} auth failure',
          (tester) async {
            final previousLocale = HostStrings.locale;
            addTearDown(() => HostStrings.locale = previousLocale);
            final registry = _AuthFailureRegistry(
              (await fixture()).store,
              failDescription: failDescription,
            );
            addTearDown(() {
              if (!registry.release.isCompleted) registry.release.complete();
              if (!registry.lateWork.isCompleted) {
                registry.lateWork.complete({'id': '1', 'assets': []});
              }
            });
            await tester.pumpWidget(
              ProviderScope(
                overrides: [
                  sourceRegistryProvider.overrideWith((ref) async => registry),
                ],
                child: MaterialApp(
                  locale: locale,
                  localizationsDelegates:
                      AppLocalizations.localizationsDelegates,
                  supportedLocales: AppLocalizations.supportedLocales,
                  home: creator
                      ? const SourceCreator(CreatorRef('sample.one', '1'))
                      : const SourceWorkDetail(WorkRef('sample.one', '1')),
                ),
              ),
            );
            for (
              var frame = 0;
              frame < 20 && !registry.started.isCompleted;
              frame++
            ) {
              await tester.pump(const Duration(milliseconds: 16));
            }
            expect(registry.started.isCompleted, isTrue);
            registry.release.complete();
            await tester.pumpAndSettle();
            final failure = find.byType(SourceFailure);
            expect(failure, findsOneWidget);
            expect(
              tester.widget<SourceFailure>(failure).error,
              same(_AuthFailureRegistry.failure),
            );
            expect(find.text('Synthetic sign-in required'), findsOneWidget);
            if (!registry.lateWork.isCompleted) {
              registry.lateWork.complete({
                'id': '1',
                'title': 'Late old-account payload',
                'assets': [],
              });
            }
            await tester.pumpAndSettle();
            expect(find.text('Late old-account payload'), findsNothing);
            await registry.invalidateAccount('sample.two');
            await tester.pumpAndSettle();
            expect(
              tester.widget<SourceFailure>(failure).error,
              same(_AuthFailureRegistry.failure),
            );
            await registry.invalidateAccount('sample.one');
            await tester.pumpAndSettle();
            expect(
              tester.widget<SourceFailure>(failure).error,
              isA<PluginExecutionException>().having(
                (e) => e.code,
                'code',
                'auth_changed',
              ),
            );
            expect(find.text('Synthetic sign-in required'), findsNothing);
            expect(find.text('Late old-account payload'), findsNothing);
            expect(tester.takeException(), isNull);
            await tester.pumpWidget(const SizedBox.shrink());
          },
        );
      }
    }
  }
}
