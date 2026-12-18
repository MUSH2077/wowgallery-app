part of 'source_plugin_sdk.dart';

/// Plain UI templates shipped inside the signed manifest, never executable code.
class PluginLocalization {
  PluginLocalization.fromJson(Object? value) {
    final json = jsonMap(value);
    defaultLocale = json['defaultLocale'] as String? ?? 'en';
    final tables = <String, Map<String, String>>{};
    var characters = 0;
    final raw = jsonMap(json['locales']);
    if (raw.length > 32) throw const FormatException('Too many UI locales');
    for (final entry in raw.entries) {
      final messages = jsonMap(entry.value);
      if (messages.length > 4096) {
        throw const FormatException('Too many plugin UI messages');
      }
      final table = <String, String>{};
      for (final message in messages.entries) {
        if (!RegExp(r'^[a-zA-Z][a-zA-Z0-9_.-]{0,127}$').hasMatch(message.key) ||
            message.value is! String ||
            (message.value as String).length > 8192) {
          throw const FormatException('Invalid plugin UI message');
        }
        table[message.key] = message.value as String;
        characters += message.key.length + (message.value as String).length;
        if (characters > 1024 * 1024)
          throw const FormatException('Plugin UI catalog exceeds size limit');
      }
      tables[entry.key] = Map.unmodifiable(table);
    }
    locales = Map.unmodifiable(tables);
  }
  late final String defaultLocale;
  late final Map<String, Map<String, String>> locales;
  bool get isEmpty => locales.isEmpty;
  PluginMessageReference? identify(String message) {
    if (message.length > 8192) return null;
    for (final table in [locales[defaultLocale], locales['en']]) {
      if (table == null) continue;
      for (final entry in table.entries) {
        final args = _matchTemplate(entry.value, message);
        if (args != null) return PluginMessageReference(entry.key, args);
      }
    }
    return null;
  }

  // Legacy text matching is deterministic and bounded. Adjacent placeholders
  // are ambiguous and deliberately stay as their original fallback text.
  static Map<String, dynamic>? _matchTemplate(String template, String message) {
    final slots = RegExp(r'\{(p\d+)\}').allMatches(template).toList();
    if (slots.isEmpty) return template == message ? {} : null;
    if (slots.length > 12 ||
        !message.startsWith(template.substring(0, slots.first.start)))
      return null;
    var cursor = slots.first.start;
    final args = <String, dynamic>{};
    for (var i = 0; i < slots.length; i++) {
      final slot = slots[i];
      final end = i + 1 < slots.length ? slots[i + 1].start : template.length;
      final separator = template.substring(slot.end, end);
      if (separator.isEmpty && i + 1 < slots.length) return null;
      final stop = separator.isEmpty
          ? message.length
          : message.indexOf(separator, cursor);
      if (stop < cursor || stop - cursor > 1024) return null;
      args[slot[1]!] = message.substring(cursor, stop);
      cursor = stop + separator.length;
    }
    return cursor == message.length ? args : null;
  }

  String text(
    String? key, {
    required String locale,
    required String fallback,
    Map<String, dynamic> args = const {},
  }) {
    if (key == null) return fallback;
    final candidates = [locale, locale.split('-').first, 'en', defaultLocale];
    String? template;
    for (final language in candidates) {
      template = locales[language]?[key];
      if (template != null) break;
    }
    if (template == null) return fallback;
    final names = RegExp(r'\{([a-zA-Z]\w*)\}').allMatches(template);
    if (names.any((match) => !args.containsKey(match[1]))) return fallback;
    return template.replaceAllMapped(
      RegExp(r'\{([a-zA-Z]\w*)\}'),
      (match) => '${args[match[1]]}',
    );
  }

  /// Only explicit UI references are resolved. Content and machine values stay raw.
  Map<String, dynamic> declaration(Map<String, dynamic> value, String locale) {
    Object? visit(Object? node) {
      if (node is List) return node.map(visit).toList();
      if (node is! Map) return node;
      final map = jsonMap(
        node,
      ).map((key, item) => MapEntry(key, key == 'when' ? item : visit(item)));
      for (final field in uiFields) {
        if (map[field] is String && map['${field}Key'] is String) {
          map[field] = text(
            map['${field}Key'] as String,
            locale: locale,
            fallback: map[field] as String,
            args: jsonMap(map['${field}Args']),
          );
        }
      }
      return map;
    }

    return jsonMap(visit(value));
  }

  static const uiFields = {
    'label',
    'title',
    'help',
    'helperText',
    'placeholder',
    'description',
    'notice',
    'warning',
    'message',
    'emptyTitle',
    'emptyDescription',
    'scope',
    'subtitle',
    'hint',
    'emptyMessage',
    'submitLabel',
    'playbackUnavailableReason',
    'unavailableReason',
    'disabledReason',
    'name',
    'statusLabel',
    'interactionNotice',
    'countLabel',
    'creatorLabel',
    'typeLabel',
  };
  Map<String, dynamic> toJson() => {
    'defaultLocale': defaultLocale,
    'locales': locales,
  };
}

class PluginMessageReference {
  const PluginMessageReference(this.key, this.args);
  final String key;
  final Map<String, dynamic> args;
}
