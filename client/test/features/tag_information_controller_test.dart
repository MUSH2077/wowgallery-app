import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/features/source_host/tag_information_controller.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';

void main() {
  test(
    'groups fail/retry/page independently and cache the loaded page',
    () async {
      var fail = true;
      final requests = <String>[];
      final controller = TagInformationController(
        tag: 'tag',
        operations: ['wiki', 'tagAliases', 'tagImplicationsOut'],
        context: () => 'one',
        read: (op, params, token) async {
          requests.add(op);
          if (op == 'tagAliases' && fail) throw StateError('offline');
          return op == 'wiki'
              ? {
                  'records': [
                    {'title': 'wiki'},
                  ],
                }
              : {
                  'tags': [
                    {'name': 'a'},
                    if (params['cursor'] != null) {'name': 'b'},
                  ],
                  'cursor': params['cursor'] == null ? {'page': 2} : null,
                };
        },
      );
      addTearDown(controller.dispose);
      await controller.loadAll();
      expect(controller.sections['wiki']!.records, hasLength(1));
      expect(controller.sections['tagAliases']!.error, isNotNull);
      expect(controller.sections['tagImplicationsOut']!.tags, ['a']);
      fail = false;
      await controller.load('tagAliases');
      await controller.load('tagAliases');
      expect(controller.sections['tagAliases']!.tags, ['a', 'b']);
      expect(requests.where((v) => v == 'wiki'), hasLength(1));
      await controller.load('tagAliases');
      expect(requests.where((v) => v == 'tagAliases'), hasLength(3));
    },
  );

  test(
    'cycle in page cursor fails without committing duplicate rows or auto requests',
    () async {
      var reads = 0;
      final controller = TagInformationController(
        tag: 'tag',
        operations: ['tagAliases'],
        context: () => 'one',
        read: (_, params, token) async {
          reads++;
          return {
            'tags': [
              {'name': 'a'},
            ],
            'cursor': {'page': 2},
          };
        },
      );
      addTearDown(controller.dispose);
      await controller.loadAll();
      await controller.load('tagAliases');
      expect(reads, 2);
      expect(controller.sections['tagAliases']!.error, isA<FormatException>());
      expect(controller.sections['tagAliases']!.tags, ['a']);
    },
  );

  for (final reason in ['account', 'cancel', 'dispose']) {
    test('late completion after $reason cannot update the page', () async {
      var context = 'account-1';
      final response = Completer<Map<String, dynamic>>();
      late PluginCancellation token;
      final controller = TagInformationController(
        tag: 'same-id',
        operations: ['tagAliases'],
        context: () => context,
        read: (_, params, cancellation) {
          token = cancellation;
          return response.future;
        },
      );
      final pending = controller.loadAll();
      if (reason == 'account') context = 'account-2';
      if (reason == 'cancel') controller.invalidate();
      if (reason == 'dispose') controller.dispose();
      response.complete({
        'tags': [
          {'name': 'stale'},
        ],
      });
      await pending;
      expect(controller.sections.values.expand((v) => v.tags), isEmpty);
      if (reason != 'account') expect(token.isCancelled, true);
      if (reason != 'dispose') controller.dispose();
    });
  }

  test(
    'canonical change fails atomically and retry reloads only aliases',
    () async {
      var canonical = 'first';
      final requests = <String>[];
      final controller = TagInformationController(
        tag: 'tag',
        operations: ['wiki', 'tagAliases'],
        context: () => 'one',
        read: (op, params, token) async {
          requests.add(op);
          if (op == 'wiki') {
            return {
              'records': [
                {'title': 'retained'},
              ],
            };
          }
          return {
            'canonicalName': canonical,
            'tags': [
              {'name': canonical},
            ],
            'cursor': {'page': params['cursor'] == null ? 2 : 3},
          };
        },
      );
      addTearDown(controller.dispose);
      await controller.loadAll();
      canonical = 'second';
      await controller.load('tagAliases');
      expect(
        (controller.sections['tagAliases']!.error as FormatException).message,
        'tagInformationCanonicalChanged',
      );
      expect(controller.sections['tagAliases']!.tags, ['first']);
      expect(controller.sections['tagAliases']!.canonicalName, 'first');
      await controller.reload('tagAliases');
      expect(controller.sections['tagAliases']!.tags, ['second']);
      expect(controller.sections['tagAliases']!.canonicalName, 'second');
      expect(requests.where((v) => v == 'wiki'), hasLength(1));
    },
  );

  test(
    'credential renewal in unchanged context preserves accepted results',
    () async {
      final response = Completer<Map<String, dynamic>>();
      final controller = TagInformationController(
        tag: 'tag',
        operations: ['tagAliases'],
        context: () => 'instance-1/account-1',
        read: (_, params, token) => response.future,
      );
      addTearDown(controller.dispose);
      final pending = controller.loadAll();
      response.complete({
        'tags': [
          {'name': 'renewed'},
        ],
      });
      await pending;
      expect(controller.sections['tagAliases']!.tags, ['renewed']);
    },
  );
}
