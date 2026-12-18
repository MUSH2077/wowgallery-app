import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/widgets.dart';
import 'platform_bridge.dart';
import 'source_downloads.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

enum SavedMediaState { available, missing, unavailable }

/// Check only recorded local destinations. Permission and I/O failures are not
/// proof of deletion, and never authorize a new download on their own.
Future<Map<String, SavedMediaState>> inspectSavedMedia(
  Iterable<String> values,
) async {
  final uris = values.toSet();
  final states = <String, SavedMediaState>{};
  final content = uris
      .where((uri) => uri.startsWith('content://media/'))
      .toList();
  if (content.isNotEmpty) {
    try {
      final result = await sourcePlatformChannel
          .invokeMapMethod<String, String>('savedMediaStates', {
            'uris': content,
          });
      for (final uri in content) {
        states[uri] = switch (result?[uri]) {
          'available' => SavedMediaState.available,
          'missing' => SavedMediaState.missing,
          _ => SavedMediaState.unavailable,
        };
      }
    } catch (_) {
      for (final uri in content) {
        states[uri] = SavedMediaState.unavailable;
      }
    }
  }
  for (final uri in uris) {
    if (states.containsKey(uri)) continue;
    if (uri.startsWith('content:') ||
        uri.contains('://') && !uri.startsWith('file:')) {
      states[uri] = SavedMediaState.unavailable;
      continue;
    }
    try {
      final file = uri.startsWith('file:')
          ? File.fromUri(Uri.parse(uri))
          : File(uri);
      final handle = await file.open();
      await handle.close();
      states[uri] = SavedMediaState.available;
    } on FileSystemException catch (error) {
      states[uri] = [2, 3, 20].contains(error.osError?.errorCode)
          ? SavedMediaState.missing
          : SavedMediaState.unavailable;
    } catch (_) {
      states[uri] = SavedMediaState.unavailable;
    }
  }
  return states;
}

/// One asynchronous inventory per queue change/resume, shared by every card.
/// A successful download record alone does not prove the file still exists.
class SavedMediaAvailability extends ChangeNotifier
    with WidgetsBindingObserver {
  SavedMediaAvailability(this.records) {
    refresh();
  }
  bool _observing = false;
  void observeLifecycle() {
    if (_observing) return;
    _observing = true;
    WidgetsBinding.instance.addObserver(this);
  }

  final List<SourceDownload> Function() records;
  Set<String> _works = {};
  int _generation = 0;
  String? _snapshot;
  bool contains(WorkRef work) => _works.contains(jsonEncode(work.toJson()));
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(refresh(force: true));
  }

  Future<void> refresh({bool force = false}) async {
    final successful = records()
        .where((r) => r.status == 'completed' && r.localUri != null)
        .toList();
    final snapshot = jsonEncode(
      successful.map((r) => [r.id, r.ref.work.toJson(), r.localUri]).toList(),
    );
    if (!force && snapshot == _snapshot) return;
    _snapshot = snapshot;
    final generation = ++_generation;
    final accessible = <String>{};
    final content = successful
        .map((r) => r.localUri!)
        .where((uri) => uri.startsWith('content://media/'))
        .toSet();
    if (content.isNotEmpty) {
      try {
        accessible.addAll(
          await sourcePlatformChannel.invokeListMethod<String>(
                'accessibleSavedMedia',
                {'uris': content.toList()},
              ) ??
              [],
        );
      } catch (_) {
        // Unavailable storage is not presented as a successful save.
      }
    }
    for (final record in successful) {
      final uri = record.localUri!;
      if (uri.startsWith('content:')) continue;
      try {
        final file = uri.startsWith('file:')
            ? File.fromUri(Uri.parse(uri))
            : File(uri);
        final handle = await file.open();
        await handle.close();
        accessible.add(uri);
      } catch (_) {
        // Deleted or unreadable files cannot carry a saved badge.
      }
    }
    if (generation != _generation) return;
    _works = {
      for (final r in successful)
        if (accessible.contains(r.localUri)) jsonEncode(r.ref.work.toJson()),
    };
    notifyListeners();
  }

  @override
  void dispose() {
    _generation++;
    if (_observing) WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}
