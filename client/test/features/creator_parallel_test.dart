import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/source_detail.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'gallery_creator_pages_test.dart' show CreatorRegistry;
import 'gallery_preview_settings_test.dart' show app;
import 'source_host_test.dart' show fixture;

class _GatedCreator extends CreatorRegistry {
  _GatedCreator(super.store, super.file, this.parallel);
  final bool parallel;
  final gate = Completer<void>();

  @override
  Future<Map<String, dynamic>> call(
    String id,
    String op,
    Map<String, dynamic> args, {
    PluginCancellation? cancellation,
  }) async {
    if (op == 'creator') await gate.future;
    final data = await super.call(id, op, args, cancellation: cancellation);
    if (op == 'describe') {
      data['performance'] = {'parallelCreatorWorks': parallel};
      data['creatorIntegration'] = {
        'streams': [
          {
            'id': 'illust',
            'operation': 'creatorWorks',
            'label': '插画',
            'parameters': {'type': 'illust'},
            'timestampKind': 'published',
          },
        ],
      };
    }
    if (op == 'creator') {
      (data['pages'] as List).first['parameters'] = {'type': 'illust'};
    }
    return data;
  }
}

void main() {
  for (final enabled in [true, false]) {
    testWidgets('creator first tab overlaps only when declared ($enabled)', (
      tester,
    ) async {
      final registry = _GatedCreator(
        (await fixture()).store,
        File('unused'),
        enabled,
      );
      await tester.pumpWidget(
        app(registry, const SourceCreator(CreatorRef('sample.one', 'author'))),
      );
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 25));
      }
      final initial = registry.reads.where(
        (r) => r['op'] == 'creatorWorks' && r['cursor'] == null,
      );
      expect(initial, hasLength(enabled ? 1 : 0));
      expect(find.text('illust-0'), findsNothing);
      registry.gate.complete();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(initial, hasLength(1));
      expect(initial.single['id'], 'author');
      expect(initial.single['type'], 'illust');
      await tester.tap(find.text('漫画').first);
      await tester.pumpAndSettle();
      expect(
        registry.reads.where(
          (r) => r['type'] == 'manga' && r['cursor'] == null,
        ),
        hasLength(1),
      );
    });
  }
}
