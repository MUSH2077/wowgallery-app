import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';

import 'image_search_role_test.dart' show roleRegistry, searchDeclaration;

void main() {
  test('an auth error never replays an image search operation', () async {
    final f = await roleRegistry(
      searchDeclaration(auth: {'refreshOperation': 'refreshAuth'}),
      onOperation: (request, _) async => request['operation'] == 'imageSearch'
          ? {'_error': 'Synthetic upload rejected', 'code': 'auth'}
          : {'ok': true},
    );
    await expectLater(
      f.registry.call('role.one', 'imageSearch', {'inputHandle': 'test-input'}),
      throwsA(
        isA<PluginExecutionException>().having((e) => e.code, 'code', 'auth'),
      ),
    );
    expect(f.runtime.operations.where((v) => v == 'imageSearch'), hasLength(1));
    expect(f.runtime.operations.where((v) => v == 'refreshAuth'), hasLength(1));
  });

  test('an image search cannot opt into public-read renewal bypass', () async {
    final f = await roleRegistry(
      searchDeclaration(
        auth: {
          'refreshOperation': 'refreshAuth',
          'publicReads': [
            {'operation': 'imageSearch'},
          ],
        },
      ),
      extraCapabilities: ['auth.publicReads'],
    );
    await f.registry.call('role.one', 'imageSearch', {});
    expect(f.runtime.operations.where((v) => v == 'refreshAuth'), hasLength(1));
  });

  test('equal image search parameters never share one execution', () async {
    final release = Completer<void>(), firstStarted = Completer<void>();
    var searches = 0;
    final f = await roleRegistry(
      {
        ...searchDeclaration(),
        'performance': {
          'coalesceReadOperations': ['imageSearch'],
        },
      },
      onOperation: (request, _) async {
        searches++;
        if (!firstStarted.isCompleted) firstStarted.complete();
        await release.future;
        return {'ok': true};
      },
    );
    final first = f.registry.call('role.one', 'imageSearch', {
      'attemptId': 'same',
    });
    await firstStarted.future;
    final second = f.registry.call('role.one', 'imageSearch', {
      'attemptId': 'same',
    });
    try {
      // Drain interpreter-preparation microtasks without a timing assertion.
      await Future<void>.delayed(Duration.zero);
      expect(searches, 2);
    } finally {
      release.complete();
      await Future.wait([first, second]);
    }
  });
}
