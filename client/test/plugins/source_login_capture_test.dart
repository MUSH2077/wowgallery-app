import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/source_login_capture.dart';

class CaptureFixture {
  Map<String, dynamic> flow = {
    'cookieDomain': 'https://login.example',
    'localStorage': {
      'origin': 'https://login.example',
      'keys': ['session', 'expires'],
    },
  };
  Set<String> permissions = {'auth'};
  List<String> capabilities = ['auth.webStorage'];
  final checkedUris = <Uri>[];
  final scripts = <String>[];
  int cookieReads = 0;
  int revision = 0;
  bool denyOrigin = false;
  Future<String?> Function()? cookieReader;
  Future<Object> Function()? storageReader;
  Object response = jsonEncode({
    'origin': 'https://login.example',
    'values': {'session': 'synthetic-session'},
  });
  Future<Map<String, dynamic>> capture() => captureSourceLoginSession(
    manifest: PluginManifest.fromJson({
      'id': 'sample',
      'name': 'Sample',
      'version': '1.0.0',
      'sdkMajor': 1,
      'publisher': 'fixture',
      'permissions': permissions.toList(),
      'domains': ['login.example'],
      'requiredHostCapabilities': capabilities,
    }),
    flow: flow,
    checkContext: () {
      if (revision != 0) throw StateError('stale context');
    },
    checkUri: (uri) {
      checkedUris.add(uri);
      if (denyOrigin || uri.host != 'login.example') {
        throw const FormatException('domain denied');
      }
    },
    readCookies: (uri) async {
      cookieReads++;
      return cookieReader == null ? 'cookie=value=a' : cookieReader!();
    },
    readJavaScript: (script) async {
      scripts.add(script);
      return storageReader == null ? response : storageReader!();
    },
  );
}

