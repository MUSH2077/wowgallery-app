import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/gallery_actions.dart';
import 'package:wowgallery/features/source_host/source_widgets.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';

import 'source_host_test.dart' show FixtureRegistry, fixture;

class FailingFormRegistry extends FixtureRegistry {
  FailingFormRegistry(
    super.store, {
    required this.failRead,
    this.failOperation = true,
    this.pending = false,
  });
  final bool failRead;
  final bool failOperation, pending;
  final started = Completer<void>(), release = Completer<void>();
  int pendingReads = 0;
  Map<String, dynamic>? savedValues;

  @override
  Future<Map<String, dynamic>> call(
    String instanceId,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  }) async {
    if ((operation == 'readForm' && failRead) || operation == 'saveForm') {
      if (operation == 'saveForm') savedValues = {...parameters};
      started.complete();
      await release.future;
      if (failOperation) throw StateError('Original form operation failure');
      return {'confirmed': true};
    }
    return {};
  }

  @override
  Future<Map<String, dynamic>?> pendingForm(
    String instance,
    String id,
    Map<String, dynamic> action,
  ) async {
    pendingReads++;
    if (!store.find(instance).enabled) {
      throw const PluginExecutionException('Source disabled', code: 'disabled');
    }
    return pending ? {'_hostFingerprint': 'fixture'} : null;
  }

  @override
  Future<Map<String, dynamic>> confirmPendingForm(
    String instance,
    String id,
    Map<String, dynamic> action, {
    String? expectedFingerprint,
  }) async {
    started.complete();
    await release.future;
    return {'confirmed': true, 'readPerformed': true};
  }
}

void main() {
  testWidgets(
    'a form keeps its own dropdown open and saves the selected value',
    (tester) async {
      final registry = FailingFormRegistry(
        (await fixture()).store,
        failRead: false,
        failOperation: false,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => FilledButton(
                onPressed: () => unawaited(
                  showGalleryAction(
                    context,
                    registry,
                    const WorkRef('sample.one', 'current'),
                    {
                      'id': 'form',
                      'label': 'Form fixture',
                      'operation': 'saveForm',
                      'read': 'readForm',
                      'confirmedWrite': true,
                      'defaults': {'groupId': 'a'},
                      'fields': [
                        {
                          'key': 'groupId',
                          'type': 'select',
                          'label': 'Group',
                          'options': [
                            {'value': 'a', 'label': 'Alpha'},
                            {'value': 'b', 'label': 'Beta'},
                          ],
                        },
                      ],
                    },
                  ),
                ),
                child: const Text('Open form'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open form'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      expect(find.text('Beta').hitTestable(), findsOneWidget);
      await tester.tap(find.text('Beta').hitTestable());
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await tester.pump();
      await tester.runAsync(() => registry.started.future);
      expect(registry.savedValues?['groupId'], 'b');
      registry.release.complete();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
  for (final pending in [false, true]) {
    testWidgets(
      'dismissed form ${pending ? 'confirmation' : 'save'} cannot pop its parent page',
      (tester) async {
        final registry = FailingFormRegistry(
          (await fixture()).store,
          failRead: false,
          failOperation: false,
          pending: pending,
        );
        final navigator = GlobalKey<NavigatorState>();
        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: navigator,
            home: const Scaffold(body: Text('Root page')),
          ),
        );
        unawaited(
          navigator.currentState!.push(
            MaterialPageRoute<void>(
              builder: (context) => Scaffold(
                body: FilledButton(
                  onPressed: () =>
                      unawaited(
                        showGalleryAction(
                          context,
                          registry,
                          const WorkRef('sample.one', 'current'),
                          {
                            'id': 'form',
                            'label': 'Form fixture',
                            'operation': 'saveForm',
                            'read': 'readForm',
                            'confirmedWrite': true,
                          },
                        ),
                      ),
                  child: const Text('Parent page'),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Parent page'));
        await tester.pumpAndSettle();
        await tester.tap(
          pending ? find.byType(TextButton).first : find.text('保存'),
        );
        await tester.pump();
        await tester.runAsync(() => registry.started.future);
        navigator.currentState!.pop();
        await tester.pump(const Duration(milliseconds: 20));
        registry.release.complete();
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('Parent page'), findsOneWidget);
        expect(navigator.currentState!.canPop(), isTrue);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
  for (final failRead in [true, false]) {
    testWidgets(
      'revoked form ${failRead ? 'read' : 'save'} keeps its error without a second failure',
      (tester) async {
        final registry = FailingFormRegistry(
          (await fixture()).store,
          failRead: failRead,
        );
        const action = <String, dynamic>{
          'id': 'form',
          'label': 'Form fixture',
          'scope': 'account',
          'operation': 'saveForm',
          'read': 'readForm',
          'confirmedWrite': true,
          'fields': <Map<String, dynamic>>[],
        };
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => FilledButton(
                  onPressed: () => unawaited(
                    showGalleryAction(
                      context,
                      registry,
                      const WorkRef('sample.one', 'current'),
                      action,
                    ),
                  ),
                  child: const Text('Open form'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open form'));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        if (!failRead) {
          await tester.tap(find.text('保存'));
          await tester.pump();
        }
        await tester.runAsync(() => registry.started.future);
        final pendingBefore = registry.pendingReads;
        await registry.store.save(
          registry.store.find('sample.one').copyWith(enabled: false),
        );
        registry.release.complete();
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(tester.takeException(), isNull);
        expect(find.byType(SourceFailure), findsOneWidget);
        expect(
          find.textContaining('Original form operation failure'),
          findsOneWidget,
        );
        expect(registry.pendingReads, pendingBefore);
        expect(find.byType(LinearProgressIndicator), findsNothing);
        expect(
          tester
              .widget<FilledButton>(find.widgetWithText(FilledButton, '保存'))
              .onPressed,
          isNull,
        );
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
}
