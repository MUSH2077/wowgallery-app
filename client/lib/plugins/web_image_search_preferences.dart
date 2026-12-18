import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/local_write_queue.dart';
import '../core/preference_store.dart';

abstract interface class WebImageSearchDestination {
  String get id;
  String get label;
  Uri get uri;
}

class PluginWebImageSearchDestination implements WebImageSearchDestination {
  const PluginWebImageSearchDestination(this.id, this.label, this.uri);
  @override
  final String id, label;
  @override
  final Uri uri;
}

enum WebImageSearchSite implements WebImageSearchDestination {
  googleLens('google-lens', 'Google Lens', 'https://www.google.com/imghp'),
  yandex('yandex', 'Yandex Images', 'https://yandex.com/images/');

  const WebImageSearchSite(this.id, this.label, this.url);
  @override
  final String id, label;
  final String url;
  @override
  Uri get uri => Uri.parse(url);
}

/// Website choices contain no image, source reference, account or search history.
class WebImageSearchPreferences extends ChangeNotifier {
  WebImageSearchPreferences(
    this.preferences, {
    List<WebImageSearchDestination>? sites,
  }) : _sites = List.unmodifiable(sites ?? WebImageSearchSite.values) {
    _read();
  }
  static const key = 'wowgallery_web_image_search_v1';
  final SharedPreferences preferences;
  final List<WebImageSearchDestination> _sites;
  static final _queues = Expando<LocalWriteQueue>();
  LocalWriteQueue get _writes => _queues[preferences] ??= LocalWriteQueue();
  late final _known = _sites.map((s) => s.id).toSet();
  List<String> _order = [];
  List<String> _storedOrder = [];
  Set<String> _hidden = {};
  bool _disposed = false;
  List<String> get order => List.unmodifiable(_order);
  bool enabled(String id) => _known.contains(id) && !_hidden.contains(id);
  Iterable<WebImageSearchDestination> get sites =>
      _order.map((id) => _sites.firstWhere((site) => site.id == id));
  void _read() {
    _order = <String>{
      for (final legacy in WebImageSearchSite.values)
        if (_known.contains(legacy.id)) legacy.id,
      ..._sites.map((s) => s.id),
    }.toList();
    _storedOrder = List.of(_order);
    _hidden = {};
    final raw = readLocalPreference<String>(preferences, key);
    if (raw == null) return;
    try {
      final value = jsonDecode(raw);
      if (value is! Map || value['version'] != 1) return;
      final requested = value['order'];
      if (requested is List) {
        _storedOrder = requested
            .whereType<String>()
            .where((id) => RegExp(r'^[a-z][a-z0-9_.-]{0,63}$').hasMatch(id))
            .toSet()
            .toList();
        _order = {
          ...requested.whereType<String>().where(_known.contains),
          ..._order,
        }.toList();
      }
      final hidden = value['hidden'];
      if (hidden is List) {
        _hidden = hidden
            .whereType<String>()
            .where((id) => RegExp(r'^[a-z][a-z0-9_.-]{0,63}$').hasMatch(id))
            .toSet();
      }
    } on FormatException {
      /* Invalid optional choices fall back without a startup write. */
    }
  }

  Future<void> setEnabled(String id, bool value) => _change((order, hidden) {
    if (!_known.contains(id)) throw ArgumentError.value(id);
    value ? hidden.remove(id) : hidden.add(id);
  });
  Future<void> move(String id, int delta) => _change((order, hidden) {
    final index = order.indexOf(id);
    if (index < 0 || delta.abs() != 1) throw ArgumentError.value(id);
    final target = (index + delta).clamp(0, order.length - 1);
    order.removeAt(index);
    order.insert(target, id);
  });
  Future<void> _change(
    void Function(List<String>, Set<String>) change,
  ) => _writes.run(() async {
    // A dismissed sheet may finish saving after another sheet is opened.
    // Merge each edit against the last confirmed value inside the shared queue.
    _read();
    final order = List<String>.of(_order), hidden = Set<String>.of(_hidden);
    change(order, hidden);
    var active = 0;
    final storedOrder = <String>[
      for (final id in _storedOrder)
        if (!_known.contains(id))
          id
        else if (active < order.length)
          order[active++],
      ...order.skip(active),
    ];
    await commitLocalPreference(
      preferences,
      key,
      jsonEncode({
        'version': 1,
        'order': storedOrder,
        'hidden': hidden.toList(),
      }),
    );
    _order = order;
    _storedOrder = storedOrder;
    _hidden = hidden;
    if (!_disposed) notifyListeners();
  });
  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
