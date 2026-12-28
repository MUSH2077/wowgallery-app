import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wowgallery/core/host_release.dart';
import 'package:wowgallery/core/host_strings.dart';
import 'package:wowgallery/core/host_updates.dart';
import 'package:wowgallery/features/source_host/host_settings.dart';
import 'package:wowgallery/l10n/app_localizations.dart';

HostBuild installedBuild({bool official = true, String path = ''}) => HostBuild(
  version: '0.5.1',
  code: 7,
  abi: 'arm64-v8a',
  official: official,
  canExport: true,
  staging: path,
);

Map<String, dynamic> row(
  String version, {
  int code = 8,
  String abi = 'arm64-v8a',
  String? url,
  String? digest,
}) {
  final name = 'WowGallery-$version-$code-$abi-release.apk';
  return {
    'tag_name': 'v$version',
    'draft': false,
    'prerelease': version.contains('beta'),
    'published_at': '2026-12-25T12:00:00Z',
    'body': 'Offline release notes',
    'assets': [
      {
        'name': name,
        'state': 'uploaded',
        'size': 3,
        'browser_download_url':
            url ??
            'https://github.com/MUSH2077/wowgallery-app/releases/download/v$version/$name',
        'digest': digest ?? 'sha256:${sha256.convert([1, 2, 3])}',
      },
    ],
  };
}

HostRelease? select(Object data, {bool previews = false}) =>
    HostRelease.latest(data, previews: previews, abi: 'arm64-v8a');

class FixtureClient extends HostUpdateClient {
  FixtureClient({this.official = true});
  String notes = 'Offline release notes';
  bool official, wifi = true, verified = false;
  int requests = 0, downloads = 0, exports = 0;
  UpdateProblem? error;
  Completer<void>? wait;
  @override
  Future<HostBuild> installed() async => installedBuild(official: official);
  @override
  Future<HostRelease> fetch(
    HostBuild build,
    bool previews,
    CancelToken token,
  ) async {
    requests++;
    await wait?.future;
    if (error != null) throw error!;
    return select(
      row(previews ? '0.7.0-beta.1' : '0.6.0')..['body'] = notes,
      previews: previews,
    )!;
  }

  @override
  Future<bool> unmetered() async => wifi;
  @override
  Future<bool> validate(
    HostBuild build,
    HostRelease release, {
    bool export = false,
  }) async {
    if (export) exports++;
    return verified;
  }

  @override
  Future<void> download(
    HostBuild build,
    HostRelease release,
    CancelToken token,
    void Function(double) progress, {
    required bool automatic,
  }) async {
    downloads++;
    progress(.5);
    verified = true;
  }
}