void main() {
  CaptureFixture sessionFixture() {
    final f = CaptureFixture();
    f.capabilities.addAll([
      'auth.webviewAutoComplete',
      'auth.atomicSession',
      'auth.webviewCookies',
      'auth.webviewSessionCookies',
    ]);
    f.flow.addAll({
      'autoComplete': true,
      'captureCookies': true,
      'requiredLocalStorage': ['session'],
      'sessionCookieFallback': {
        'exclude': ['transport'],
        'includeVisible': ['legacy'],
      },
    });
    f.cookieReader = () async =>
        'transport=ignore; metrics=ignore; __Host-session=opaque%2F==; legacy=abc';
    f.response = jsonEncode({
      'origin': 'https://login.example',
      'values': {},
      'visible': ['metrics', 'legacy'],
    });
    return f;
  }

  test(
    'cookie session excludes transport and script-readable analytics',
    () async {
      final f = sessionFixture();
      expect((await f.capture())['cookies'], {
        '__Host-session': 'opaque%2F==',
        'legacy': 'abc',
      });
      expect(f.scripts.single, isNot(contains('opaque')));
      f.cookieReader = () async => 'transport=ignore; metrics=ignore';
      expect((await f.capture())['cookies'], isEmpty);
      f.cookieReader = () async => List.generate(17, (i) => 's$i=x').join('; ');
      await expectLater(f.capture(), throwsFormatException);
    },
  );

  test(
    'session fallback requires explicit grants and the exact same origin',
    () async {
      for (final field in [
        'auth.webviewSessionCookies',
        'auth.webviewCookies',
        'origin',
      ]) {
        final f = sessionFixture();
        if (field == 'origin') {
          f.flow['cookieDomain'] = 'https://other.example';
        } else {
          f.capabilities.remove(field);
        }
        await expectLater(f.capture(), throwsFormatException);
        expect(f.cookieReads, 0);
      }
      final f = sessionFixture()
        ..response = '{"origin":"https://login.example","values":{}}';
      await expectLater(f.capture(), throwsFormatException);
    },
  );
  test(
    'storage cleanup checks the origin and removes only declared keys',
    () async {
      final scripts = <String>[];
      final manifest = PluginManifest.fromJson({
        'id': 'fixture',
        'name': 'Fixture',
        'version': '1.0.0',
        'sdkMajor': 1,
        'publisher': 'test',
        'permissions': ['auth'],
        'requiredHostCapabilities': ['auth.webStorage'],
      });
      final flow = {
        'localStorage': {
          'origin': 'https://login.example',
          'keys': ['session', 'expires'],
        },
      };
      var current = true;
      Future<void> clear() => clearSourceLoginStorage(
        manifest: manifest,
        flow: flow,
        checkContext: () {
          if (!current) throw StateError('stale');
        },
        checkUri: (uri) {
          expect(uri.origin, 'https://login.example');
        },
        readJavaScript: (script) async {
          scripts.add(script);
          return true;
        },
      );
      await clear();
      final script = scripts.single;
      expect(script, contains('location.origin !== "https://login.example"'));
      expect(script, contains('["session","expires"]'));
      expect(
        script.indexOf('location.origin'),
        lessThan(script.indexOf('localStorage.removeItem')),
      );
      expect(script, isNot(contains('localStorage.clear')));
      current = false;
      await expectLater(clear(), throwsStateError);
      expect(scripts, hasLength(1));
    },
  );
  for (final quoted in [false, true]) {
    test(
      'named storage capture supports quoted=$quoted WebView results',
      () async {
        final f = CaptureFixture();
        if (quoted) f.response = jsonEncode(f.response);
        expect(await f.capture(), {
          'cookies': {'cookie': 'value=a'},
          'localStorage': {'session': 'synthetic-session'},
        });
        expect(f.checkedUris.map((u) => u.origin), [
          'https://login.example',
          'https://login.example',
        ]);
        final script = f.scripts.single;
        expect(script, contains('location.origin !== "https://login.example"'));
        expect(script, contains('["session","expires"]'));
        expect(
          script.indexOf('location.origin !=='),
          lessThan(script.indexOf('localStorage.getItem')),
        );
        expect(script, isNot(contains('localStorage.clear')));
        expect(script, isNot(contains('localStorage.setItem')));
      },
    );
  }
  test(
    'legacy cookie-only flow never reads web storage or needs the capability',
    () async {
      final f = CaptureFixture()
        ..flow = {'cookieDomain': 'https://login.example'}
        ..capabilities = [];
      expect(await f.capture(), {
        'cookies': {'cookie': 'value=a'},
      });
      expect(f.scripts, isEmpty);
    },
  );
  test(
    'auth permission and capability are required before reading anything',
    () async {
      for (final missing in ['auth', 'capability']) {
        final f = CaptureFixture();
        if (missing == 'auth') f.permissions = {};
        if (missing == 'capability') f.capabilities = [];
        await expectLater(f.capture(), throwsFormatException);
        expect(f.cookieReads, 0);
        expect(f.scripts, isEmpty);
      }
    },
  );
  test('instance domain grants apply before both capture transports', () async {
    final f = CaptureFixture()..denyOrigin = true;
    await expectLater(f.capture(), throwsFormatException);
    expect(f.cookieReads, 0);
    expect(f.scripts, isEmpty);
  });
  test(
    'cookie capture also rejects paths, credentials and nonstandard ports',
    () async {
      for (final url in [
        'http://login.example',
        'https://login.example/path',
        'https://user@login.example',
        'https://login.example:444',
        'https://login.example?q=x',
      ]) {
        final f = CaptureFixture()..flow = {'cookieDomain': url};
        await expectLater(f.capture(), throwsFormatException);
        expect(f.cookieReads, 0);
        expect(f.scripts, isEmpty);
      }
    },
  );
  test(
    'storage declarations reject unsafe origins and unbounded or duplicate keys',
    () async {
      for (final declaration in [
        {
          'origin': 'http://login.example',
          'keys': ['session'],
        },
        {
          'origin': 'https://login.example:444',
          'keys': ['session'],
        },
        {
          'origin': 'https://user@login.example',
          'keys': ['session'],
        },
        {
          'origin': 'https://login.example/path',
          'keys': ['session'],
        },
        {
          'origin': 'https://login.example?a=b',
          'keys': ['session'],
        },
        {
          'origin': 'https://login.example',
          'keys': ['session', 'session'],
        },
        {
          'origin': 'https://login.example',
          'keys': ['injected"key'],
        },
        {'origin': 'https://login.example', 'keys': <String>[]},
        {
          'origin': 'https://login.example',
          'keys': List.generate(17, (i) => 'key$i'),
        },
      ]) {
        final f = CaptureFixture();
        f.flow['localStorage'] = declaration;
        await expectLater(f.capture(), throwsFormatException);
        expect(f.cookieReads, 0);
        expect(f.scripts, isEmpty);
      }
    },
  );
  test('navigation to another origin cannot return captured values', () async {
    for (final response in [
      {'error': 'origin'},
      {
        'origin': 'https://other.example',
        'values': {'session': 'other-account'},
      },
    ]) {
      final f = CaptureFixture()..response = jsonEncode(response);
      await expectLater(f.capture(), throwsFormatException);
    }
  });
  test(
    'unrequested keys, malformed JSON and oversized values are rejected',
    () async {
      for (final response in [
        'not json',
        true,
        jsonEncode({
          'origin': 'https://login.example',
          'values': {'other': 'secret'},
        }),
        jsonEncode({
          'origin': 'https://login.example',
          'values': {'session': 1},
        }),
        jsonEncode({
          'origin': 'https://login.example',
          'values': {'session': 'x' * 4097},
        }),
        jsonEncode({
          'origin': 'https://login.example',
          'values': {'session': '中' * 1400},
        }),
        jsonEncode({
          'origin': 'https://login.example',
          'values': {'session': 'x' * 65536},
        }),
      ]) {
        final f = CaptureFixture()..response = response;
        await expectLater(f.capture(), throwsFormatException);
      }
    },
  );
  test(
    'account change during cookie read rejects the result before storage access',
    () async {
      final pending = Completer<String?>();
      final f = CaptureFixture()..cookieReader = () => pending.future;
      final result = f.capture();
      f.revision++;
      pending.complete('cookie=late');
      await expectLater(result, throwsStateError);
      expect(f.scripts, isEmpty);
    },
  );
  test('account change during storage read rejects late credentials', () async {
    final pending = Completer<Object>();
    final started = Completer<void>();
    final f = CaptureFixture()
      ..storageReader = () {
        started.complete();
        return pending.future;
      };
    final result = f.capture();
    await started.future;
    f.revision++;
    pending.complete(f.response);
    await expectLater(result, throwsStateError);
  });
}
