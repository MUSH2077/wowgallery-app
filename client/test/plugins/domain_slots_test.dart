import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/host_bridge.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_store.dart';

class _RecordingAdapter implements HttpClientAdapter {
  final List<RequestOptions> requests = [];
  ResponseBody Function(RequestOptions options)? responder;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return responder?.call(options) ??
        ResponseBody.fromString(
          '{"ok":true}',
          200,
          headers: {
            Headers.contentTypeHeader: ['application/json'],
          },
        );
  }

  @override
  void close({bool force = false}) {}
}

Future<SourceStore> _testStore() async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final values = <String, String>{};
  final secrets = SourceSecrets(
    read: (key) async => values[key],
    write: (key, value) async => values[key] = value,
    delete: (key) async => values.remove(key),
  );
  return SourceStore(prefs, secrets);
}

PluginManifest _manifestWithSlots() => PluginManifest.fromJson({
  'id': 'example-site',
  'name': 'Example Site',
  'version': '1.0.0',
  'sdkMajor': 1,
  'sdk': {'min': '1.24.0', 'maxExclusive': '2.0.0'},
  'publisher': 'wowgallery.sites',
  'permissions': ['http', 'auth'],
  'domains': ['api.example.com'],
  'requiredHostCapabilities': ['http.userConfiguredDomains'],
  'domainSlots': [
    {
      'id': 'mediaMirrors',
      'purpose': 'media',
      'label': 'Media mirrors',
      'allowCredentials': false,
      'maxHosts': 4,
    },
    {
      'id': 'communityService',
      'purpose': 'api',
      'label': 'Community service',
      'allowCredentials': false,
      'optInSetting': 'enableCommunity',
      'defaultHosts': ['community.example.org'],
    },
    {
      'id': 'baseEndpoint',
      'purpose': 'api',
      'label': 'Custom mirror',
      'allowCredentials': true,
      'requiresExplicitConfirm': true,
    },
  ],
});

