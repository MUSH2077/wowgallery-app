import 'dart:async';
import 'dart:collection';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/core/host_strings.dart';
import 'package:wowgallery/core/preference_store.dart';
import 'package:wowgallery/features/source_host/source_download_screen.dart';
import 'package:wowgallery/l10n/app_localizations.dart';
import 'package:wowgallery/plugins/source_downloads.dart';
import 'package:wowgallery/plugins/source_registry.dart';

import '../features/source_host_test.dart' show fixture, FixtureRegistry;
import '../plugins/source_download_commit_test.dart';

/// Ignore the query field's horizontal Scrollable when exercising list state.
ScrollableState downloadListScrollable(WidgetTester tester) {
  final list = find.byType(ListView);
  expect(list, findsOneWidget);
  final scroll = find.descendant(
    of: list,
    matching: find.byWidgetPredicate(
      (widget) =>
          widget is Scrollable &&
          axisDirectionToAxis(widget.axisDirection) == Axis.vertical,
    ),
  );
  expect(scroll, findsOneWidget);
  return tester.state<ScrollableState>(scroll);
}

/// Observes formatting through the public error-details input, without a
/// production-only counter or relying on the choice of list delegate.
class ObservedDownloadError extends MapBase<String, dynamic> {
  ObservedDownloadError(this.onRead);
  final void Function() onRead;
  final _data = <String, dynamic>{'code': 'network'};
  @override
  dynamic operator [](Object? key) {
    onRead();
    return _data[key];
  }

  @override
  void operator []=(String key, dynamic value) => _data[key] = value;
  @override
  void clear() => _data.clear();
  @override
  Iterable<String> get keys => _data.keys;
  @override
  dynamic remove(Object? key) => _data.remove(key);
}

class _ListMediaRegistry extends ControlledMediaRegistry {
  _ListMediaRegistry(super.store, {required super.onAttempt});
  final _description = SourceDescription.fromJson({
    'operations': ['getWork', 'resolveMedia'],
    'mediaPolicy': {
      'origin': 'remote',
      'kinds': ['image'],
      'uses': ['preview', 'download'],
    },
  });
  @override
  SourceDescription? cachedDescription(String id) =>
      id == 'sample.one' || id == 'sample.two'
      ? _description
      : super.cachedDescription(id);
}

class DownloadListFixture {
  DownloadListFixture._(this.base, this.registry, this.store, this.queue);
  final FixtureRegistry base;
  final ControlledMediaRegistry registry;
  final ControlledDownloadStore store;
  final SourceDownloadQueue queue;

  static Future<DownloadListFixture> create({
    required int history,
    int active = 1,
    void Function(String)? formatted,
  }) async {
    final base = await fixture();
    // This list fixture owns the fake media backend. Await the actual request
    // signal instead of polling a timer in a widget test's frozen clock.
    final started = Completer<void>();
    final registry = active == 0
        ? ControlledMediaRegistry(base.store)
        : _ListMediaRegistry(
            base.store,
            onAttempt: (count) {
              if (count == active && !started.isCompleted) started.complete();
            },
          );
    await registry.store.preferences.setInt(
      'wowgallery_download_concurrency',
      active,
    );
    final store = ControlledDownloadStore(registry.store.preferences);
    store.records = [
      for (var i = 0; i < history; i++)
        SourceDownload(
          id: 'history-$i',
          ref: AssetRef(
            WorkRef(i.isEven ? 'sample.one' : 'sample.two', 'work-$i'),
            'page',
          ),
          fileName: 'Historical image 历史图片 $i.png',
          mimeType: 'image/png',
          status: formatted == null ? 'completed' : 'failed',
          progress: 1,
          error: formatted == null ? null : 'Synthetic storage error',
          errorDetails: formatted == null
              ? null
              : ObservedDownloadError(() => formatted('history-$i')),
        ),
      for (var i = 0; i < active; i++)
        SourceDownload(
          id: 'active-$i',
          ref: AssetRef(WorkRef('sample.one', 'active'), '$i'),
          fileName: 'Active image 正在下载 $i.png',
          mimeType: 'image/png',
        ),
    ];
    final queue = SourceDownloadQueue(registry, store);
    await queue.pump();
    if (active > 0) await started.future;
    expect(registry.attempts, hasLength(active));
    return DownloadListFixture._(base, registry, store, queue)..progress(5);
  }

  void progress(int tick) {
    for (final attempt in registry.attempts) {
      attempt.progress!(tick % 99 + 1, 100);
    }
  }

  Future<void> dispose() async {
    queue.dispose();
    for (final attempt in registry.attempts) {
      if (!attempt.result.isCompleted) attempt.fail();
    }
    await flushQueue();
    // Fixture registries register a final safety teardown with the test. Do not
    // let their completed callbacks retain every prior benchmark queue until
    // the entire matrix ends.
    registry.attempts.clear();
    await registry.disposeLibraryFixture();
    await base.disposeLibraryFixture();
  }

  Widget app({String language = 'zh', double textScale = 1, Widget? child}) {
    HostStrings.locale = Locale(language);
    return ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(registry.store.preferences),
        sourceRegistryProvider.overrideWith((ref) async => registry),
        sourceDownloadsProvider.overrideWith((ref) async => queue),
      ],
      child: MaterialApp(
        locale: Locale(language),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: child ?? const SourceDownloadScreen(),
      ),
    );
  }
}
