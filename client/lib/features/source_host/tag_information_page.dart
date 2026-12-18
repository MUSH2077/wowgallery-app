import 'package:wowgallery/plugins/source_browse_policy.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../core/host_strings.dart';
import '../../plugins/source_registry.dart';
import '../../plugins/plugin_runtime.dart';
import 'gallery_article.dart';
import 'source_session.dart';
import 'source_widgets.dart';
import 'tag_information_controller.dart';

bool supportsTagRelations(SourceDescription description) => [
  'tagAliases',
  'tagImplicationsOut',
  'tagImplicationsIn',
].any(description.capabilities.supports);

class TagInformationPage extends ConsumerStatefulWidget {
  const TagInformationPage(
    this.registry,
    this.instanceId,
    this.tag, {
    super.key,
  });
  final SourceRegistry registry;
  final String instanceId, tag;

  @override
  ConsumerState<TagInformationPage> createState() => _TagInformationPageState();
}

class _TagInformationPageState extends ConsumerState<TagInformationPage>
    with SourceSessionPageGuard<TagInformationPage> {
  TagInformationController? _controller;
  SourceDescription? _description;
  Object? _error;
  int _generation = 0;
  PluginCancellation? _discovery;
  bool _retired = false;
  @override
  String get sessionInstanceId => widget.instanceId;

  @override
  void initState() {
    super.initState();
    unawaited(reloadSourceContent());
  }

  @override
  void didUpdateWidget(TagInformationPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.instanceId != widget.instanceId ||
        oldWidget.tag != widget.tag ||
        !identical(oldWidget.registry, widget.registry)) {
      clearSourceContent();
      unawaited(reloadSourceContent());
    }
  }

  @override
  void clearSourceContent() {
    ++_generation;
    _discovery?.cancel();
    _controller?.dispose();
    _controller = null;
    _description = null;
    if (mounted) {
      setState(() {
        _error = null;
        _retired = true;
      });
    }
  }

  @override
  Future<void> reloadSourceContent() async {
    final generation = ++_generation;
    _discovery?.cancel();
    final discovery = _discovery = PluginCancellation();
    if (mounted) {
      setState(() {
        _error = null;
        _retired = false;
      });
    }
    final registry = widget.registry;
    final id = widget.instanceId;
    final snapshot = registry.browseSessionContext(id);
    try {
      final version = await bindSourceSession();
      if (!mounted || generation != _generation) return;
      final description = await registry.descriptionFor(
        id,
        cancellation: discovery,
      );
      if (!sourceResponseCurrent(version) ||
          generation != _generation ||
          snapshot != registry.browseSessionContext(id)) {
        return;
      }
      _description = description;
      final operations = [
        'wiki',
        'relatedTags',
        'tagAliases',
        'tagImplicationsOut',
        'tagImplicationsIn',
      ].where(description.capabilities.supports).toList();
      _controller?.dispose();
      final controller = TagInformationController(
        tag: widget.tag,
        operations: operations,
        context: () => registry.browseSessionContext(id),
        read: (operation, parameters, cancellation) => registry.call(
          id,
          operation,
          parameters,
          cancellation: cancellation,
        ),
      );
      controller.addListener(_changed);
      setState(() {
        _controller = controller;
        _error = null;
      });
      await controller.loadAll();
    } catch (error) {
      if (mounted &&
          generation == _generation &&
          snapshot == registry.browseSessionContext(id)) {
        setState(() => _error = error);
      }
    }
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  VoidCallback? _search(String name) {
    final target = _description?.tagDestination(name);
    return target == null
        ? null
        : () => context.push(
            browsePath(widget.instanceId, target.operation, target.parameters),
          );
  }

  Widget _tag(String name) => GestureDetector(
    onLongPress: () => Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            TagInformationPage(widget.registry, widget.instanceId, name),
      ),
    ),
    child: ActionChip(label: Text(name), onPressed: _search(name)),
  );

  @override
  void dispose() {
    ++_generation;
    _discovery?.cancel();
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    watchSourceSession();
    final strings = HostStrings.messages;
    final titles = {
      'wiki': strings.hTagInformationWiki,
      'relatedTags': strings.hTagInformationRelated,
      'tagAliases': strings.hTagInformationAliases,
      'tagImplicationsOut': strings.hTagInformationOutgoing,
      'tagImplicationsIn': strings.hTagInformationIncoming,
    };
    final controller = _controller;
    return Scaffold(
      appBar: AppBar(title: Text(widget.tag)),
      body: _retired
          ? Center(
              child: TextButton(
                onPressed: reloadSourceContent,
                child: Text(strings.hTagInformationRefresh),
              ),
            )
          : _error != null
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(sourceError(_error!)),
                  TextButton(
                    onPressed: reloadSourceContent,
                    child: Text(strings.hTagInformationRetry),
                  ),
                ],
              ),
            )
          : controller == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                TextButton(
                  onPressed: _search(widget.tag),
                  child: Text(strings.hTagInformationSearch),
                ),
                Text(strings.hTagInformationExplain),
                for (final operation in controller.operations)
                  _section(operation, titles[operation]!, controller),
              ],
            ),
    );
  }

  Widget _section(
    String operation,
    String title,
    TagInformationController controller,
  ) {
    final strings = HostStrings.messages;
    final section = controller.sections[operation];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            if (section?.canonicalName != null) _tag(section!.canonicalName!),
            if (section != null) ...[
              if (section.tags.isNotEmpty)
                Wrap(
                  spacing: 8,
                  children: [for (final name in section.tags) _tag(name)],
                ),
              for (final record in section.records)
                GalleryArticle(widget.registry, widget.instanceId, record),
              if (section.loading) const LinearProgressIndicator(),
              if (section.error != null) ...[
                Text(
                  section.error is FormatException &&
                          (section.error as FormatException).message ==
                              'tagInformationCursor'
                      ? strings.hTagInformationCursor
                      : section.error is FormatException &&
                            (section.error as FormatException).message ==
                                'tagInformationCanonicalChanged'
                      ? strings.hTagInformationAliasesChanged
                      : sourceError(section.error!),
                ),
                TextButton(
                  onPressed:
                      section.error is FormatException &&
                          (section.error as FormatException).message ==
                              'tagInformationCanonicalChanged'
                      ? () => controller.reload(operation)
                      : () => controller.load(operation),
                  child: Text(strings.hTagInformationRetry),
                ),
              ] else if (section.loaded && !section.loading) ...[
                if (section.tags.isEmpty &&
                    section.records.isEmpty &&
                    section.cursor == null)
                  Text(strings.hTagInformationEmpty),
                if (section.cursor != null)
                  TextButton(
                    onPressed: () => controller.load(operation),
                    child: Text(strings.hTagInformationMore),
                  ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}