void main() {
  test(
    'SourceDomainHostValidator validates public HTTPS hosts and rejects unsafe values',
    () {
      expect(
        SourceDomainHostValidator.normalizeAndValidate('CDN.Example.COM'),
        'cdn.example.com',
      );
      expect(
        SourceDomainHostValidator.normalizeAndValidate(
          'https://mirror.example.org/',
        ),
        'mirror.example.org',
      );
      expect(
        SourceDomainHostValidator.normalizeAndValidate(
          '*.cdn.example.com',
          allowWildcard: true,
        ),
        '*.cdn.example.com',
      );
      expect(
        SourceDomainHostValidator.normalizeAndValidate(
          '*.cdn.example.com',
          allowWildcard: false,
        ),
        isNull,
      );

      for (final invalid in [
        '',
        '*',
        '*.com',
        'localhost',
        'sub.localhost',
        'nas.local',
        'svc.internal',
        '127.0.0.1',
        '10.0.0.1',
        '192.168.1.2',
        '[::1]',
        'http://cdn.example.com',
        'https://cdn.example.com:8443',
        'https://user@cdn.example.com',
        'https://cdn.example.com/path',
        'bad host.com',
      ]) {
        expect(
          SourceDomainHostValidator.normalizeAndValidate(invalid),
          isNull,
          reason: 'Expected $invalid to be rejected',
        );
      }
    },
  );

  test(
    'PluginManifest enforces http.userConfiguredDomains capability for domainSlots',
    () {
      expect(
        () => PluginManifest.fromJson({
          'id': 'bad-site',
          'name': 'Bad',
          'version': '1.0.0',
          'sdkMajor': 1,
          'sdk': {'min': '1.24.0', 'maxExclusive': '2.0.0'},
          'publisher': 'wowgallery.sites',
          'permissions': ['http'],
          'domains': ['api.example.com'],
          'domainSlots': [
            {'id': 'mediaMirrors', 'purpose': 'media', 'label': 'Mirrors'},
          ],
        }),
        throwsFormatException,
      );

      final manifest = _manifestWithSlots();
      expect(manifest.domainSlots, hasLength(3));
      expect(manifest.domainSlots.last.requiresExplicitConfirm, isTrue);
    },
  );

  test('SourceInstance round-trips userGrantedDomains cleanly', () {
    final instance = SourceInstance(
      id: 'inst-1',
      pluginId: 'example-site',
      name: 'Example',
      userGrantedDomains: const [
        UserDomainGrant(
          slotId: 'mediaMirrors',
          host: '*.edge.example.net',
          grantedAt: '2026-12-24T08:00:00Z',
        ),
      ],
    );
    final decoded = SourceInstance.fromJson(instance.toJson());
    expect(decoded.userGrantedDomains, hasLength(1));
    expect(decoded.userGrantedDomains.single.host, '*.edge.example.net');
  });

  test(
    'HostBridge strips credentials and rejects redirects on non-credential user slots',
    () async {
      final adapter = _RecordingAdapter();
      final dio = Dio(
        BaseOptions(followRedirects: false, validateStatus: (_) => true),
      )..httpClientAdapter = adapter;
      final bridge = SourceHostBridge(
        await _testStore(),
        platformCall: (_, _, _, _) async => null,
        http: dio,
      );
      final manifest = _manifestWithSlots();
      final instance = SourceInstance(
        id: 'inst-1',
        pluginId: manifest.id,
        name: 'Example',
        config: const {'enableCommunity': true},
        userGrantedDomains: const [
          UserDomainGrant(slotId: 'mediaMirrors', host: '*.edge.example.net'),
          UserDomainGrant(
            slotId: 'communityService',
            host: 'community.example.org',
          ),
        ],
      );

      // Non-credential slot strips Cookie, Authorization, and x-csrf-token.
      await bridge.request(manifest, instance, {
        'url': 'https://node1.edge.example.net/video.m4s',
        'headers': {
          'Cookie': 'SESSDATA=secret',
          'Authorization': 'Bearer secret',
          'X-Csrf-Token': 'csrf123',
          'Referer': 'https://api.example.com/',
        },
      }, CancelToken());
      final sentHeaders = adapter.requests.last.headers;
      expect(
        sentHeaders.keys.map((k) => k.toLowerCase()),
        isNot(contains('cookie')),
      );
      expect(
        sentHeaders.keys.map((k) => k.toLowerCase()),
        isNot(contains('authorization')),
      );
      expect(
        sentHeaders.keys.map((k) => k.toLowerCase()),
        isNot(contains('x-csrf-token')),
      );
      expect(sentHeaders['Referer'], 'https://api.example.com/');

      // Non-credential slot rejects 3xx redirects even if redirectPolicy is omitted.
      adapter.responder = (_) => ResponseBody.fromString(
        '',
        302,
        headers: {
          'location': ['https://api.example.com/other'],
        },
      );
      await expectLater(
        bridge.request(manifest, instance, {
          'url': 'https://community.example.org/segments',
        }, CancelToken()),
        throwsA(
          isA<PluginExecutionException>().having(
            (e) => e.code,
            'code',
            'redirect',
          ),
        ),
      );

      // Disabling optInSetting revokes access to communityService immediately.
      final disabledOptIn = instance.copyWith(
        config: const {'enableCommunity': false},
      );
      expect(
        () => bridge.checkUri(
          manifest,
          disabledOptIn,
          Uri.parse('https://community.example.org/segments'),
        ),
        throwsA(
          isA<PluginExecutionException>().having(
            (e) => e.code,
            'code',
            'permission',
          ),
        ),
      );
    },
  );

  test(
    'HostBridge enforces explicit confirmation on credential-bearing slots and blocks redirects',
    () async {
      final adapter = _RecordingAdapter();
      final dio = Dio(
        BaseOptions(followRedirects: false, validateStatus: (_) => true),
      )..httpClientAdapter = adapter;
      final bridge = SourceHostBridge(
        await _testStore(),
        platformCall: (_, _, _, _) async => null,
        http: dio,
      );
      final manifest = _manifestWithSlots();

      // Unconfirmed credential grant is rejected.
      final unconfirmed = SourceInstance(
        id: 'inst-2',
        pluginId: manifest.id,
        name: 'Example',
        userGrantedDomains: const [
          UserDomainGrant(
            slotId: 'baseEndpoint',
            host: 'mirror.example.org',
            allowCredentials: true,
            confirmedCredentials: false,
          ),
        ],
      );
      expect(
        () => bridge.checkUri(
          manifest,
          unconfirmed,
          Uri.parse('https://mirror.example.org/posts.json'),
        ),
        throwsA(
          isA<PluginExecutionException>().having(
            (e) => e.code,
            'code',
            'permission',
          ),
        ),
      );

      // Explicitly confirmed credential grant preserves Authorization while still rejecting redirects.
      final confirmed = SourceInstance(
        id: 'inst-2',
        pluginId: manifest.id,
        name: 'Example',
        userGrantedDomains: const [
          UserDomainGrant(
            slotId: 'baseEndpoint',
            host: 'mirror.example.org',
            allowCredentials: true,
            confirmedCredentials: true,
          ),
        ],
      );
      await bridge.request(manifest, confirmed, {
        'url': 'https://mirror.example.org/posts.json',
        'headers': {'Authorization': 'Basic dXNlcjpwYXNz'},
      }, CancelToken());
      expect(
        adapter.requests.last.headers['Authorization'],
        'Basic dXNlcjpwYXNz',
      );

      // Non-credential slot cannot satisfy requireCredentials=true (e.g. WebView auth).
      final mediaOnly = SourceInstance(
        id: 'inst-3',
        pluginId: manifest.id,
        name: 'Example',
        userGrantedDomains: const [
          UserDomainGrant(slotId: 'mediaMirrors', host: 'cdn.example.org'),
        ],
      );
      expect(
        () => bridge.checkUri(
          manifest,
          mediaOnly,
          Uri.parse('https://cdn.example.org/login'),
          requireCredentials: true,
        ),
        throwsA(
          isA<PluginExecutionException>().having(
            (e) => e.code,
            'code',
            'permission',
          ),
        ),
      );
    },
  );
}
