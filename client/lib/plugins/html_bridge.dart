import 'dart:convert';
import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

/// Pure, bounded DOM extraction. Plugins own selectors; no script or network runs.
Map<String, dynamic> extractHtml(Map<String, dynamic> arguments) {
  final source = '${arguments['html'] ?? ''}';
  final groups = jsonMaps(arguments['groups']);
  if (utf8.encode(source).length > 1024 * 1024 || groups.length > 8) {
    throw const FormatException('HTML 解析超过大小限制');
  }
  final document = html.parse(source);
  final result = <String, dynamic>{};
  var remaining = 256 * 1024;
  String bounded(String value) {
    final limit = remaining.clamp(0, 16384);
    final text = value.length > limit ? value.substring(0, limit) : value;
    remaining -= text.length;
    return text;
  }

  for (final group in groups) {
    final fields = jsonMaps(group['fields']);
    if (fields.length > 12 || '${group['selector']}'.length > 256) {
      throw const FormatException('HTML 选择器超过限制');
    }
    final found = document.querySelectorAll('${group['selector']}');
    if (group['requireComplete'] == true && found.length > 64) {
      throw const FormatException('HTML result collection exceeds its limit');
    }
    final nodes = found.take(64);
    result['${group['key']}'] = [
      for (final node in nodes)
        {
          for (final field in fields)
            '${field['key']}': () {
              final selector = '${field['selector'] ?? ''}';
              if (selector.length > 256) {
                throw const FormatException('HTML 选择器超过限制');
              }
              String read(Element selected) => bounded(
                field['previousLabel'] == true
                    ? selected.previousElementSibling?.text.trim() ?? ''
                    : field['attribute'] == null
                    ? selected.text.trim()
                    : selected.attributes['${field['attribute']}'] ?? '',
              );
              if (field['all'] == true) {
                final selected = selector.isEmpty
                    ? [node]
                    : node.querySelectorAll(selector);
                if (selected.length > 64) {
                  throw const FormatException(
                    'HTML field collection exceeds its limit',
                  );
                }
                return selected.map(read).toList();
              }
              final selected = selector.isEmpty
                  ? node
                  : node.querySelector(selector);
              return selected == null ? null : read(selected);
            }(),
        },
    ];
  }
  return result;
}
