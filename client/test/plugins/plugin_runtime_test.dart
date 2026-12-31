import 'package:flutter_test/flutter_test.dart';
import 'dart:io';
import 'dart:convert';
import 'package:wowgallery/plugins/manga_performance_trace.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';

void main() {
  test(
    'repeated source keeps globals, requests and host contexts isolated',
    () async {
      const source = '''
int seen = 0;
Future<dynamic> sourcePlugin(Map request) async {
  seen++;
  final credentials = await hostCall('credentials', {});
  return {'seen': seen, 'secret': credentials['secret'], 'value': request['value']};
}
''';
      for (final account in ['A', 'B', 'A']) {
        final result = await const PluginRuntime().execute(
          source: source,
          request: {'value': account},
          host: (_, __) async => {'secret': 'synthetic-$account'},
        );
        expect(result, {
          'seen': 1,
          'secret': 'synthetic-$account',
          'value': account,
        });
      }
    },
  );
  test('source updates cannot execute a previous program', () async {
    for (final value in [11, 22, 11]) {
      expect(
        await const PluginRuntime().execute(
          source: 'dynamic sourcePlugin(Map r) => {"value":$value};',
          request: {},
          host: (_, __) async => null,
        ),
        {'value': value},
      );
    }
  });
  test(
    'repeated source preserves cancellation and a fresh later request',
    () async {
      const source = '''
Future<dynamic> sourcePlugin(Map request) async {
  if (request['wait'] == true) await hostCall('wait', {});
  return {'ok': true};
}
''';
      expect(
        await const PluginRuntime().execute(
          source: source,
          request: {},
          host: (_, __) async => null,
        ),
        {'ok': true},
      );
      final cancel = PluginCancellation();
      await expectLater(
        const PluginRuntime().execute(
          source: source,
          request: {'wait': true},
          cancellation: cancel,
          host: (_, __) async {
            cancel.cancel();
            return null;
          },
        ),
        throwsA(
          isA<PluginExecutionException>().having(
            (e) => e.code,
            'code',
            'cancelled',
          ),
        ),
      );
      expect(
        await const PluginRuntime().execute(
          source: source,
          request: {},
          host: (_, __) async => null,
        ),
        {'ok': true},
      );
    },
  );
  test('repeated source applies each execution step budget', () async {
    const source =
        'dynamic sourcePlugin(Map r) { int n=0; while(n<300) {n++;} return n; }';
    expect(
      await const PluginRuntime().execute(
        source: source,
        request: {},
        host: (_, __) async => null,
      ),
      300,
    );
    await expectLater(
      const PluginRuntime(
        maxSteps: 10,
      ).execute(source: source, request: {}, host: (_, __) async => null),
      throwsA(isA<PluginExecutionException>()),
    );
  });
  test('large source remains executable without a syntax cache entry', () async {
    final source =
        '/*${List.filled(200 * 1024, "x").join()}*/ dynamic sourcePlugin(Map r) => {"ok":true};';
    for (var i = 0; i < 2; i++) {
      expect(
        await const PluginRuntime().execute(
          source: source,
          request: {},
          host: (_, __) async => null,
        ),
        {'ok': true},
      );
    }
  });
  test(
    'bridge round trips large Unicode JSON and detaches mutable host results',
    () async {
      final response = <String, dynamic>{
        'text': List.filled(10000, '正文\\"\n🎨').join(),
        'nested': [
          null,
          true,
          {'count': 3},
        ],
      };
      final result = await const PluginRuntime().execute(
        source: '''
Future<dynamic> sourcePlugin(Map request) async {
  final result = await hostCall('read', {'filter': request['filter']});
  result['nested'][2]['count'] = 4;
  return result;
}
''',
        request: {
          'filter': {'value': '实时🎨', 'cursor': null},
        },
        host: (_, arguments) async {
          expect(arguments['filter'], {'value': '实时🎨', 'cursor': null});
          return response;
        },
      );
      expect((result as Map)['text'], response['text']);
      expect(result['nested'], [
        null,
        true,
        {'count': 4},
      ]);
      expect(response['nested'], [
        null,
        true,
        {'count': 3},
      ]);
    },
  );
  test('scripts cannot read arbitrary files through dart io', () async {
    final root = await Directory.systemTemp.createTemp('plugin-denied-');
    addTearDown(() => root.delete(recursive: true));
    final file = await File(
      '${root.path}/fixture.txt',
    ).writeAsString('synthetic private data');
    for (var attempt = 0; attempt < 2; attempt++) {
      await expectLater(
        const PluginRuntime(deadline: Duration(seconds: 3)).execute(
          source:
              "import 'dart:io'; dynamic sourcePlugin(Map request) => File(${jsonEncode(file.path)}).readAsStringSync();",
          request: {},
          host: (op, args) async => null,
        ),
        throwsA(isA<PluginExecutionException>()),
      );
    }
  });
  test(
    'invalid host JSON is a structured failure rather than an unhandled error',
    () async {
      await expectLater(
        const PluginRuntime().execute(
          source:
              "Future<dynamic> sourcePlugin(Map request) async => await hostCall('invalid', {});",
          request: {},
          host: (_, arguments) async => Object(),
        ),
        throwsA(isA<PluginExecutionException>()),
      );
    },
  );

  test('caller can cancel a running request before its deadline', () async {
    final cancellation = PluginCancellation();
    var cleanedUp = false;
    final result = const PluginRuntime().execute(
      source:
          "Future<dynamic> sourcePlugin(Map request) async => await hostCall('wait', {});",
      request: {},
      host: (_, arguments) async {
        cancellation.cancel();
        return null;
      },
      cancellation: cancellation,
      onCancel: () => cleanedUp = true,
    );
    await expectLater(
      result,
      throwsA(
        isA<PluginExecutionException>().having(
          (value) => value.code,
          'code',
          'cancelled',
        ),
      ),
    );
    expect(cleanedUp, isTrue);
  });
  test(
    'downloaded source executes async host calls and returns JSON',
    () async {
      final runtime = PluginRuntime();
      final result = await runtime.execute(
        source: '''
Future<dynamic> sourcePlugin(Map request) async {
  final response = await hostCall('http', {'path': '/posts'});
  return {'title': response['title'], 'instance': request['instanceId']};
}
''',
        request: {'instanceId': 'account-a'},
        host: (operation, arguments) async => {'title': 'A downloaded plugin'},
      );
      expect(result, {'title': 'A downloaded plugin', 'instance': 'account-a'});
    },
  );

  test('runaway code is stopped without blocking another source', () async {
    final runtime = PluginRuntime(maxSteps: 500);
    await expectLater(
      runtime.execute(
        source: 'dynamic sourcePlugin(Map request) { while (true) {} }',
        request: {},
        host: (operation, arguments) async => null,
      ),
      throwsA(isA<PluginExecutionException>()),
    );
    expect(
      await runtime.execute(
        source: "dynamic sourcePlugin(Map request) => {'ok': true};",
        request: {},
        host: (operation, arguments) async => null,
      ),
      {'ok': true},
    );
  });

  test('a waiting host request is cancelled at the total deadline', () async {
    var cancelled = false;
    final runtime = PluginRuntime(deadline: const Duration(seconds: 2));
    await expectLater(
      runtime.execute(
        source:
            "Future<dynamic> sourcePlugin(Map request) async => await hostCall('wait', {});",
        request: {},
        host: (operation, arguments) async {
          await Future<void>.delayed(const Duration(seconds: 10));
          return null;
        },
        onCancel: () => cancelled = true,
      ),
      throwsA(isA<PluginExecutionException>()),
    );
    expect(cancelled, isTrue);
  });

  test(
    'multi-slot LRU syntax cache retains alternating sources and records trace',
    () async {
      PluginRuntime.clearSyntaxCache();
      PluginRuntime.resetSyntaxCacheStats();
      MangaPerformanceTrace.setEnabledForTest(true);
      addTearDown(() {
        MangaPerformanceTrace.setEnabledForTest(false);
        PluginRuntime.clearSyntaxCache();
      });

      final srcA = "dynamic sourcePlugin(Map r) => {'id': 'A', 'v': r['v']};";
      final srcB = "dynamic sourcePlugin(Map r) => {'id': 'B', 'v': r['v']};";

      expect(
        await const PluginRuntime().execute(
          source: srcA,
          request: {'v': 1},
          host: (_, __) async => null,
        ),
        {'id': 'A', 'v': 1},
      );
      expect(
        await const PluginRuntime().execute(
          source: srcB,
          request: {'v': 2},
          host: (_, __) async => null,
        ),
        {'id': 'B', 'v': 2},
      );
      // Alternating back to A must hit the multi-slot LRU cache.
      expect(
        await const PluginRuntime().execute(
          source: srcA,
          request: {'v': 3},
          host: (_, __) async => null,
        ),
        {'id': 'A', 'v': 3},
      );
      expect(PluginRuntime.syntaxCacheHits, 1);
      expect(PluginRuntime.syntaxCacheMisses, 2);
      expect(PluginRuntime.syntaxCacheLength, 2);

      // Exceed max 6 entries and verify bounded eviction.
      for (var i = 0; i < 8; i++) {
        await const PluginRuntime().execute(
          source: "dynamic sourcePlugin(Map r) => {'n': $i};",
          request: {},
          host: (_, __) async => null,
        );
      }
      expect(PluginRuntime.syntaxCacheLength, 6);

      final events = MangaPerformanceTrace.snapshotAndClear();
      expect(events.any((e) => e.stage == 'plugin_exec'), isTrue);
      expect(
        events.any((e) => e.stage == 'plugin_exec' && e.cacheHit == true),
        isTrue,
      );

      PluginRuntime.clearSyntaxCache();
      expect(PluginRuntime.syntaxCacheLength, 0);
    },
  );
}
