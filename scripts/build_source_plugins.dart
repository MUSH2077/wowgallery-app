import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';

import 'plugin_messages.dart';

String read(String path) =>
    File(path).readAsStringSync().replaceAll('\r\n', '\n');
String withoutImports(String text) =>
    text.replaceAll(RegExp(r'^import[^;]+;\s*', multiLine: true), '');
String mediaMetadataSource(String text) {
  // Directory-only UI declarations must not change signed image-source bytes.
  for (final declaration in parseString(content: text).unit.declarations) {
    if (declaration is TopLevelVariableDeclaration &&
        declaration.variables.variables.any(
          (variable) => variable.name.lexeme == 'sourceDirectoryFileSorts',
        )) {
      final end = text.startsWith('\n\n', declaration.end)
          ? declaration.end + 2
          : declaration.end;
      return text.replaceRange(declaration.variables.offset, end, '');
    }
  }
  return text;
}

String interpreterCompatible(String text) {
  text = text
      // d4rt 0.2.4 rejects null values in `is Map<String, dynamic>`.
      // JSON object keys are strings; use a Map check at interpreted boundaries.
      .replaceAllMapped(
        RegExp(r'\bis(!?)\s+Map<String,\s*dynamic>'),
        (match) => 'is${match[1]} Map',
      )
      .replaceAll('.whereType<String>()', '.where((value) => value is String)')
      .replaceAll(
        '.whereType<Map<String, dynamic>>()',
        '.where((value) => value is Map)',
      );
  final visitor = ExplicitMaps();
  parseString(content: text).unit.accept(visitor);
  for (final offset in visitor.offsets..sort((a, b) => b.compareTo(a))) {
    text = text.replaceRange(offset, offset, '<String, dynamic>');
  }
  return text;
}

class ExplicitMaps extends RecursiveAstVisitor<void> {
  final offsets = <int>[];
  bool entry(CollectionElement element) =>
      element is MapLiteralEntry ||
      element is IfElement &&
          (entry(element.thenElement) ||
              element.elseElement != null && entry(element.elseElement!));
  @override
  void visitSetOrMapLiteral(SetOrMapLiteral node) {
    if (node.typeArguments == null && node.elements.any(entry))
      offsets.add(node.leftBracket.offset);
    super.visitSetOrMapLiteral(node);
  }
}

/// A recipe is a flat, ordered list. It cannot include another recipe, resolve
/// imports, execute a build script, or read an earlier generated entry.
class PluginBuild {
  PluginBuild(this.root, this.id);
  final Directory root;
  final String id;
  String get path => '${root.path}/plugins/$id';
  late final messages = PluginMessages.read(Directory(path));
  late final manifest = messages.manifestSource;
  final _seen = <String>{};

  String _sdk(String name) {
    final directory = '${root.path}/plugins/sdk';
    requirePlainPath(directory, FileSystemEntityType.directory);
    final file = '$directory/$name.dart';
    requirePlainPath(file, FileSystemEntityType.file);
    final text = read(file);
    messages.validateDartSource(text, file);
    return text;
  }

  String _part(Object? part) {
    if (part == '@mediaFiles' || part == '@mediaMetadata') {
      final text = read(
        File.fromUri(
          Platform.script.resolve(
            '../packages/source_plugin_sdk/lib/source_media_files.dart',
          ),
        ).path,
      );
      return part == '@mediaFiles' ? text : mediaMetadataSource(text);
    }
    if (part is Map &&
        part.length == 2 &&
        part['as'] is String &&
        RegExp(r'^[a-zA-Z_][a-zA-Z_0-9]*$').hasMatch(part['as'] as String)) {
      final literal = jsonEncode(_local(part['text'], 'js'))
          .replaceAll(r'$', r'\$');
      return "final ${part['as']} = $literal;";
    }
    final source = _local(part, 'dart');
    final unit = parseString(content: source).unit;
    for (final directive in unit.directives) {
      if (directive is! ImportDirective ||
          directive.uri.stringValue != 'dart:convert' ||
          directive.configurations.isNotEmpty) {
        throw FormatException('Disallowed dependency in $id/$part');
      }
    }
    return source;
  }

  String _local(Object? name, String extension) {
    if (name is! String ||
        !RegExp(r'^[a-zA-Z0-9_][a-zA-Z0-9_-]*\.(dart|js)$').hasMatch(name) ||
        !name.endsWith('.$extension') ||
        name == 'main.dart' ||
        !_seen.add(name.toLowerCase())) {
      throw FormatException('Invalid or duplicate input for $id: $name');
    }
    final file = '$path/$name';
    requirePlainPath(file, FileSystemEntityType.file);
    return read(file);
  }

