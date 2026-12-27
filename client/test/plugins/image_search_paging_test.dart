import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_instance_directory.dart';
import 'package:wowgallery/plugins/source_registry.dart';

import 'image_search_role_test.dart'
    show manifest, searchDeclaration, roleRegistry;
import 'image_search_registry_test.dart'
    show
        ServicePeer,
        ServiceBridge,
        UploadRegistry,
        serviceScript,
        registryError;
import 'media_work_session_test.dart' as media;

const _wait = Duration(seconds: 10);

Future<void> _change(SourceRegistry registry, String change) async {
  final id = change.startsWith('source-') ? 'one' : 'engine.one';
  switch (change) {
    case 'source-config' || 'service-config':
      final instance = registry.store.find(id);
      await registry.store.save(
        instance.copyWith(config: {...instance.config, 'changed': true}),
      );
    case 'source-account' || 'service-account':
      await registry.invalidateAccount(id, revokeFavoriteCovers: false);
    case 'source-secret' || 'service-secret':
      await registry.store.secrets.write(
        id,
        'accessToken',
        'synthetic-external-change',
      );
    case 'source-disabled' || 'service-disabled':
      await registry.store.save(
        registry.store.find(id).copyWith(enabled: false),
      );
    case 'source-package-toggle' || 'service-package-toggle':
      final plugin = registry.store.find(id).pluginId;
      await registry.packages.setEnabled(plugin, false);
      await registry.packages.setEnabled(plugin, true);
    case 'source-package-content' || 'service-package-content':
      final plugin = registry.store.find(id).pluginId;
      final package = registry.packages.bundled[plugin]!;
      registry.packages.bundled[plugin] = SourcePackage(
        package.manifest,
        '${package.source}\n// Synthetic replacement package\n',
      );
    default:
      throw ArgumentError(change);
  }
}

final _pagingScript = serviceScript
    .replaceFirst(
      "'uploadTargets':",
      "'continuationTargets':[{'origin':'https://search.example','path':'/page'}], 'uploadTargets':",
    )
    .replaceAll(
      "final credentials = await hostCall('credentials', {});",
      "final credentials = config['anonymous'] == true ? {} : await hostCall('credentials', {});",
    )
    .replaceFirst(
      "if (operation == 'describe') return {",
      "if (operation == 'describe' && config['describeHttp'] == true) await hostCall('http', {'url':'https://search.example/page'});\n if (operation == 'describe') return {",
    )
    .replaceFirst(
      "'operations': ['imageSearch']",
      "'operations': ['imageSearch', 'imageSearchPage']",
    )
    .replaceFirst("if (operation != 'imageSearch')", '''
 if (operation == 'imageSearchPage') {
  final parameters = r['parameters'];
  if (parameters.length != 2 || parameters['inputHandle'] != null ||
      parameters['attemptId'] == null || parameters['cursor'] == null) {
   throw 'Unexpected page input';
  }
  await hostCall('fixtureObserve', {'operation':operation, 'parameters':parameters});
  if (config['pageGate'] == true) await hostCall('fixtureGate', {'parameters':parameters});
  if (config['pageWrite'] == true) await hostCall('secretWrite', {
   'field':'accessToken','value':'synthetic-owned-renewal'
  });
  if (config['pageUpload'] == true) return await hostCall('imageUpload', {
   ...parameters, 'url':'https://search.example/search'
  });
  final response = await hostCall('http', {
   'url':'https://search.example/page', 'method':'GET',
   'query':parameters, 'redirectPolicy':config['pageRedirect'] == true ? 'follow' : 'reject',
   'clearOn401':config['pageClearOn401'] == true, 'authField':'apiKey'
  });
  if (config['repeatPage'] == true) await hostCall('http', {
    'url':'https://search.example/page','method':'GET','redirectPolicy':'reject'
  });
  if (response['status'] == 503) return {'_error':'Synthetic page unavailable','code':'network'};
  return response['data'];
 }
 if (operation != 'imageSearch')''')
    .replaceFirst(
      "final parameters = r['parameters'];\n if (parameters.length",
      "final parameters = r['parameters'];\n await hostCall('fixtureObserve', {'operation':operation, 'parameters':parameters});\n if (parameters.length",
    );

