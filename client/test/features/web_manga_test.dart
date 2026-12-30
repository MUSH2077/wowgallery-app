import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/web_manga.dart';

void main() {
  const url = 'https://reader.test/book/abc-123';
  final description = SourceDescription.fromJson({
    'operations': ['getWork', 'beginAuth', 'completeAuth', 'search'],
    'auth': {
      'kind': 'webview',
      'methods': [
        {'id': 'web', 'label': 'Web'},
      ],
    },
    'search': {
      'targets': [
        {'id': 'works', 'label': 'Books'},
      ],
      'urlQueries': [
        {
          'object': 'works',
          'hosts': ['reader.test'],
          'pathPrefix': '/book/',
        },
      ],
    },
  });
  test(
    'web reader accepts only a declared, public work URL on its own origin',
    () {
      final origin = Uri.parse('https://reader.test/');
      expect(webMangaLink(description, url, origin: origin), Uri.parse(url));
      expect(
        webMangaLink(
          description,
          url,
          origin: Uri.parse('https://other.test/'),
        ),
        isNull,
      );
      for (final bad in [
        '$url?state=secret',
        '$url#session',
        '$url/callback',
        'http://reader.test/book/1',
        'https://reader.test:8443/book/1',
        'https://other.test/book/1',
        'https://other@reader.test/book/1',
        'https://reader.test/sign-in',
        'https://reader.test/book/a%2Fb',
      ]) {
        expect(webMangaLink(description, bad, origin: origin), isNull);
      }
      SourceWork work(Map<String, dynamic> changes) =>
          SourceWork.fromJson('one', {
            'id': 'work',
            'type': 'manga',
            'pageUrl': url,
            'mediaComplete': false,
            'assets': [],
            ...changes,
          });
      expect(isWebManga(description, work({})), isTrue);
      expect(isWebManga(description, work({'type': 'illust'})), isFalse);
      expect(
        isWebManga(
          description,
          work({
            'extensions': {'chapters': []},
          }),
        ),
        isFalse,
      );
      expect(isWebManga(description, work({'mediaComplete': true})), isFalse);
    },
  );
  test('callback and credential capture pages cannot import books', () {
    final manifest = PluginManifest.fromJson({
      'id': 'sample',
      'name': 'Sample',
      'version': '1.0.0',
      'sdkMajor': 1,
      'sdk': {'min': '1.24.0', 'maxExclusive': '2.0.0'},
      'publisher': 'test',
      'entry': 'main.dart',
      'requiredHostCapabilities': ['auth.methods', 'search.urlQueries'],
      'permissions': ['auth', 'http'],
      'domains': ['reader.test'],
    });
    const flow = {'kind': 'webview', 'url': 'https://reader.test/'};
    expect(webMangaFlow(manifest, flow), isTrue);
    for (final key in [
      'localStorage',
      'captureCookies',
      'callbackScheme',
      'cookieDomain',
      'autoComplete',
    ]) {
      expect(webMangaFlow(manifest, {...flow, key: true}), isFalse);
    }
  });
}
