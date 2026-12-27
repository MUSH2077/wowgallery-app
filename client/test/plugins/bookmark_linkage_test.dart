import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/bookmark_linkage.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import '../features/source_host_test.dart' show fixture, FixtureRegistry;

class _Registry extends FixtureRegistry {
  _Registry(super.store);
  bool failFollow = false;
  void Function()? whenFollowing;
  @override
  Future<Map<String, dynamic>> call(
    String id,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  }) async {
    calls.add(operation);
    whenFollowing?.call();
    if (failFollow) throw StateError('follow failed');
    return {'ok': true};
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final work = SourceWork.fromJson('sample.one', {
    'id': '42',
    'creator': {'id': '7'},
    'assets': [
      {'id': 'page', 'mimeType': 'image/png'},
    ],
  });
  test('direct, edited and journaled favorites need positive receipts', () {
    expect(bookmarkConfirmed({'ok': true}, true), isTrue);
    expect(
      bookmarkConfirmed(
        {'isFavorite': true, 'confirmed': true},
        true,
        journaled: true,
      ),
      isTrue,
    );
    for (final result in <Map<String, dynamic>>[
      {},
      {'ok': true},
      {'isFavorite': true},
      {'confirmed': false, 'isFavorite': true},
      {'confirmed': true, 'isFavorite': false},
      {'confirmed': true},
    ]) {
      expect(bookmarkConfirmed(result, true, journaled: true), isFalse);
    }
  });
  test('overlapping card and detail intents execute one write', () async {
    final registry = await fixture();
    final gate = Completer<void>();
    var writes = 0;
    Future<void> run() => withBookmarkIntent(registry, work.ref, () async {
      writes++;
      await gate.future;
    });
    final first = run();
    await run();
    gate.complete();
    await first;
    expect(writes, 1);
    await run();
    expect(writes, 2);
  });
  for (final mode in [
    'both',
    'off',
    'already',
    'pending',
    'changed',
    'failed follow',
    'download origin',
  ]) {
    test('bookmark effects $mode', () async {
      final registry = _Registry((await fixture()).store);
      await registry.store.save(
        registry.store
            .find(work.instanceId)
            .copyWith(
              config: {
                'followAfterBookmark': mode != 'off',
                'downloadAfterBookmark': mode != 'off',
              },
            ),
      );
      var current = true, downloads = 0, errors = 0;
      registry.failFollow = mode == 'failed follow';
      if (mode == 'changed') registry.whenFollowing = () => current = false;
      await afterBookmark(
        registry,
        work,
        wasFavorite: mode == 'already',
        receipt: {'confirmed': mode != 'pending', 'isFavorite': true},
        journaled: true,
        current: () => current,
        onFailure: (_) => errors++,
        download: mode == 'download origin'
            ? null
            : (_) async {
                downloads++;
              },
      );
      expect(
        registry.calls.where((v) => v == 'follow'),
        hasLength(
          ['both', 'changed', 'failed follow', 'download origin'].contains(mode)
              ? 1
              : 0,
        ),
      );
      expect(downloads, ['both', 'failed follow'].contains(mode) ? 1 : 0);
      expect(errors, mode == 'failed follow' ? 1 : 0);
    });
  }
}
