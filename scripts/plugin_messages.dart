import 'dart:convert';
import 'dart:io';

import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:crypto/crypto.dart';

/// Authored UI templates belong to this plugin; the signed manifest is generated.
class PluginMessages {
  PluginMessages.read(Directory directory)
    : source = File('${directory.path}/i18n.json') {
    if (!source.existsSync()) {
      throw FormatException('Missing plugin-owned UI catalog: ${source.path}');
    }
    localization = PluginLocalization.fromJson(
      jsonDecode(source.readAsStringSync()),
    );
    if (localization.isEmpty ||
        !localization.locales.containsKey(localization.defaultLocale)) {
      throw FormatException(
        'UI catalog needs its default language: ${source.path}',
      );
    }
  }

  final File source;
  late final PluginLocalization localization;

  Map<String, String> get fallbackKeys => {
    for (final entry
        in localization.locales[localization.defaultLocale]!.entries)
      entry.value: entry.key,
  };

  Map<String, dynamic> get manifestValue => localization.toJson();
  String get fingerprint =>
      sha256.convert(utf8.encode(jsonEncode(manifestValue))).toString();

  void validateGenerated(PluginLocalization manifest, String entry) {
    final a = localization;
    final same =
        a.defaultLocale == manifest.defaultLocale &&
        a.locales.length == manifest.locales.length &&
        a.locales.entries.every((language) {
          final other = manifest.locales[language.key];
          return other != null &&
              other.length == language.value.length &&
              language.value.entries.every(
                (message) => other[message.key] == message.value,
              );
        });
    if (!same || !entry.startsWith('// Generated UI catalog: $fingerprint\n')) {
      throw FormatException(
        'Stale generated UI catalog for ${source.parent.path}; run build_source_plugins.dart before signing',
      );
    }
  }

  void validateDartSource(String content, String path) {
    final visitor = _MessageReferences();
    parseString(content: content).unit.accept(visitor);
    _validateKeys(visitor.keys, path);
  }

  void _validateKeys(Set<String> keys, String path) {
    final missing = keys.difference(
      localization.locales[localization.defaultLocale]!.keys.toSet(),
    );
    if (missing.isNotEmpty) {
      throw FormatException(
        'UI keys missing from ${source.path} for $path: ${missing.join(', ')}',
      );
    }
  }

  String get lookupSource {
    final literal = jsonEncode(fallbackKeys).replaceAll(r'$', r'\$');
    final templates = jsonEncode(
      localization.locales[localization.defaultLocale]!,
    ).replaceAll(r'$', r'\$');
    return 'final _pluginMessageKeys = <String,String>$literal;\n'
        'final _pluginMessageTemplates = <String,String>$templates;\n'
        '${File('${source.parent.parent.path}/sdk/ui_templates.dart').readAsStringSync().replaceAll('\r\n', '\n')}\n';
  }

  String get manifestSource {
    final file = File('${source.parent.path}/manifest.json');
    final value = jsonMap(jsonDecode(file.readAsStringSync()));
    if (value['id'] !=
        source.parent.uri.pathSegments.where((v) => v.isNotEmpty).last) {
      throw FormatException(
        'Plugin ID does not match its directory: ${file.path}',
      );
    }
    final references = <String>{};
    void collect(Object? node) {
      if (node is List) {
        for (final child in node) collect(child);
      } else if (node is Map) {
        for (final entry in node.entries) {
          if (entry.key == 'i18n') continue;
          if (_MessageReferences.fields.contains(entry.key) &&
              entry.value is String) {
            references.add(entry.value as String);
          }
          collect(entry.value);
        }
      }
    }

    collect(value);
    _validateKeys(references, file.path);
    value['i18n'] = manifestValue;
    return const JsonEncoder.withIndent('  ').convert(value) + '\n';
  }
}

class _MessageReferences extends RecursiveAstVisitor<void> {
  final keys = <String>{};
  static final fields = {
    'messageKey',
    for (final field in PluginLocalization.uiFields) '${field}Key',
  };
  void reference(Expression value) {
    if (value is SimpleStringLiteral) keys.add(value.value);
    if (value is ConditionalExpression) {
      reference(value.thenExpression);
      reference(value.elseExpression);
    }
  }

  @override
  void visitMapLiteralEntry(MapLiteralEntry node) {
    super.visitMapLiteralEntry(node);
    if (node.key is SimpleStringLiteral &&
        fields.contains((node.key as SimpleStringLiteral).value)) {
      reference(node.value);
    }
  }

  @override
  void visitNamedExpression(NamedExpression node) {
    super.visitNamedExpression(node);
    if (fields.contains(node.name.label.name)) reference(node.expression);
  }

  @override
  void visitAssignmentExpression(AssignmentExpression node) {
    super.visitAssignmentExpression(node);
    final target = node.leftHandSide;
    if (target is IndexExpression &&
        target.index is SimpleStringLiteral &&
        fields.contains((target.index as SimpleStringLiteral).value)) {
      reference(node.rightHandSide);
    }
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    super.visitMethodInvocation(node);
    if (['pluginTextFallback', '_unsupported'].contains(node.methodName.name) &&
        node.argumentList.arguments.isNotEmpty) {
      reference(node.argumentList.arguments.first);
    }
  }

  @override
  void visitEnumDeclaration(EnumDeclaration node) {
    super.visitEnumDeclaration(node);
    for (final constructor
        in node.members.whereType<ConstructorDeclaration>()) {
      final position = constructor.parameters.parameters.indexWhere((
        parameter,
      ) {
        final value = parameter is DefaultFormalParameter
            ? parameter.parameter
            : parameter;
        return value is FieldFormalParameter && value.name.lexeme == 'labelKey';
      });
      if (position < 0) continue;
      for (final constant in node.constants) {
        final arguments = constant.arguments?.argumentList.arguments;
        if (arguments != null && arguments.length > position)
          reference(arguments[position]);
      }
    }
  }
}

void requirePlainPath(
  String path,
  FileSystemEntityType expected, {
  bool optional = false,
}) {
  final actual = FileSystemEntity.typeSync(path, followLinks: false);
  if (actual == expected ||
      (optional && actual == FileSystemEntityType.notFound))
    return;
  throw FormatException('Missing or linked plugin path: $path');
}

List<String> sourcePluginIds([String root = 'plugins']) {
  requirePlainPath(root, FileSystemEntityType.directory);
  requirePlainPath('$root/catalog.json', FileSystemEntityType.file);
  final ids = (jsonDecode(
    File('$root/catalog.json').readAsStringSync(),
  ) as List).cast<String>();
  if (ids.isEmpty ||
      ids.contains("sdk") ||
      ids.contains("repository") ||
      ids.contains("bundled") ||
      ids.toSet().length != ids.length ||
      ids.any((id) => !RegExp(r'^[a-z][a-z0-9-]*$').hasMatch(id))) {
    throw const FormatException('Invalid source plugin catalog');
  }
  for (final id in ids) {
    final path = '$root/$id';
    requirePlainPath(path, FileSystemEntityType.directory);
    for (final name in [
      'i18n.json',
      'manifest.json',
      'main.dart',
      'build.json',
    ]) {
      requirePlainPath(
        '$path/$name',
        FileSystemEntityType.file,
        optional: name != 'manifest.json',
      );
    }
  }
  return ids;
}
