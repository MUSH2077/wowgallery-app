import 'dart:collection';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/source_widgets.dart';
import 'package:wowgallery/plugins/source_registry.dart';
import 'source_host_test.dart' show fixture;

class _ObservedPublicData extends MapBase<String, dynamic> {
  final backing = <String, dynamic>{'label': 'initial'};
  final observed = <String>[];
  @override
  Iterable<String> get keys {
    observed.add(backing['label'] as String);
    return backing.keys;
  }

  @override
  dynamic operator [](Object? key) => backing[key];
  @override
  void operator []=(String key, dynamic value) => backing[key] = value;
  @override
  void clear() => backing.clear();
  @override
  dynamic remove(Object? key) => backing.remove(key);
}

void main() {
  testWidgets('card defers public metadata traversal until the menu opens', (
    tester,
  ) async {
    final registry = await fixture();
    final data = _ObservedPublicData();
    final work = SourceWork.fromJson('sample.one', {
      'id': 'card',
      'title': 'Card',
      'assets': [],
      'stats': data,
    });
    addTearDown(registry.disposeCache);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sourceRegistryProvider.overrideWith((ref) async => registry),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 350,
                child: SourceWorkCard(registry, work),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Card'), findsOneWidget);
    expect(data.observed, isEmpty);
    data.backing['label'] = 'current';
    await tester.longPress(find.byType(SourceWorkCard));
    await tester.pumpAndSettle();
    expect(find.text('作品入库'), findsOneWidget);
    expect(data.observed, isNotEmpty);
    expect(data.observed.every((value) => value == 'current'), isTrue);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });
}
