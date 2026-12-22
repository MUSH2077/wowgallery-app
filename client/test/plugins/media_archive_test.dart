import 'dart:typed_data';
import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/plugins/media_archive.dart';

Uint8List zipFiles(Map<String, List<int>> entries) {
  final archive = Archive();
  for (final e in entries.entries) {
    archive.add(ArchiveFile.bytes(e.key, e.value));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

void main() {
  test('frame reads follow explicit names without reordering the archive', () {
    final zip = MediaArchive(
      zipFiles({
        '10.png': [10],
        '2.png': [2],
        '1.png': [1],
        'note.txt': [42],
      }),
    );
    expect(zip.entries, ['10.png', '2.png', '1.png', 'note.txt']);
    expect(zip.read('2.png'), [2]);
  });
  test('bad paths, broken data and expansion limits fail before exposure', () {
    for (final name in [
      '../escape.png',
      '/absolute.png',
      'C:/escape.png',
      r'..\escape.png',
    ]) {
      expect(
        () => MediaArchive(
          zipFiles({
            name: [1],
          }),
        ),
        throwsFormatException,
      );
    }
    expect(
      () => MediaArchive(Uint8List.fromList([1, 2, 3])),
      throwsFormatException,
    );
    final zip = zipFiles({'page.png': List.filled(4096, 0)});
    expect(() => MediaArchive(zip, maxEntryBytes: 2048), throwsFormatException);
    final broken = Uint8List.fromList(zip)..[35] ^= 0xff;
    expect(() => MediaArchive(broken).read('page.png'), throwsFormatException);
  });
}
