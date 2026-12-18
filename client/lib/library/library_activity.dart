import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import '../plugins/source_registry.dart';

String libraryWorkKey(WorkRef ref) => jsonEncode(['work', ref.toJson()]);
String libraryCreatorKey(CreatorRef ref) =>
    jsonEncode(['creator', ref.toJson()]);

/// Transient write state shared by detail, cards and menus. Saved state stays
/// in the library stores and only changes after their transaction commits.
class LibraryActivity extends ChangeNotifier {
  final _pending = <String, String>{};
  bool _disposed = false;
  bool busy(String key) => _pending.containsKey(key);
  String? action(String key) => _pending[key];

  Future<void> run(
    String key,
    String action,
    Future<void> Function() write,
  ) async {
    await runMany([key], action, write);
  }

  Future<bool> runMany(
    Iterable<String> keys,
    String action,
    Future<void> Function() write,
  ) async {
    final locked = keys.toSet();
    if (_disposed || locked.any(busy)) return false;
    for (final key in locked) {
      _pending[key] = action;
    }
    notifyListeners();
    try {
      await write();
    } finally {
      for (final key in locked) {
        _pending.remove(key);
      }
      if (!_disposed) notifyListeners();
    }
    return true;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

final libraryActivityProvider =
    ChangeNotifierProvider.family<LibraryActivity, SourceRegistry>(
      (ref, registry) => LibraryActivity(),
    );
