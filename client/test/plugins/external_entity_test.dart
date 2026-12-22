import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/library/external_entity.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import '../features/source_host_test.dart' show FixtureRegistry, fixture;

class ExternalFixture extends FixtureRegistry {
  ExternalFixture(super.store);
  Completer<void>? describing;
  int submitted = 0;
  @override
  Future<SourceDescription> descriptionFor(
    String id, {
    PluginCancellation? cancellation,
  }) async {
    if (describing != null) {
      await (cancellation?.wait(describing!.future) ?? describing!.future);
    }
    cancellation?.check();
    return SourceDescription.fromJson({
      'operations': ['prepare', 'submit'],
      'externalActions': [
        {
          'id': 'capture',
          'label': '远端登记',
          'target': 'work',
          'prepare': 'prepare',
          'submit': 'submit',
        },
      ],
    });
  }

  @override
  Future<Map<String, dynamic>> call(
    String id,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  }) async {
    if (operation == 'submit') submitted++;
    return {'fields': [], 'ok': true};
  }
}

void main() {
  test(
    'prepared remote form cannot submit under a replacement account or address',
    () async {
      final registry = ExternalFixture((await fixture()).store);
      final entity = ExternalEntity.work(
        registry.store.find('sample.one'),
        SourceWork.fromJson('sample.one', {'id': 'work', 'title': '公开资料'}),
      );
      final session = await registry.prepareExternal(
        'sample.two',
        'capture',
        entity,
      );
      await registry.invalidateAccount(
        'sample.two',
        revokeFavoriteCovers: false,
      );
      await expectLater(
        registry.submitExternal(session, {}),
        throwsA(
          isA<PluginExecutionException>().having(
            (e) => e.code,
            'code',
            'auth_changed',
          ),
        ),
      );
      expect(registry.submitted, 0);
      final current = await registry.prepareExternal(
        'sample.two',
        'capture',
        entity,
      );
      await registry.store.save(
        registry.store
            .find('sample.two')
            .copyWith(config: {'baseUrl': 'https://other.example'}),
      );
      await expectLater(
        registry.submitExternal(current, {}),
        throwsA(isA<PluginExecutionException>()),
      );
      expect(registry.submitted, 0);
    },
  );
  test('closing preparation cancels its capability read', () async {
    final registry = ExternalFixture((await fixture()).store)
      ..describing = Completer<void>();
    final token = PluginCancellation();
    final prepared = registry.prepareExternal(
      'sample.two',
      'capture',
      ExternalEntity.work(
        registry.store.find('sample.one'),
        SourceWork.fromJson('sample.one', {'id': '9'}),
      ),
      cancellation: token,
    );
    final rejected = expectLater(
      prepared,
      throwsA(
        isA<PluginExecutionException>().having(
          (e) => e.code,
          'code',
          'cancelled',
        ),
      ),
    );
    token.cancel();
    await rejected;
    registry.describing!.complete();
    expect(registry.submitted, 0);
  });
  test('source package cannot declare ownership of a host action', () {
    expect(
      () => SourceExternalAction.fromJson({
        'id': 'fake',
        'label': '图库',
        'target': 'work',
        'prepare': 'prepare',
        'owner': 'host',
      }),
      throwsFormatException,
    );
  });
}