class _PagingBridge extends ServiceBridge {
  _PagingBridge(super.store, super.http, super.platformCall);
  final observed = <String, Map<String, dynamic>>{};
  bool holdWrite = false;
  final writeEntered = Completer<void>(), writeRelease = Completer<void>();
  @override
  Future<Object?> call(
    PluginManifest manifest,
    SourceInstance instance,
    String operation,
    Map<String, dynamic> args,
    CancelToken cancel, {
    bool allowReadOnlyHttpWrite = false,
  }) async {
    if (operation == 'fixtureObserve') {
      observed[args['operation'] as String] = jsonMap(args['parameters']);
      return null;
    }
    if (operation == 'secretWrite' && holdWrite) {
      final result = await super.call(
        manifest,
        instance,
        operation,
        args,
        cancel,
        allowReadOnlyHttpWrite: allowReadOnlyHttpWrite,
      );
      writeEntered.complete();
      await writeRelease.future;
      return result;
    }
    return super.call(
      manifest,
      instance,
      operation,
      args,
      cancel,
      allowReadOnlyHttpWrite: allowReadOnlyHttpWrite,
    );
  }
}

ResponseBody _pageResponse(String id, {String? cursor, int status = 200}) =>
    ResponseBody.fromString(
      jsonEncode({
        'candidates': [
          {'id': id, 'sourceUrl': 'https://public.example/work/$id'},
        ],
        if (cursor != null) 'cursor': cursor,
      }),
      status,
      headers: {
        'content-type': ['application/json'],
      },
    );

class _PagingPeer extends ServicePeer {
  final pages = <RequestOptions>[];
  Future<void>? pageCancelled;
  Future<ResponseBody> Function(RequestOptions)? pageResponse;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (options.uri.path == '/page') {
      pages.add(options);
      pageCancelled = cancelFuture;
      return pageResponse?.call(options) ?? _pageResponse('second');
    }
    return super.fetch(options, requestStream, cancelFuture);
  }
}

Future<
  ({
    UploadRegistry registry,
    _PagingBridge bridge,
    _PagingPeer peer,
    MediaWorkSession input,
    media.WorkPlatform platform,
    SourceWork work,
  })
>
_fixture({
  Map<String, dynamic> config = const {},
  bool secretPermission = true,
  bool resubmit = false,
}) async {
  final base = await media.fixture();
  final peer = _PagingPeer()
    ..respond = (_) async => _pageResponse('first', cursor: 'cursor:one');
  final http = Dio()..httpClientAdapter = peer;
  final bridge = _PagingBridge(base.registry.store, http, base.platform.call);
  final registry = UploadRegistry(
    base.registry.store,
    base.registry.packages,
    bridge,
    base.platform,
  );
  registry.packages.bundled['engine'] = SourcePackage(
    PluginManifest.fromJson({
      ...manifest(service: true),
      'id': 'engine',
      'permissions': [
        'upload',
        'http',
        'auth',
        if (secretPermission) 'secrets',
      ],
      'requiredHostCapabilities': [
        'imageSearch.service',
        'imageUpload.scoped',
        'imageSearch.pagination',
        if (resubmit) 'imageSearch.resubmit',
      ],
    }),
    resubmit
        ? _pagingScript
              .replaceFirst(
                "'acceptedMimeTypes':",
                "'paginationMode': 'resubmit', 'acceptedMimeTypes':",
              )
              .replaceAll(
                'parameters.length != 2',
                '(parameters.length != 2 && parameters.length != 3)',
              )
        : _pagingScript,
  );
  for (final id in ['engine.one', 'engine.two', 'engine.three']) {
    await registry.store.save(
      SourceInstance(
        id: id,
        pluginId: 'engine',
        name: id,
        role: SourcePluginRole.imageSearch,
        config: config,
      ),
    );
    await registry.store.secrets.write(id, 'apiKey', 'synthetic-$id-key');
  }
  final work = await registry.getWork(const WorkRef('one', 'work'));
  final input = MediaWorkSession(
    registry,
    work,
    asset: AssetRef(work.ref, 'page-1'),
    page: 1,
    purpose: MediaWorkPurpose.imageSearch,
    maxBytes: 1024,
    totalBytes: 4096,
  );
  addTearDown(() async {
    if (!bridge.release.isCompleted) bridge.release.complete(null);
    if (!bridge.writeRelease.isCompleted) bridge.writeRelease.complete();
    await input.close();
    await registry.disposeCache();
    http.close(force: true);
  });
  return (
    registry: registry,
    bridge: bridge,
    peer: peer,
    input: input,
    platform: base.platform,
    work: work,
  );
}