  String build() {
    _seen.clear();
    final service = (jsonDecode(manifest) as Map)['role'] == 'imageSearch';
    final recipe = jsonDecode(read('$path/build.json'));
    if (recipe is! Map ||
        recipe.length != 3 ||
        recipe['schema'] != 1 ||
        recipe['parts'] is! List ||
        (recipe['parts'] as List).isEmpty ||
        !const {
          'adapter',
          'annotated',
          'files',
          'content',
          'imageSearch',
        }.contains(recipe['format']) ||
        (recipe['format'] == 'imageSearch') != service) {
      throw FormatException('Invalid build recipe for $id');
    }
    final parts = List<Object?>.of(recipe['parts'] as List);
    final format = recipe['format'];
    final adapter = format == 'adapter';
    final module = adapter ? parts.removeAt(0) : null;
    if (adapter && !const {'@adapter', '@math'}.contains(module) ||
        parts.isEmpty ||
        !parts.any((v) => v is String && v.endsWith('.dart')) ||
        parts.toSet().length != parts.length) {
      throw FormatException('Invalid module sequence for $id');
    }
    final source = parts.map(_part).join('\n');
    final header = '// Generated UI catalog: ${messages.fingerprint}\n';
    if (service) {
      final fallback = jsonEncode(
        messages.localization.locales[messages.localization.defaultLocale],
      ).replaceAll(r'$', r'\$');
      return header +
          interpreterCompatible(
            "import 'dart:convert';\nfinal _engineMessages = <String,String>$fallback;\n"
            "String engineText(String key) => _engineMessages[key] ?? _engineMessages['content']!;\n"
            "${_sdk('image_search_service')}\n${withoutImports(source)}",
          );
    }
    _sdk('ui_templates');
    final ui = messages.lookupSource;
    const generated =
        '// Generated by scripts/build_source_plugins.dart. Edit implementation.dart or entry.dart.\n';
    const convert = "import 'dart:convert';\n";
    late String body;
    if (adapter || format == 'annotated') {
      final shared = module == '@adapter'
          ? [
              'http',
              'remote_models',
              'json_safe',
              'adapter_interface',
              'serialize',
              'entry',
            ].map(_sdk).join('\n')
          : '';
      final math = module == '@math' ? "import 'dart:math' as math;\n" : '';
      body = '$generated$convert$math$ui$shared\n$source';
      if (adapter) body = interpreterCompatible('$body\n');
      body = body.replaceAll(RegExp(r'\bsourcePlugin\b'), '_sourcePlugin');
    } else {
      final original = '${format == "files" ? "" : convert}$source'.replaceAll(
        RegExp(r'\bsourcePlugin\b'),
        '_sourcePlugin',
      );
      final imports = RegExp(
        r'^import[^;]+;',
        multiLine: true,
      ).allMatches(original).map((m) => m.group(0)).join('\n');
      body = '$imports\n$ui${withoutImports(original)}';
    }
    return header + interpreterCompatible("$body\n${_sdk('browse_groups')}");
  }
}

void buildPlugins(
  Directory root, {
  bool check = false,
  bool servicesOnly = false,
}) {
  final plugins = '${root.path}/plugins';
  final ids = sourcePluginIds(plugins);
  final outputs = <String, String>{};
  // Validate authored references before touching outputs, including unused
  // local sources which may be selected by a subsequent recipe change.
  final builds = [for (final id in ids) PluginBuild(root, id)];
  for (final build in builds) {
    for (final file in Directory(
      build.path,
    ).listSync(recursive: true, followLinks: false).whereType<File>()) {
      if (file.path.endsWith('.dart') &&
          file.uri.pathSegments.last != 'main.dart') {
        build.messages.validateDartSource(read(file.path), file.path);
      }
    }
    final isService =
        (jsonDecode(build.manifest) as Map)['role'] == 'imageSearch';
    if (servicesOnly && !isService) continue;
    outputs['${build.path}/manifest.json'] = build.manifest;
  }
  for (final build in builds) {
    if (!outputs.containsKey('${build.path}/manifest.json')) continue;
    outputs['${build.path}/main.dart'] = build.build();
  }
  for (final entry in outputs.entries) {
    final file = File(entry.key);
    if (file.existsSync() && read(file.path) == entry.value) continue;
    if (check) throw StateError('Stale generated file: ${file.path}');
    file.writeAsStringSync(entry.value);
  }
}

void main(List<String> args) {
  if (args.isNotEmpty && !(args.length == 1 && args.single == '--check'))
    throw ArgumentError('Only --check is accepted');
  buildPlugins(Directory.current, check: args.isNotEmpty);
}

// Keep the legacy per-service authoring entry points on the same builder.
String generateImageSearchEntry(Directory root, String id) {
  if (!sourcePluginIds('${root.path}/plugins').contains(id))
    throw FormatException('Unknown service: $id');
  final build = PluginBuild(root, id);
  if ((jsonDecode(build.manifest) as Map)['role'] != 'imageSearch')
    throw FormatException('Invalid service: $id');
  return build.build();
}
