import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/wowpaper/wallpaper_action.dart';
import 'package:wowgallery/features/wowpaper/wallpaper_local_media.dart';
import 'package:wowgallery/plugins/source_registry.dart';

import 'source_host_test.dart' show fixture;

class _SelectedPhoto extends WallpaperLocalMedia {
  _SelectedPhoto(SourceRegistry registry)
    : super(registry, SourceWork.fromJson('sample.one', {'id': '17'}), {
        'id': '17',
      }, video: false);

  @override
  Future<bool> available() async => true;

  @override
  Future<WallpaperLocalInput?> resolve() async => (
    kind: 'photo',
    uri: 'content://media/external/images/media/17',
    root: null,
  );
}

class _SelectedVideo extends WallpaperLocalMedia {
  _SelectedVideo(SourceRegistry registry, SourceWork work, String rendition)
    : super(registry, work, {'id': 'video'}, video: true, variantId: rendition);

  @override
  Future<bool> available() async => true;

  @override
  Future<WallpaperLocalInput?> resolve() async => (
    kind: 'saved',
    uri: 'content://media/external/video/media/17',
    root: null,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('io.wowgallery.wowgallery/wallpaper');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  testWidgets('a page change releases a staged photo without launching', (
    tester,
  ) async {
    final selected = _SelectedPhoto(await fixture());
    final prepare = Completer<String>();
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return call.method == 'prepare' ? prepare.future : null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    var current = true;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WallpaperAction(
            media: selected,
            current: () => current,
            builder: (_, action, _) =>
                TextButton(onPressed: action, child: const Text('Wallpaper')),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Wallpaper'));
    await tester.pump();
    expect(calls, ['prepare']);
    current = false;
    prepare.complete('candidate');
    await tester.pumpAndSettle();
    expect(calls, ['prepare', 'release']);
  });

  testWidgets('a rendition change releases staged video without launching', (
    tester,
  ) async {
    final registry = await fixture();
    final work = SourceWork.fromJson('sample.one', {'id': '17'});
    final prepare = Completer<String>();
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return switch (call.method) {
        'prepare' => prepare.future,
        'launch' => 'cancelled',
        _ => null,
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    Widget view(String rendition) => MaterialApp(
      home: Scaffold(
        body: WallpaperAction(
          media: _SelectedVideo(registry, work, rendition),
          current: () => true,
          builder: (_, action, _) =>
              TextButton(onPressed: action, child: const Text('Wallpaper')),
        ),
      ),
    );

    await tester.pumpWidget(view('480p'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Wallpaper'));
    await tester.pump();
    expect(calls, ['prepare']);
    await tester.pumpWidget(view('720p'));
    prepare.complete('candidate');
    await tester.pumpAndSettle();
    expect(calls, ['prepare', 'release']);
  });
}
