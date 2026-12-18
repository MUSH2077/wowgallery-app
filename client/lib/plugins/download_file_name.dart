import 'media_files.dart';

const downloadTemplateVariables = ['source', 'workId', 'page', 'title'];

enum DownloadTemplateProblem {
  empty,
  unknownVariable,
  unclosedVariable,
  path,
  unusable,
}

String _stem(
  String template, {
  required String source,
  required String workId,
  required int page,
  required String title,
}) => template
    .replaceAll('{source}', source)
    .replaceAll('{workId}', workId)
    .replaceAll('{page}', '$page')
    .replaceAll('{title}', title)
    .replaceAll(RegExp(r'[^\w\u4e00-\u9fff.-]'), '_');

/// Keep existing queue naming byte-for-byte compatible, including a template's
/// literal extension. New drafts are validated separately; old queues are not
/// renamed or migrated by opening settings.
({String fileName, bool truncated}) formatDownloadFileName(
  String template, {
  required String source,
  required String workId,
  required int page,
  required String title,
  required String mimeType,
}) {
  var name = _stem(
    template,
    source: source,
    workId: workId,
    page: page,
    title: title,
  );
  final truncated = name.length > 140;
  if (truncated) name = name.substring(0, 140);
  return (fileName: '$name.${mediaExtension(mimeType)}', truncated: truncated);
}

DownloadTemplateProblem? validateDownloadTemplate(String template) {
  if (template.trim().isEmpty) return DownloadTemplateProblem.empty;
  if (RegExp(r'[/\\\x00-\x1f]').hasMatch(template)) {
    return DownloadTemplateProblem.path;
  }
  final placeholders = RegExp(r'\{([^{}]*)\}');
  if (placeholders
      .allMatches(template)
      .any((match) => !downloadTemplateVariables.contains(match[1]))) {
    return DownloadTemplateProblem.unknownVariable;
  }
  if (RegExp(r'[{}]').hasMatch(template.replaceAll(placeholders, ''))) {
    return DownloadTemplateProblem.unclosedVariable;
  }
  final sample = _stem(
    template,
    source: 'sample',
    workId: '123',
    page: 1,
    title: 'Example',
  );
  if (!RegExp(r'[\w\u4e00-\u9fff]').hasMatch(sample) ||
      !RegExp(r'[\w\u4e00-\u9fff{}]').hasMatch(template)) {
    return DownloadTemplateProblem.unusable;
  }
  return null;
}
