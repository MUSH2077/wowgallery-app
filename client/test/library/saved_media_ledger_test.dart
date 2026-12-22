import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/core/host_cache.dart';
import 'package:wowgallery/library/saved_media_ledger.dart';
import 'package:wowgallery/core/local_snapshot.dart';

void main() {
  test(
    'cancelled saved-media measurement never starts the next batch',
    () async {
      final token = MeasurementToken();
      var calls = 0;
      await expectLater(
        SavedMediaLedger.measure(
          [for (var i = 0; i < 150; i++) (instance: 'one', uri: 'file:///$i')],
          check: token.check,
          stat: (uris) async {
            calls++;
            expect(uris, hasLength(64));
            token.cancel();
            return CacheUsage(64, uris.length);
          },
        ),
        throwsA(isA<MeasurementCancelled>()),
      );
      expect(calls, 1);
    },
  );
  test(
    'shared saved files are counted once and unknown bytes are not zero',
    () async {
      final measured = <String>[];
      final ledger = await SavedMediaLedger.measure(
        [
          (instance: 'one', uri: 'file:///shared'),
          (instance: 'two', uri: 'file:///shared'),
          (instance: 'one', uri: 'content://unknown'),
        ],
        stat: (uris) async {
          measured.addAll(uris);
          return uris.contains('content://unknown')
              ? const CacheUsage(null, 1, unreadable: 1)
              : const CacheUsage(7, 1);
        },
      );
      expect(measured.toSet(), {'file:///shared', 'content://unknown'});
      expect(measured, hasLength(2));
      expect(ledger.total.files, 2);
      expect(ledger.total.bytes, isNull);
      expect(ledger.byInstance[null]!.bytes, 7);
      expect(ledger.byInstance['one']!.bytes, isNull);
    },
  );
}
