import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/core/config.dart';

void main() {
  test('normalizes LAN base URLs', () {
    expect(
      normalizeBaseUrl('192.0.2.100:8818/'),
      'http://192.0.2.100:8818',
    );
    expect(normalizeBaseUrl('https://gallery.test/'), 'https://gallery.test');
    expect(normalizeBaseUrl(''), '');
  });

  test('validates an API root instead of the admin web or a nested path', () {
    expect(validateServerBaseUrl('http://192.0.2.100:8818'), isNull);
    expect(validateServerBaseUrl('https://gallery.test'), isNull);
    expect(
      validateServerBaseUrl('http://192.0.2.100:13000'),
      contains('管理网页端口'),
    );
    expect(
      validateServerBaseUrl('http://192.0.2.100:8818/api/v1'),
      contains('根地址'),
    );
    expect(validateServerBaseUrl('ftp://gallery.test'), contains('HTTP'));
  });
}