Future<SourceImageSearchPage> _search(
  UploadRegistry registry,
  MediaWorkSession input,
) => registry.searchPreparedImage(
  'engine.one',
  input,
  encoding: (mimeType: 'image/png', width: 1, height: 1),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  setUpAll(() async {
    media.root = root = await Directory.systemTemp.createTemp(
      'image-search-paging-',
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => root.path,
        );
  });
  tearDownAll(() async => root.delete(recursive: true));
  test(
    'one continuation authorization cannot issue a second HTTP request',
    () async {
      final f = await _fixture(config: {'repeatPage': true});
      await f.input.use((_, _, _) async {
        final first = await _search(f.registry, f.input);
        await expectLater(
          f.registry.nextImageSearchPage('engine.one', f.input, first),
          registryError('page_grant'),
        );
        expect(f.peer.pages, hasLength(1));
        expect(f.peer.requests, hasLength(1));
      });
    },
  );
  test(
    'paid pagination needs an explicit new send with a new host grant',
    () async {
      final f = await _fixture(resubmit: true);
      await f.input.use((_, _, _) async {
        final first = await _search(f.registry, f.input);
        final original = Map.of(f.bridge.observed['imageSearch']!);
        await expectLater(
          f.registry.nextImageSearchPage('engine.one', f.input, first),
          registryError('unsupported'),
        );
        expect(f.peer.requests, hasLength(1));
        expect(f.peer.pages, isEmpty);
        await f.registry.resubmitImageSearchPage(
          'engine.one',
          f.input,
          first,
          encoding: (mimeType: 'image/png', width: 1, height: 1),
        );
        expect(f.peer.requests, hasLength(2));
        final next = f.bridge.observed['imageSearch']!;
        expect(next['cursor'], first.cursor);
        expect(next['attemptId'], isNot(original['attemptId']));
        expect(next['inputHandle'], isNot(original['inputHandle']));
        await expectLater(
          f.registry.resubmitImageSearchPage(
            'engine.one',
            f.input,
            first,
            encoding: (mimeType: 'image/png', width: 1, height: 1),
          ),
          registryError('page_grant'),
        );
        expect(f.peer.requests, hasLength(2));
      });
    },
  );
  test(
    'old single-page service declarations remain valid without pagination',
    () {
      final package = PluginManifest.fromJson(manifest(service: true));
      expect(
        package.requiredHostCapabilities,
        isNot(contains('imageSearch.pagination')),
      );
      expect(
        () => SourceInstanceDirectory.validateDescription(
          package.role,
          SourceDescription.fromJson(searchDeclaration()),
        ),
        returnsNormally,
      );
    },
  );

  test('pagination is an optional signed host capability for services', () {
    expect(
      () => PluginManifest.fromJson({
        ...manifest(service: true),
        'requiredHostCapabilities': [
          'imageSearch.service',
          'imageUpload.scoped',
          'imageSearch.pagination',
        ],
      }),
      returnsNormally,
    );
  });

  test('only a search service can declare the continuation operation', () {
    final description = SourceDescription.fromJson({
      ...searchDeclaration(),
      'operations': ['imageSearch', 'imageSearchPage'],
    });
    expect(
      () => SourceInstanceDirectory.validateDescription(
        SourcePluginRole.imageSearch,
        description,
      ),
      returnsNormally,
    );
    expect(
      SourceInstanceDirectory.allows(
        SourcePluginRole.content,
        'imageSearchPage',
      ),
      isFalse,
    );
  });

  test(
    'continuation cannot exist without the initial image search contract',
    () {
      for (final declaration in [
        {
          'operations': ['imageSearchPage'],
        },
        {
          ...searchDeclaration(),
          'operations': ['imageSearchPage'],
        },
      ]) {
        expect(
          () => SourceInstanceDirectory.validateDescription(
            SourcePluginRole.imageSearch,
            SourceDescription.fromJson(declaration),
          ),
          throwsFormatException,
        );
      }
    },
  );

  test('content declarations cannot advertise a standalone continuation', () {
    expect(
      () => SourceInstanceDirectory.validateDescription(
        SourcePluginRole.content,
        SourceDescription.fromJson({
          'operations': ['imageSearchPage'],
        }),
      ),
      throwsFormatException,
    );
  });

  for (final path in ['active', 'disabled', 'local', 'plugin', 'description']) {
    test(
      '$path declaration requires the signed pagination capability',
      () async {
        final f = await roleRegistry({
          ...searchDeclaration(),
          'operations': ['imageSearch', 'imageSearchPage'],
        }, enabled: path != 'disabled');
        addTearDown(f.registry.disposeCache);
        final result = switch (path) {
          'active' || 'disabled' => f.registry.specification('role.one'),
          'local' => f.registry.localSpecification('role.one'),
          'plugin' => f.registry.localPluginSpecification('legacy'),
          _ => f.registry.descriptionFor('role.one'),
        };
        await expectLater(result, throwsFormatException);
        expect(f.reads, isEmpty);
      },
    );
  }

  test(
    'real interpreter continues only explicitly, without another image upload',
    () async {
      final f = await _fixture();
      await f.input.use((_, _, _) async {
        final first = await _search(f.registry, f.input);
        expect(f.peer.requests, hasLength(1));
        expect(f.peer.pages, isEmpty);
        final pending = f.registry.nextImageSearchPage(
          'engine.one',
          f.input,
          first,
        );
        await expectLater(pending, completes);
        final second = await pending;
        expect(second.candidates.single.id, 'second');
        expect(f.peer.requests, hasLength(1));
        expect(f.peer.pages.single.uri.queryParameters, {
          'attemptId': f.bridge.observed['imageSearch']!['attemptId'],
          'cursor': 'cursor:one',
        });
        expect(
          f.bridge.observed['imageSearchPage']!.keys,
          unorderedEquals(['attemptId', 'cursor']),
        );
      });
    },
  );

  test(
    'copied result, other instance and completed consumer cannot authorize a page',
    () async {
      final f = await _fixture();
      late SourceImageSearchPage first;
      await f.input.use((_, _, _) async {
        first = await _search(f.registry, f.input);
        final copied = SourceImageSearchPage.fromJson({
          'candidates': [],
          'cursor': first.cursor,
        });
        await expectLater(
          f.registry.nextImageSearchPage('engine.one', f.input, copied),
          registryError('page_grant'),
        );
        await expectLater(
          f.registry.nextImageSearchPage('engine.two', f.input, first),
          registryError('page_grant'),
        );
      });
      await expectLater(
        f.registry.nextImageSearchPage('engine.one', f.input, first),
        registryError('page_grant'),
      );
      expect(f.peer.pages, isEmpty);
      expect(f.peer.requests, hasLength(1));
    },
  );

  test(
    'manual page retry keeps its cursor and never replays the image',
    () async {
      final f = await _fixture();
      var count = 0;
      f.peer.pageResponse = (_) async =>
          _pageResponse('second', status: ++count == 1 ? 503 : 200);
      await f.input.use((_, _, _) async {
        final first = await _search(f.registry, f.input);
        await expectLater(
          f.registry.nextImageSearchPage('engine.one', f.input, first),
          registryError('network'),
        );
        expect(f.peer.pages, hasLength(1));
        final retry = f.registry.nextImageSearchPage(
          'engine.one',
          f.input,
          first,
        );
        await expectLater(retry, completes);
        expect((await retry).candidates.single.id, 'second');
        expect(
          f.peer.pages.map((r) => r.uri.query),
          everyElement(f.peer.pages.first.uri.query),
        );
      });
      expect(f.peer.requests, hasLength(1));
    },
  );

  test('continuation cannot use the imageUpload bridge', () async {
    final f = await _fixture(config: {'pageUpload': true});
    await f.input.use((_, _, _) async {
      final first = await _search(f.registry, f.input);
      await expectLater(
        f.registry.nextImageSearchPage('engine.one', f.input, first),
        registryError('upload_grant'),
      );
    });
    expect(f.peer.pages, isEmpty);
    expect(f.peer.requests, hasLength(1));
  });

  test(
    'a generic plugin operation cannot forge a continuation grant',
    () async {
      final f = await _fixture();
      await expectLater(
        f.registry.call('engine.one', 'imageSearchPage', {
          'attemptId': 'synthetic-forged-attempt',
          'cursor': 'cursor:one',
        }),
        registryError('page_grant'),
      );
      expect(f.peer.pages, isEmpty);
      expect(f.peer.requests, isEmpty);
    },
  );

  test(
    'forged continuation is rejected before plugin describe can perform HTTP',
    () async {
      final f = await _fixture(config: {'describeHttp': true});
      await expectLater(
        f.registry.call('engine.one', 'imageSearchPage', {
          'attemptId': 'synthetic-forged-attempt',
          'cursor': 'cursor:one',
        }),
        registryError('page_grant'),
      );
      expect(f.peer.pages, isEmpty);
      expect(f.peer.requests, isEmpty);
    },
  );

  test('another active input cannot borrow the original result', () async {
    final f = await _fixture();
    final other = MediaWorkSession(
      f.registry,
      f.work,
      asset: AssetRef(f.work.ref, 'page-1'),
      page: 1,
      purpose: MediaWorkPurpose.imageSearch,
      maxBytes: 1024,
      totalBytes: 4096,
    );
    addTearDown(other.close);
    await f.input.use((_, _, _) async {
      final first = await _search(f.registry, f.input);
      await other.use((_, _, _) async {
        await expectLater(
          f.registry.nextImageSearchPage('engine.one', other, first),
          registryError('page_grant'),
        );
      });
    });
    expect(f.peer.pages, isEmpty);
    expect(f.peer.requests, hasLength(1));
  });

  for (final change in [
    'source-config',
    'service-config',
    'source-account',
    'service-account',
    'source-secret',
    'service-secret',
    'source-disabled',
    'service-disabled',
    'source-package-toggle',
    'service-package-toggle',
    'source-package-content',
    'service-package-content',
  ]) {
    test('accepted result rejects $change before a page request', () async {
      final f = await _fixture();
      await expectLater(
        f.input.use((_, _, _) async {
          final first = await _search(f.registry, f.input);
          await _change(f.registry, change);
          return f.registry.nextImageSearchPage('engine.one', f.input, first);
        }),
        registryError('auth_changed'),
      );
      expect(f.peer.pages, isEmpty);
      expect(f.peer.requests, hasLength(1));
    });
  }

  for (final change in [
    'source-config',
    'service-config',
    'source-account',
    'service-account',
    'source-secret',
    'service-secret',
    'source-package-toggle',
    'service-package-toggle',
  ]) {
    test('a waiting continuation rejects $change without sending', () async {
      final f = await _fixture(config: {'pageGate': true});
      final rejected = expectLater(
        f.input.use((_, _, _) async {
          final first = await _search(f.registry, f.input);
          return f.registry.nextImageSearchPage('engine.one', f.input, first);
        }),
        registryError('auth_changed'),
      );
      try {
        await f.bridge.entered.future.timeout(_wait);
        await _change(f.registry, change);
      } finally {
        if (!f.bridge.release.isCompleted) f.bridge.release.complete(null);
        await rejected.timeout(_wait);
      }
      expect(f.peer.pages, isEmpty);
      expect(f.peer.requests, hasLength(1));
    });
  }

  for (final change in ['expired', 'native-permission']) {
    test('waiting $change is checked again before page HTTP', () async {
      final f = await _fixture(config: {'pageGate': true});
      final serviceEpoch = f.registry.accountVersion('engine.one');
      final rejected = expectLater(
        f.input.use((_, _, _) async {
          final first = await _search(f.registry, f.input);
          return f.registry.nextImageSearchPage('engine.one', f.input, first);
        }),
        registryError(change == 'expired' ? 'page_grant' : 'input_permission'),
      );
      try {
        await f.bridge.entered.future.timeout(_wait);
        if (change == 'expired') {
          f.registry.time = const Duration(minutes: 11);
        } else {
          f.platform.allowed = false;
        }
      } finally {
        if (!f.bridge.release.isCompleted) f.bridge.release.complete(null);
        await rejected.timeout(_wait);
      }
      expect(
        f.peer.pages,
        isEmpty,
        reason: 'Recheck the grant before a service HTTP request.',
      );
      expect(f.peer.requests, hasLength(1));
      expect(f.registry.accountVersion('engine.one'), serviceEpoch);
    });
  }

  test('successful continuation consumes its predecessor cursor', () async {
    final f = await _fixture();
    await f.input.use((_, _, _) async {
      final first = await _search(f.registry, f.input);
      final second = await f.registry.nextImageSearchPage(
        'engine.one',
        f.input,
        first,
      );
      await expectLater(
        f.registry.nextImageSearchPage('engine.one', f.input, first),
        registryError('page_grant'),
      );
      await expectLater(
        f.registry.nextImageSearchPage('engine.one', f.input, second),
        registryError('page_grant'),
      );
      expect(f.peer.pages, hasLength(1));
    });
    expect(f.peer.requests, hasLength(1));
  });

  test('a new explicit upload invalidates earlier result authority', () async {
    final f = await _fixture();
    await f.input.use((_, _, _) async {
      final first = await _search(f.registry, f.input);
      await _search(f.registry, f.input);
      await expectLater(
        f.registry.nextImageSearchPage('engine.one', f.input, first),
        registryError('page_grant'),
      );
    });
    expect(f.peer.pages, isEmpty);
    expect(f.peer.requests, hasLength(2));
  });

  test(
    'unrelated metadata and same-account credential renewal preserve results',
    () async {
      final f = await _fixture();
      final sourceEpoch = f.registry.accountVersion('one');
      final serviceEpoch = f.registry.accountVersion('engine.one');
      await f.input.use((_, _, _) async {
        final first = await _search(f.registry, f.input);
        await f.registry.store.save(
          f.registry.store
              .find('engine.two')
              .copyWith(name: 'Unrelated rename'),
        );
        await f.registry.call('one', 'refreshAuth', {});
        await f.registry.call('engine.one', 'refreshAuth', {});
        final page = await f.registry.nextImageSearchPage(
          'engine.one',
          f.input,
          first,
        );
        expect(page.candidates.single.id, 'second');
      });
      expect(f.registry.accountVersion('one'), sourceEpoch);
      expect(f.registry.accountVersion('engine.one'), serviceEpoch);
      expect(f.peer.pages, hasLength(1));
      expect(f.peer.requests, hasLength(1));
    },
  );

  test(
    'the two global slots and one service slot include continuation work',
    () async {
      final f = await _fixture(config: {'pageGate': true});
      await f.input.use((_, _, _) async {
        final pages = <String, SourceImageSearchPage>{};
        for (final id in ['engine.one', 'engine.two', 'engine.three']) {
          pages[id] = await f.registry.searchPreparedImage(
            id,
            f.input,
            encoding: (mimeType: 'image/png', width: 1, height: 1),
          );
        }
        final one = f.registry.nextImageSearchPage(
          'engine.one',
          f.input,
          pages['engine.one']!,
        );
        Future<SourceImageSearchPage>? two;
        try {
          await f.bridge.entered.future.timeout(_wait);
          await expectLater(
            f.registry.nextImageSearchPage(
              'engine.one',
              f.input,
              pages['engine.one']!,
            ),
            registryError('image_search_busy'),
          );
          two = f.registry.nextImageSearchPage(
            'engine.two',
            f.input,
            pages['engine.two']!,
          );
          await f.bridge.bothEntered.future.timeout(_wait);
          await expectLater(
            f.registry.nextImageSearchPage(
              'engine.three',
              f.input,
              pages['engine.three']!,
            ),
            registryError('image_search_busy'),
          );
          expect(f.peer.pages, isEmpty);
        } finally {
          if (!f.bridge.release.isCompleted) f.bridge.release.complete(null);
          await one.timeout(_wait);
          await two?.timeout(_wait);
        }
        expect(f.peer.pages, hasLength(2));
        expect(f.peer.requests, hasLength(3));
      });
    },
  );

  test('cancel before admission permits a later explicit page retry', () async {
    final f = await _fixture();
    await f.input.use((_, _, _) async {
      final first = await _search(f.registry, f.input);
      final cancellation = PluginCancellation()..cancel();
      await expectLater(
        f.registry.nextImageSearchPage(
          'engine.one',
          f.input,
          first,
          cancellation: cancellation,
        ),
        registryError('cancelled'),
      );
      expect(f.peer.pages, isEmpty);
      expect(
        (await f.registry.nextImageSearchPage(
          'engine.one',
          f.input,
          first,
        )).candidates.single.id,
        'second',
      );
    });
    expect(f.peer.requests, hasLength(1));
  });

  test(
    'cancellation retains its slot until the actual page HTTP settles',
    () async {
      final f = await _fixture();
      final entered = Completer<void>(),
          release = Completer<void>(),
          returned = Completer<void>();
      f.peer.pageResponse = (_) async {
        entered.complete();
        await release.future;
        returned.complete();
        return _pageResponse('late');
      };
      await f.input.use((_, _, _) async {
        final first = await _search(f.registry, f.input);
        final cancellation = PluginCancellation();
        var settled = false;
        SourceImageSearchPage? accepted;
        Object? failure;
        final observed = f.registry
            .nextImageSearchPage(
              'engine.one',
              f.input,
              first,
              cancellation: cancellation,
            )
            .then<void>(
              (page) {
                accepted = page;
                settled = true;
              },
              onError: (Object error) {
                failure = error;
                settled = true;
              },
            );
        try {
          await entered.future.timeout(_wait);
          cancellation.cancel();
          await f.peer.pageCancelled!.timeout(_wait);
          await Future.any<void>([
            observed,
            Future<void>.delayed(const Duration(seconds: 1)),
          ]);
          expect(
            settled,
            isFalse,
            reason:
                'A cancelled interpreter must not free a slot while its HTTP call is still open.',
          );
          await expectLater(
            f.registry.nextImageSearchPage('engine.one', f.input, first),
            registryError('image_search_busy'),
          );
        } finally {
          if (!release.isCompleted) release.complete();
          if (entered.isCompleted) await returned.future.timeout(_wait);
          await observed.timeout(_wait);
        }
        expect(accepted, isNull);
        expect(
          failure,
          isA<PluginExecutionException>().having(
            (e) => e.code,
            'code',
            'cancelled',
          ),
        );
        f.peer.pageResponse = null;
        expect(
          (await f.registry.nextImageSearchPage(
            'engine.one',
            f.input,
            first,
          )).candidates.single.id,
          'second',
        );
      });
      expect(f.peer.requests, hasLength(1));
    },
  );

  test('cancel waits for actual response stream cancellation', () async {
    final f = await _fixture();
    final entered = Completer<void>(),
        cancelling = Completer<void>(),
        release = Completer<void>();
    late StreamController<Uint8List> body;
    body = StreamController<Uint8List>(
      onListen: () {
        entered.complete();
      },
      onCancel: () async {
        cancelling.complete();
        await release.future;
      },
    );
    f.peer.pageResponse = (_) async => ResponseBody(
      body.stream,
      200,
      headers: {
        'content-type': ['application/json'],
      },
    );
    await f.input.use((_, _, _) async {
      final first = await _search(f.registry, f.input);
      final cancellation = PluginCancellation();
      var settled = false;
      final observed = f.registry
          .nextImageSearchPage(
            'engine.one',
            f.input,
            first,
            cancellation: cancellation,
          )
          .then<void>(
            (_) {
              settled = true;
            },
            onError: (Object e) {
              expect(
                e,
                isA<PluginExecutionException>().having(
                  (e) => e.code,
                  'code',
                  'cancelled',
                ),
              );
              settled = true;
            },
          );
      try {
        await entered.future.timeout(_wait);
        cancellation.cancel();
        await cancelling.future.timeout(_wait);
        await Future.any<void>([
          observed,
          Future<void>.delayed(const Duration(seconds: 1)),
        ]);
        expect(
          settled,
          isFalse,
          reason:
              'Dio cancellation must await the owned upstream close Future.',
        );
      } finally {
        if (!release.isCompleted) release.complete();
        await observed.timeout(_wait);
        await body.close().timeout(_wait);
      }
    });
    expect(f.peer.requests, hasLength(1));
  });

  for (final id in ['one', 'engine.one']) {
    test(
      'same-account renewal during a waiting page preserves $id execution context',
      () async {
        final f = await _fixture(config: {'pageGate': true});
        final account = f.registry.accountVersion(id);
        final pending = f.input.use((_, _, _) async {
          final first = await _search(f.registry, f.input);
          return f.registry.nextImageSearchPage('engine.one', f.input, first);
        });
        SourceImageSearchPage? result;
        Object? failure;
        final accepted = pending.then<void>(
          (page) {
            result = page;
          },
          onError: (Object error) {
            failure = error;
          },
        );
        try {
          await f.bridge.entered.future.timeout(_wait);
          await f.registry.call(id, 'refreshAuth', {});
        } finally {
          if (!f.bridge.release.isCompleted) f.bridge.release.complete(null);
          await accepted.timeout(_wait);
        }
        expect(
          failure,
          isNull,
          reason:
              'A trusted same-account renewal must not invalidate the page operation.',
        );
        expect(result!.candidates.single.id, 'second');
        expect(f.registry.accountVersion(id), account);
        expect(f.peer.pages, hasLength(1));
        expect(f.peer.requests, hasLength(1));
      },
    );
  }

  test(
    'native grant revocation is rejected before any continuation describe',
    () async {
      final f = await _fixture(config: {'describeHttp': true});
      await f.input.use((_, _, _) async {
        final first = await _search(f.registry, f.input);
        final before = f.peer.pages.length;
        expect(before, greaterThan(0));
        f.platform.allowed = false;
        await expectLater(
          f.registry.nextImageSearchPage('engine.one', f.input, first),
          registryError('input_permission'),
        );
        expect(
          f.peer.pages,
          hasLength(before),
          reason:
              'A revoked input must not trigger even the service describe I/O.',
        );
      });
    },
  );

  test(
    'page interpreter can register its own trusted same-account token write',
    () async {
      final f = await _fixture(config: {'pageWrite': true});
      SourceImageSearchPage? result;
      Object? failure;
      await f.input.use((_, _, _) async {
        final first = await _search(f.registry, f.input);
        await f.registry
            .nextImageSearchPage('engine.one', f.input, first)
            .then<void>(
              (page) {
                result = page;
              },
              onError: (Object e) {
                failure = e;
              },
            );
      });
      expect(failure, isNull);
      expect(result!.candidates.single.id, 'second');
      expect(
        await f.registry.store.secrets.read('engine.one', 'accessToken'),
        'synthetic-owned-renewal',
      );
      expect(f.peer.pages, hasLength(1));
    },
  );

  test(
    'an external revision during the page owned write cannot be trusted',
    () async {
      final f = await _fixture(config: {'pageWrite': true});
      f.bridge.holdWrite = true;
      final rejected = expectLater(
        f.input.use((_, _, _) async {
          final first = await _search(f.registry, f.input);
          return f.registry.nextImageSearchPage('engine.one', f.input, first);
        }),
        registryError('auth_changed'),
      );
      try {
        await f.bridge.writeEntered.future.timeout(_wait);
        await f.registry.store.secrets.write(
          'engine.one',
          'apiKey',
          'synthetic-external-revision',
        );
      } finally {
        if (!f.bridge.writeRelease.isCompleted) {
          f.bridge.writeRelease.complete();
        }
        await rejected.timeout(_wait);
      }
      expect(f.peer.pages, isEmpty);
    },
  );

  for (final permission in [false, true]) {
    test('page clearOn401 respects secrets permission=$permission', () async {
      final f = await _fixture(
        config: {'pageClearOn401': true, 'anonymous': !permission},
        secretPermission: permission,
      );
      f.peer.pageResponse = (_) async =>
          _pageResponse('unauthorized', status: 401);
      Object? failure;
      await f.input.use((_, _, _) async {
        final first = await _search(f.registry, f.input);
        await f.registry
            .nextImageSearchPage('engine.one', f.input, first)
            .then<void>(
              (_) {},
              onError: (Object e) {
                failure = e;
              },
            );
      });
      expect(
        await f.registry.store.secrets.read('engine.one', 'apiKey'),
        permission ? isNull : 'synthetic-engine.one-key',
        reason:
            'The plugin cannot clear a credential without its signed secrets permission.',
      );
      expect(
        failure,
        isA<PluginExecutionException>().having(
          (e) => e.code,
          'code',
          permission ? 'auth' : 'permission',
        ),
      );
      expect(f.peer.pages, hasLength(1));
      expect(f.peer.requests, hasLength(1));
    });
  }

  for (final fakeLength in [false, true]) {
    for (final largeChunk in [false, true]) {
      test(
        'page JSON actual limit length=$fakeLength largeChunk=$largeChunk',
        () async {
          final f = await _fixture();
          final bytes = Uint8List.fromList(
            utf8.encode(
              jsonEncode({
                'candidates': [],
                'ignoredPadding':
                    'x' * (SourceImageSearchLimits.maxResponseBytes + 64),
              }),
            ),
          );
          final chunks = <Uint8List>[
            if (largeChunk)
              bytes
            else
              for (var i = 0; i < bytes.length; i += 65536)
                Uint8List.sublistView(
                  bytes,
                  i,
                  (i + 65536).clamp(0, bytes.length),
                ),
          ];
          f.peer.pageResponse = (_) async => ResponseBody(
            Stream<Uint8List>.fromIterable(chunks),
            200,
            headers: {
              'content-type': ['application/json'],
              if (fakeLength) 'content-length': ['5'],
            },
          );
          await f.input.use((_, _, _) async {
            final first = await _search(f.registry, f.input);
            await expectLater(
              f.registry.nextImageSearchPage('engine.one', f.input, first),
              registryError('content'),
            );
          });
          expect(f.peer.pages, hasLength(1));
          expect(f.peer.requests, hasLength(1));
        },
      );
    }
  }

  for (final allowed in [true, false]) {
    test(
      'continuation never follows a redirect even for granted domain=$allowed',
      () async {
        final f = await _fixture(config: {'pageRedirect': true});
        f.peer.pageResponse = (_) async {
          if (f.peer.pages.length == 1) {
            return ResponseBody.fromString(
              '{}',
              302,
              headers: {
                'content-type': ['application/json'],
                'location': [
                  'https://${allowed ? 'search.example' : 'denied.example'}/page?redirected=1',
                ],
              },
            );
          }
          return _pageResponse('redirected');
        };
        SourceImageSearchPage? result;
        Object? failure;
        await f.input.use((_, _, _) async {
          final first = await _search(f.registry, f.input);
          await f.registry
              .nextImageSearchPage('engine.one', f.input, first)
              .then<void>(
                (page) {
                  result = page;
                },
                onError: (Object e) {
                  failure = e;
                },
              );
        });
        expect(result, isNull);
        expect(
          failure,
          isA<PluginExecutionException>().having(
            (e) => e.code,
            'code',
            'redirect',
          ),
        );
        expect(f.peer.pages, hasLength(1));
        expect(f.peer.requests, hasLength(1));
      },
    );
  }

  test('expired result authority sends no page request', () async {
    final f = await _fixture();
    await f.input.use((_, _, _) async {
      final first = await _search(f.registry, f.input);
      f.registry.time = const Duration(minutes: 11);
      await expectLater(
        f.registry.nextImageSearchPage('engine.one', f.input, first),
        registryError('page_grant'),
      );
    });
    expect(f.peer.pages, isEmpty);
  });
}
