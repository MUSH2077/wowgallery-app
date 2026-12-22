import 'package:flutter_test/flutter_test.dart';

import 'accepted_work_media_test.dart' as accepted;

void main() {
  test(
    'loaded cover survives guarded renewal but rejects external credentials',
    () async {
      final (registry, platform, _) = await accepted.fixture();
      addTearDown(registry.disposeCache);
      final work = await registry.getWork(accepted.asset.work);
      await registry.mediaForWork(work, accepted.asset);
      expect(registry.cachedCover(work), platform.file);
      await registry.call('one', 'refreshAuth', {});
      expect(registry.cachedCover(work), platform.file);
      await registry.store.secrets.write(
        'one',
        'accessToken',
        'synthetic-external-account',
      );
      expect(registry.cachedCover(work), isNull);
      expect(registry.cachedCoverKind(work), isNull);
    },
  );

  test('cover candidates reject videos and oversized originals', () async {
    final (registry, platform, _) = await accepted.fixture();
    addTearDown(registry.disposeCache);
    final work = await registry.getWork(accepted.asset.work);
    await registry.media(
      accepted.asset,
      hint: {'kind': 'document', 'locator': 'clip', 'mimeType': 'video/mp4'},
    );
    expect(registry.cachedCover(work), isNull);
    registry.invalidateMedia();
    await platform.file.writeAsBytes(List<int>.filled(8 * 1024 * 1024 + 1, 0));
    await registry.mediaForWork(work, accepted.asset);
    expect(registry.cachedCover(work), isNull);
    expect(registry.cachedCoverKind(work), isNull);
  });
}
