import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/plugins/byte_range_transport.dart';

void main() {
  test(
    'a controlled range reads only requested bytes and honors revocation',
    () async {
      var current = true;
      final reads = <(int, int)>[];
      final adapter = ByteRangeTransport(
        size: 1000000,
        mimeType: 'audio/mpeg',
        isCurrent: () => current,
        read: (offset, length) async {
          reads.add((offset, length));
          return Uint8List.fromList(
            List.generate(length, (i) => (offset + i) % 256),
          );
        },
      );
      final body = await adapter.fetch(
        RequestOptions(
          path: 'https://resource.invalid/',
          headers: {'Range': 'bytes=100-109'},
        ),
        null,
        null,
      );
      expect(body.statusCode, 206);
      expect(body.headers['content-range'], ['bytes 100-109/1000000']);
      expect(
        await body.stream.expand((v) => v).toList(),
        List.generate(10, (i) => 100 + i),
      );
      expect(reads, [(100, 10)]);
      current = false;
      await expectLater(
        adapter.fetch(
          RequestOptions(path: 'https://resource.invalid/'),
          null,
          null,
        ),
        throwsA(isA<StateError>()),
      );
    },
  );
}
