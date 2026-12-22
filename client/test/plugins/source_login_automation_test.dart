import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/source_login_automation.dart';

PluginManifest loginManifest({List<String>? capabilities}) =>
    PluginManifest.fromJson({
      'id': 'fixture',
      'name': 'Fixture',
      'version': '1.0.0',
      'sdkMajor': 1,
      'publisher': 'test',
      'permissions': ['auth', 'secrets'],
      'requiredHostCapabilities':
          capabilities ??
          [
            'auth.webviewAutoComplete',
            'auth.atomicSession',
            'auth.navigationPolicy',
            'auth.webStorage',
          ],
    });
SourceLoginPolicy loginPolicy() => SourceLoginPolicy(loginManifest(), {
  'autoComplete': true,
  'requiredCookies': ['session', 'csrf'],
  'skipNavigationOrigins': ['https://passport.identity.example'],
});
Map<String, dynamic> candidate([String value = 'synthetic']) => {
  'cookies': {'session': value, 'csrf': 'csrf'},
};

void main() {
  test(
    'optional SSO is blocked by exact HTTPS origin without granting domains',
    () {
      final manifest = loginManifest(), policy = loginPolicy();
      expect(manifest.domains, isEmpty);
      expect(
        policy.skips(
          Uri.parse('https://passport.identity.example/api?q=private'),
        ),
        isTrue,
      );
      for (final url in [
        'http://passport.identity.example',
        'https://passport.identity.example:444',
        'https://passport.identity.example.evil.example',
        'https://evil.passport.identity.example',
        'https://user@passport.identity.example',
      ]) {
        expect(policy.skips(Uri.parse(url)), isFalse, reason: url);
      }
      for (final origin in [
        'http://a.example',
        'https://a.example/path',
        'https://a.example?q=x',
        'https://user@a.example',
        'https://a.example:444',
      ]) {
        expect(
          () => SourceLoginPolicy(manifest, {
            'skipNavigationOrigins': [origin],
          }),
          throwsFormatException,
        );
      }
    },
  );
  test(
    'automatic capture requires atomic saving and bounded readiness declarations',
    () {
      expect(
        () => SourceLoginPolicy(
          loginManifest(capabilities: ['auth.webviewAutoComplete']),
          {
            'autoComplete': true,
            'requiredCookies': ['session'],
          },
        ),
        throwsFormatException,
      );
      for (final flow in [
        {'autoComplete': true},
        {
          'autoComplete': true,
          'requiredCookies': ['session', 'session'],
        },
        {
          'autoComplete': true,
          'requiredLocalStorage': ['other'],
          'localStorage': {
            'keys': ['token'],
          },
        },
      ]) {
        expect(
          () => SourceLoginPolicy(loginManifest(), flow),
          throwsFormatException,
        );
      }
      final policy = loginPolicy();
      expect(
        policy.candidateFingerprint({
          'cookies': {'session': 's'},
        }),
        isNull,
      );
      expect(policy.candidateFingerprint(candidate('')), isNull);
      expect(
        policy.candidateFingerprint(candidate()),
        isNot(contains('synthetic')),
      );
      final storage = SourceLoginPolicy(loginManifest(), {
        'autoComplete': true,
        'requiredLocalStorage': ['token'],
        'localStorage': {
          'keys': ['token'],
        },
      });
      expect(
        storage.candidateFingerprint({
          'cookies': {'token': 's'},
        }),
        isNull,
      );
      expect(
        storage.candidateFingerprint({
          'localStorage': {'token': 's'},
        }),
        isNotNull,
      );
    },
  );
  test(
    'missing cookies never verify; rejected candidate verifies once until changed or retried',
    () async {
      final auto = SourceLoginAutoComplete(loginPolicy());
      var checks = 0;
      Map<String, dynamic> value = {'cookies': {}};
      Future<bool> attempt() => auto.attempt(
        capture: () async => value,
        checkContext: () {},
        verifyAndSave: (_) async {
          checks++;
          throw StateError('not verified');
        },
      );
      expect(await attempt(), isFalse);
      value = candidate();
      await expectLater(attempt(), throwsStateError);
      expect(await attempt(), isFalse);
      value = candidate('changed');
      await expectLater(attempt(), throwsStateError);
      auto.retry();
      await expectLater(attempt(), throwsStateError);
      expect(checks, 3);
    },
  );
  test(
    'page events and timer share one verification and accept their own saved revision',
    () async {
      final auto = SourceLoginAutoComplete(loginPolicy()),
          gate = Completer<void>();
      var revision = 0, checks = 0;
      Future<bool> attempt() => auto.attempt(
        capture: () async => candidate(),
        checkContext: () {
          if (revision != 0) throw StateError('stale');
        },
        verifyAndSave: (_) async {
          checks++;
          await gate.future;
          revision++;
        },
      );
      final first = attempt();
      await Future<void>.delayed(Duration.zero);
      expect(await attempt(), isFalse);
      gate.complete();
      expect(await first, isTrue);
      expect(await attempt(), isFalse);
      expect(checks, 1);
    },
  );
  for (final reason in ['account', 'logout', 'disable', 'cancel', 'dispose']) {
    test('$reason during capture prevents late verification', () async {
      final auto = SourceLoginAutoComplete(loginPolicy());
      final gate = Completer<Map<String, dynamic>>();
      var current = true, writes = 0;
      final operation = auto.attempt(
        capture: () => gate.future,
        checkContext: () {
          if (!current) throw StateError('stale');
        },
        verifyAndSave: (_) async {
          writes++;
        },
      );
      final assertion = reason == 'dispose'
          ? null
          : expectLater(operation, throwsStateError);
      if (reason == 'dispose') {
        auto.dispose();
      } else {
        current = false;
      }
      gate.complete(candidate());
      if (assertion != null) {
        await assertion;
      } else {
        expect(await operation, isFalse);
      }
      expect(writes, 0);
    });
  }
  test('a replaced login cannot clear the newer WebView jar', () async {
    final old = SourceLoginLease(), gate = Completer<void>();
    final started = Completer<void>();
    final first = old.withJar(() async {
      started.complete();
      await gate.future;
    });
    final assertion = expectLater(first, throwsStateError);
    await started.future;
    var cleared = false;
    final queued = old.withJar(() async {
      cleared = true;
    });
    final queuedAssertion = expectLater(queued, throwsStateError);
    final next = SourceLoginLease();
    gate.complete();
    await assertion;
    await queuedAssertion;
    expect(cleared, isFalse);
    old.release();
    expect(next.isCurrent, isTrue);
    await next.withJar(() async {
      cleared = true;
    });
    expect(cleared, isTrue);
    next.release();
  });
}
