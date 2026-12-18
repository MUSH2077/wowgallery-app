import 'package:flutter/material.dart';
import '../../core/host_strings.dart';
import '../../plugins/download_file_name.dart';
import '../../shared/widgets/wow_containers.dart';
import 'source_widgets.dart';

class DownloadFileNameSetting extends StatelessWidget {
  const DownloadFileNameSetting({
    required this.template,
    required this.save,
    super.key,
  });
  final String template;
  final Future<void> Function(String) save;
  @override
  Widget build(BuildContext context) => ListTile(
    key: const ValueKey('download-filename-setting'),
    title: Text(ht('hDownloadFilename530')),
    subtitle: Text(template, maxLines: 2, overflow: TextOverflow.ellipsis),
    trailing: const Icon(Icons.edit_outlined),
    onTap: () => showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => DownloadFileNameEditor(template: template, save: save),
    ),
  );
}

class DownloadFileNameEditor extends StatefulWidget {
  const DownloadFileNameEditor({
    required this.template,
    required this.save,
    super.key,
  });
  final String template;
  final Future<void> Function(String) save;
  @override
  State<DownloadFileNameEditor> createState() => _DownloadFileNameEditorState();
}

class _DownloadFileNameEditorState extends State<DownloadFileNameEditor> {
  late final _text = TextEditingController(text: widget.template)
    ..addListener(_changed);
  final _focus = FocusNode();
  bool _saving = false, _confirming = false;
  String? _error;
  bool get _dirty => _text.text != widget.template;
  void _changed() {
    if (mounted) setState(() => _error = null);
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _cancel() async {
    if (_saving || _confirming) return;
    if (_dirty) {
      _confirming = true;
      final discard = await showWowConfirmDialog(
        context: context,
        title: ht('hDownloadTemplateDiscard'),
        cancelLabel: ht('hDownloadTemplateKeepEditing'),
        confirmLabel: ht('hDownloadTemplateDiscardAction'),
        destructive: true,
      );
      _confirming = false;
      if (discard != true) return;
    }
    if (mounted) Navigator.pop(context);
  }

  Future<void> _save() async {
    if (_saving ||
        _confirming ||
        validateDownloadTemplate(_text.text) != null) {
      return;
    }
    final draft = _text.text;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.save(draft);
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (mounted) setState(() => _error = sourceError(error));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String? _problem(DownloadTemplateProblem? problem) => switch (problem) {
    null => null,
    DownloadTemplateProblem.empty => ht('hDownloadTemplateEmpty'),
    DownloadTemplateProblem.unknownVariable => ht('hDownloadTemplateUnknown'),
    DownloadTemplateProblem.unclosedVariable => ht('hDownloadTemplateUnclosed'),
    DownloadTemplateProblem.path => ht('hDownloadTemplateNoPath'),
    DownloadTemplateProblem.unusable => ht('hDownloadTemplateUnusable'),
  };

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final problem = validateDownloadTemplate(_text.text);
    final title = ht('hDownloadTemplateExampleTitle');
    final examples =
        [
              (
                label: 'hDownloadTemplateSingle',
                page: 1,
                mime: 'image/jpeg',
                title: title,
              ),
              (
                label: 'hDownloadTemplateMulti',
                page: 7,
                mime: 'image/png',
                title: title * 40,
              ),
              (
                label: 'hDownloadTemplateVideo',
                page: 3,
                mime: 'video/mp4',
                title: title,
              ),
            ]
            .map(
              (sample) => (
                label: sample.label,
                value: formatDownloadFileName(
                  _text.text,
                  source: 'sample',
                  workId: '12345',
                  page: sample.page,
                  title: sample.title,
                  mimeType: sample.mime,
                ),
              ),
            )
            .toList();
    return PopScope(
      canPop: !_dirty && !_saving,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _cancel();
      },
      child: AlertDialog(
        scrollable: true,
        title: Text(ht('hDownloadFilename530')),
        content: SizedBox(
          width: 480,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                key: const ValueKey('download-template-input'),
                controller: _text,
                focusNode: _focus,
                enabled: !_saving,
                minLines: 1,
                maxLines: 3,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _save(),
                decoration: InputDecoration(
                  errorText: _problem(problem),
                  errorMaxLines: 5,
                ),
              ),
              Wrap(
                spacing: 6,
                children: [
                  for (final variable in downloadTemplateVariables)
                    Tooltip(
                      message: ht('hDownloadTemplateVariable_$variable'),
                      child: ActionChip(
                        label: Text('{$variable}'),
                        onPressed: _saving
                            ? null
                            : () {
                                final range = _text.selection;
                                final start = range.isValid
                                    ? range.start
                                    : _text.text.length;
                                final end = range.isValid ? range.end : start;
                                final text = '{$variable}';
                                _text.value = TextEditingValue(
                                  text: _text.text.replaceRange(
                                    start,
                                    end,
                                    text,
                                  ),
                                  selection: TextSelection.collapsed(
                                    offset: start + text.length,
                                  ),
                                );
                                _focus.requestFocus();
                              },
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              for (final sample in examples)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        ht(sample.label),
                        style: Theme.of(context).textTheme.labelLarge,
                      ),
                      SelectableText(sample.value.fileName),
                    ],
                  ),
                ),
              if (examples.any((example) => example.value.truncated))
                Text(ht('hDownloadTemplateTruncated')),
              if (RegExp(
                r'\.(jpg|jpeg|png|gif|zip|mp4)$',
                caseSensitive: false,
              ).hasMatch(_text.text))
                Text(ht('hDownloadTemplateExtension')),
              Text(ht('hDownloadTemplateNewTasksOnly')),
              if (_error != null)
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : _cancel,
            child: Text(ht('hCancel393')),
          ),
          FilledButton(
            key: const ValueKey('download-template-save'),
            onPressed: _saving || problem != null ? null : _save,
            child: _saving
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(),
                  )
                : Text(ht('hSave44')),
          ),
        ],
      ),
    );
  }
}
