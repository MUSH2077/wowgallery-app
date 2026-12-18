import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../plugins/plugin_runtime.dart';

typedef TagInformationRead =
    Future<Map<String, dynamic>> Function(
      String operation,
      Map<String, dynamic> parameters,
      PluginCancellation cancellation,
    );

class TagInformationSection {
  final tags = <String>[];
  final records = <Map<String, dynamic>>[];
  final cursors = <String>{};
  String? canonicalName;
  dynamic cursor;
  Object? error;
  bool loading = false, loaded = false;
  PluginCancellation? request;
}

/// Page-local cache. The owner retires it on account/source changes; context is
/// checked again at completion, so a delayed store notification cannot accept it.
class TagInformationController extends ChangeNotifier {
  TagInformationController({
    required this.tag,
    required this.operations,
    required this.read,
    required this.context,
  });
  final String tag;
  final List<String> operations;
  final TagInformationRead read;
  final String Function() context;
  final sections = <String, TagInformationSection>{};
  int _generation = 0;
  bool _disposed = false;

  Future<void> loadAll() async {
    await Future.wait(operations.map((operation) => load(operation)));
  }

  void invalidate() {
    ++_generation;
    for (final section in sections.values) {
      section.request?.cancel();
    }
    sections.clear();
    if (!_disposed) notifyListeners();
  }

  Future<void> reload(String operation) {
    sections.remove(operation)?.request?.cancel();
    return load(operation);
  }

  Future<void> load(String operation) async {
    if (_disposed || !operations.contains(operation)) return;
    final section = sections.putIfAbsent(operation, TagInformationSection.new);
    if (section.loading || (section.loaded && section.cursor == null)) return;
    final generation = _generation;
    final snapshot = context();
    final cancellation = PluginCancellation();
    final cursor = section.cursor;
    section.request = cancellation;
    section.loading = true;
    section.error = null;
    notifyListeners();
    bool current() =>
        !_disposed &&
        generation == _generation &&
        identical(sections[operation], section) &&
        identical(section.request, cancellation) &&
        !cancellation.isCancelled &&
        snapshot == context();
    try {
      final result = await cancellation.wait(
        read(operation, {
          'query': tag,
          if (cursor != null) 'cursor': cursor,
        }, cancellation),
      );
      if (!current()) return;
      final next = result['cursor'];
      final key = next == null ? null : jsonEncode(next);
      if (key != null &&
          (key == jsonEncode(cursor) || section.cursors.contains(key))) {
        throw const FormatException('tagInformationCursor');
      }
      final canonical = result['canonicalName'];
      if (section.canonicalName != null && canonical != section.canonicalName) {
        throw const FormatException('tagInformationCanonicalChanged');
      }
      for (final row in jsonMaps(result['tags'])) {
        final name = row['name'];
        if (name is String && name.isNotEmpty && !section.tags.contains(name)) {
          section.tags.add(name);
        }
      }
      section.records.addAll(jsonMaps(result['records']));
      if (canonical is String && canonical.isNotEmpty) {
        section.canonicalName = canonical;
      }
      if (key != null) section.cursors.add(key);
      section.cursor = next;
      section.loaded = true;
    } catch (error) {
      if (current()) section.error = error;
    } finally {
      if (current()) {
        section.loading = false;
        section.request = null;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    invalidate();
    super.dispose();
  }
}
