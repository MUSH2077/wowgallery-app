import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/core/local_snapshot.dart';
import 'package:wowgallery/library/host_database.dart';
import 'package:wowgallery/features/source_host/library_statistics_settings.dart';
import '../features/observability_settings_test.dart'
    show CachedSettingsRegistry;
import '../features/source_host_test.dart' show fixture;

class GatedActivityRegistry extends CachedSettingsRegistry {
  GatedActivityRegistry(super.store) {
    declaration = SourceDescription.fromJson({
      'auth': {'kind': 'none'},
    });
  }
  final gate = Completer<String?>();
  final reads = <String>[];
  var databaseReads = 0;
  @override
  Future<HostDatabase> get hostDatabase {
    databaseReads++;
    return super.hostDatabase;
  }

  @override
  Future<String?> readerAccount(String id, SourceDescription description) {
    reads.add(id);
    return gate.future;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'activity cancellation after first account does not read remaining accounts or SQL',
    () async {
      final registry = GatedActivityRegistry((await fixture()).store);
      addTearDown(registry.disposeCache);
      final token = MeasurementToken();
      final pending = LocalActivitySnapshot.load(registry, check: token.check);
      final rejected = expectLater(
        pending,
        throwsA(isA<MeasurementCancelled>()),
      );
      expect(registry.reads, ['sample.one']);
      token.cancel();
      registry.gate.complete('synthetic-account');
      await rejected;
      expect(registry.reads, ['sample.one']);
      expect(registry.databaseReads, 0);
    },
  );
}
