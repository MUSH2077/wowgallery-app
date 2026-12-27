import 'package:crypto/crypto.dart';

/// Repository selection, publisher identity and code execution are separate
/// decisions. A verified key alone never subscribes or installs anything.
abstract final class DistributionPolicy {
  static const baseIds = {'device', 'webdav', 'smb'};
  // Retirement applies to our signing identities, not unrelated catalogs.
  static bool retiredSite(String id, String? publisher) =>
      const {'pixiv-web', 'danbooru-read'}.contains(id) &&
      (publisher == sites || publisher == legacy || publisher == null);

  static const legacySites = {
    'pixiv',
    'danbooru',
    'x',
    'auto-gallery',
    'bilibili',
    'lofter',
    'mihuashi',
    'iqdb',
    'saucenao',
    'animetrace',
    'tracemoe',
    'yandex',
    'tineye',
    'lenso',
    'ehentai',
  };
  static const base = 'wowgallery.base';
  static const sites = 'wowgallery.sites';
  static const legacy = 'wowgallery';
  static const fingerprints = {
    base: '4ec3e8ef3975e0e1f14c54a9a5bcfd8e323f70d839d67202255561e2f4053e75',
    sites: 'd9e3850d0b48f272ee35628f8f1f2fa71f319f4a2e393f94662bddb37f877f16',
    legacy: 'b5f281ffc07b9b5696b8031289ed817e9328caa29e78d91f27fb16c1d6fabd51',
  };

  static void verifyPublisher(String publisher, List<int> key) {
    final expected = fingerprints[publisher];
    if (expected != null && sha256.convert(key).toString() != expected) {
      throw const FormatException('发布者签名与固定指纹不符');
    }
  }

  static void verifyBase(
    String publisher,
    List<int> key,
    Iterable<dynamic> ids,
  ) {
    verifyPublisher(publisher, key);
    if (publisher != base ||
        ids.length != baseIds.length ||
        !ids.toSet().containsAll(baseIds)) {
      throw const FormatException('内置插件发布者或插件范围不符');
    }
  }
}