void main() {
  late HostUpdates updates;
  late FixtureClient client;
  late DateTime now;
  late SharedPreferences prefs;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    now = DateTime.utc(2026, 12, 27);
    client = FixtureClient();
    updates = HostUpdates(prefs, client, clock: () => now);
  });
  tearDown(() => updates.dispose());

  test('stable, beta and stable promotion mirror the delivery order', () {
    final list = [
      row('0.7.0-beta.1'),
      row('0.5.1'),
      row('0.6.0'),
      {...row('0.8.0'), 'draft': true},
    ];
    expect(select(list)?.tag, 'v0.6.0');
    expect(select(list, previews: true)?.tag, 'v0.7.0-beta.1');
    expect(select([...list, row('0.7.0')], previews: true)?.tag, 'v0.7.0');
    expect(select({...row('0.7.0-beta.1'), 'prerelease': false}), isNull);
    expect(select(row('01.0.0')), isNull);
  });
  test('only an exact asset for an eligible signed upgrade may download', () {
    expect(select(row('0.6.0'))!.canDownload(installedBuild()), isTrue);
    expect(
      select(row('0.6.0'))!.canDownload(installedBuild(official: false)),
      isFalse,
    );
    for (final raw in [
      row('0.5.0'),
      row('0.5.1'),
      row('0.6.0', code: 7),
      row('0.6.0', abi: 'armeabi-v7a'),
      row('0.6.0', url: 'https://example.org/file.apk'),
      row('0.6.0', digest: 'sha256:bad'),
      {
        ...row('0.6.0'),
        'assets': [...row('0.6.0')['assets'], ...row('0.6.0')['assets']],
      },
    ]) {
      expect(select(raw)!.canDownload(installedBuild()), isFalse);
    }
  });
  test('automatic checks are opt-in, coalesced and interval-limited', () async {
    await updates.onForeground();
    expect(client.requests, 0);
    await updates.setAutomatic(true);
    await updates.setHours(6);
    await Future.wait([updates.onForeground(), updates.onForeground()]);
    await updates.onForeground();
    expect(client.requests, 1);
    now = now.add(const Duration(hours: 6));
    await updates.onForeground();
    expect(client.requests, 2);
    await updates.setPreviews(true);
    expect(updates.release!.tag, 'v0.7.0-beta.1');
    expect(client.requests, 3);
  });
  test('snooze expires and skip only applies to one release', () async {
    await updates.check();
    await updates.later();
    expect(updates.showBadge, isFalse);
    now = now.add(const Duration(hours: 25));
    expect(updates.shouldPrompt, isTrue);
    await updates.skip();
    await updates.check(force: true);
    expect(updates.shouldPrompt, isFalse);
    await updates.setPreviews(true);
    expect(updates.shouldPrompt, isTrue);
    await updates.setPreviews(false);
    expect(updates.skipped, isTrue);
    await updates.remind();
    expect(updates.shouldPrompt, isTrue);
  });
  test(
    'prefetch requires unmetered network and foreground, export rechecks signature',
    () async {
      await updates.setAutomatic(true);
      await updates.setDownload(true);
      client.wifi = false;
      await updates.onForeground();
      expect(client.downloads, 0);
      client.wifi = true;
      now = now.add(const Duration(days: 1));
      client.wait = Completer<void>();
      final checking = updates.onForeground();
      updates.onBackground();
      client.wait!.complete();
      await checking;
      expect(client.downloads, 0);
      now = now.add(const Duration(days: 1));
      await updates.onForeground();
      expect(updates.ready, isTrue);
      expect(client.exports, 0);
      client.verified = false;
      expect(await updates.export(), isFalse);
      expect(updates.problem, UpdateProblem.integrity);
      expect(updates.ready, isFalse);
    },
  );
  test('failed checks do not claim success and can be retried', () async {
    client.error = UpdateProblem.rateLimit;
    await updates.check();
    expect(updates.checked, isNull);
    expect(updates.problem, UpdateProblem.rateLimit);
    client.error = null;
    await updates.check();
    expect(updates.problem, isNull);
    expect(updates.checked, now);
  });
  test('anonymous API fetch, redirect allowlist and byte digest', () async {
    final dir = await Directory.systemTemp.createTemp('host-update');
    addTearDown(() => dir.delete(recursive: true));
    final build = installedBuild(path: '${dir.path}/candidate');
    var next = 'https://release-assets.githubusercontent.com/fixture';
    var bytes = [1, 2, 3];
    final http = Dio();
    http.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          expect(options.headers.containsKey('Authorization'), false);
          expect(options.followRedirects, isFalse);
          final response = switch (options.uri.host) {
            'api.github.com' => ResponseBody.fromBytes(
              utf8.encode(jsonEncode(row('0.6.0'))),
              200,
            ),
            'github.com' => ResponseBody.fromBytes(
              [],
              302,
              headers: {
                'location': [next],
              },
            ),
            'release-assets.githubusercontent.com' => ResponseBody.fromBytes(
              bytes,
              200,
            ),
            _ => throw StateError('unexpected host'),
          };
          handler.resolve(
            Response(
              requestOptions: options,
              data: response,
              statusCode: response.statusCode,
              headers: Headers.fromMap(response.headers),
            ),
          );
        },
      ),
    );
    final api = HostUpdateClient(http: http);
    addTearDown(api.close);
    final release = await api.fetch(build, false, CancelToken());
    Future<void> transfer() =>
        api.download(build, release, CancelToken(), (_) {}, automatic: false);
    await transfer();
    expect(await File(build.staging).readAsBytes(), [1, 2, 3]);
    bytes = [3, 2, 1];
    await expectLater(transfer(), throwsA(UpdateProblem.integrity));
    next = 'https://example.org/fake.apk';
    await expectLater(transfer(), throwsA(UpdateProblem.integrity));
  });
  test(
    'relaunch restores only a badge, never a cached install target',
    () async {
      await updates.setAutomatic(true);
      await updates.check();
      final newClient = FixtureClient();
      final session = HostUpdates(prefs, newClient, clock: () => now);
      addTearDown(session.dispose);
      await session.onForeground();
      expect(session.badge, 'v0.6.0');
      expect(session.release, isNull);
      expect(newClient.requests, 0);
      expect(await session.export(), isFalse);
      await updates.skip();
      expect(session.badge, isNull);
    },
  );

  for (final lang in ['zh', 'en']) {
    testWidgets(
      '$lang shows notes once, explains local builds, supports large type',
      (tester) async {
        client.official = false;
        client.notes =
            '## Offline release notes\n\n- **Faster** load\n- `version`\n\n'
            '![no remote requests](https://example.invalid/pixel.png)\n\n'
            '[invalid](file:///private)';
        final locale = Locale(lang);
        HostStrings.locale = locale;
        addTearDown(() {
          HostStrings.locale = const Locale('zh');
        });
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(360, 780);
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              hostUpdatesProvider.overrideWith(
                (ref) => HostUpdates(prefs, client),
              ),
            ],
            child: MaterialApp(
              locale: locale,
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(2)),
                child: child!,
              ),
              home: const HostSettings(section: HostSettingsSection.updates),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsOneWidget);
        final markdown = find.byType(MarkdownBody);
        expect(markdown, findsOneWidget);
        expect(
          find.text('Offline release notes', findRichText: true),
          findsOneWidget,
        );
        expect(find.textContaining('Faster', findRichText: true), findsWidgets);
        expect(find.text('no remote requests'), findsOneWidget);
        expect(
          find.descendant(of: markdown, matching: find.byType(Image)),
          findsNothing,
        );
        expect(
          find.textContaining('## Offline', findRichText: true),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
        Navigator.of(tester.element(find.byType(AlertDialog))).pop(false);
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
        expect(
          find.textContaining(
            lang == 'zh' ? '本地开发版' : 'Local development build',
          ),
          findsOneWidget,
        );
        expect(
          find.text(lang == 'zh' ? '下载更新' : 'Download update'),
          findsNothing,
        );
        await tester.drag(find.byType(ListView).first, const Offset(0, -1300));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(client.requests, 1);
      },
    );
  }
}
