import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import '../../plugins/plugin_runtime.dart';
import '../../plugins/source_registry.dart';
import '../../shared/widgets/wow_components.dart';
import 'source_widgets.dart';
import 'source_tag_presentation.dart';

class GallerySearch extends StatefulWidget {
  const GallerySearch(
    this.registry,
    this.instanceId,
    this.description,
    this.controller,
    this.onSearch, {
    this.focusNode,
    this.showInputBar = true,
    super.key,
  });
  final SourceRegistry registry;
  final String instanceId;
  final SourceDescription description;
  final TextEditingController controller;
  final Future<void> Function() onSearch;
  final FocusNode? focusNode;
  final bool showInputBar;
  @override
  State<GallerySearch> createState() => _GallerySearchState();
}

class _GallerySearchState extends State<GallerySearch> {
  FocusNode? _ownedFocus;
  FocusNode get _focus => widget.focusNode ?? (_ownedFocus ??= FocusNode());
  Timer? _timer;
  PluginCancellation? _request;
  int _generation = 0;
  List<Map<String, dynamic>> _suggestions = [];
  Object? _error;
  @override
  void initState() {
    super.initState();
    _focus.addListener(_changed);
    widget.controller.addListener(_changed);
  }

  @override
  void dispose() {
    _generation++;
    _timer?.cancel();
    _request?.cancel();
    widget.controller.removeListener(_changed);
    _focus.removeListener(_changed);
    _ownedFocus?.dispose();
    super.dispose();
  }

  void _changed() {
    _timer?.cancel();
    _request?.cancel();
    final generation = ++_generation;
    setState(() {
      _suggestions = [];
      _error = null;
    });
    final query = widget.controller.text.trim().split(RegExp(r'\s+')).last;
    if (!_focus.hasFocus ||
        query.isEmpty ||
        !widget.description.capabilities.supports('searchSuggestions')) {
      return;
    }
    _timer = Timer(const Duration(milliseconds: 350), () async {
      final request = PluginCancellation();
      _request = request;
      try {
        final result = await widget.registry.call(
          widget.instanceId,
          'searchSuggestions',
          {'query': query},
          cancellation: request,
        );
        if (mounted && generation == _generation) {
          setState(
            () => _suggestions = jsonMaps(result['tags']).take(12).toList(),
          );
        }
      } catch (error) {
        if (mounted && generation == _generation) {
          setState(() => _error = error);
        }
      }
    });
  }

  Future<void> _submit([String? value]) async {
    if (value != null) widget.controller.text = value;
    _focus.unfocus();
    try {
      await widget.onSearch();
    } catch (error) {
      if (mounted) setState(() => _error = error);
    }
  }

  void _insert(String tag) {
    final next = widget.controller.text.replaceFirst(RegExp(r'\S*\s*$'), tag);
    widget.controller.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: next.length),
    );
  }

  Future<void> _trending() async {
    _timer?.cancel();
    _request?.cancel();
    final generation = ++_generation;
    final token = _request = PluginCancellation();
    try {
      final result = await widget.registry.call(
        widget.instanceId,
        'trendingTags',
        {},
        cancellation: token,
      );
      if (mounted && generation == _generation) {
        setState(
          () => _suggestions = jsonMaps(result['tags']).take(20).toList(),
        );
      }
    } catch (error) {
      if (mounted && generation == _generation) setState(() => _error = error);
    }
  }

  Future<void> _removeHistory(String? term) async {
    try {
      await widget.registry.gallery.updateNavigation(
        widget.instanceId,
        (state) => {
          ...state,
          'searchHistory': term == null
              ? []
              : (state['searchHistory'] as List? ?? [])
                    .where((v) => v != term)
                    .toList(),
        },
      );
      if (mounted) setState(() {});
    } catch (error) {
      if (mounted) setState(() => _error = error);
    }
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final history =
        widget.registry.store
                .find(widget.instanceId)
                .navigation['searchHistory']
            as List? ??
        [];
    final showTray =
        _focus.hasFocus &&
        (_error != null ||
            _suggestions.isNotEmpty ||
            widget.description.capabilities.supports('trendingTags') ||
            (widget.description.capabilities.supports('relatedTags') &&
                widget.controller.text.trim().isNotEmpty) ||
            (widget.controller.text.trim().isNotEmpty &&
                widget.description.searchHints.isNotEmpty) ||
            (widget.controller.text.isEmpty && history.isNotEmpty));
    if (!widget.showInputBar && !showTray) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: EdgeInsets.fromLTRB(
        12,
        widget.showInputBar ? 8 : 0,
        12,
        showTray || widget.showInputBar ? 6 : 0,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.showInputBar)
            WowSearchBar(
              hintText: ht('hSearchLinkId466'),
              controller: widget.controller,
              focusNode: _focus,
              showSubmitButton: true,
              onSubmitted: _submit,
            ),
          if (showTray)
            WowSurfaceCard(
              margin: const EdgeInsets.only(top: WowDesignTokens.space8),
              padding: const EdgeInsets.all(WowDesignTokens.space8),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight:
                      (MediaQuery.sizeOf(context).height -
                              MediaQuery.viewInsetsOf(context).bottom -
                              290)
                          .clamp(48, 220),
                ),
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (_error != null)
                        Padding(
                          padding: const EdgeInsets.all(8),
                          child: Text(
                            ht('hSearchSuggestionsUnavailable469', [
                              sourceError(_error!),
                            ]),
                          ),
                        ),
                      for (final tag in _suggestions)
                        ListTile(
                          dense: true,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 4,
                          ),
                          title: Text('${tag['name']}'),
                          subtitle: Text(
                            [
                              tag['translatedName'],
                              sourceTagCategory(
                                widget.registry,
                                widget.instanceId,
                                tag,
                              ),
                              tag['count'],
                              if (tag['alias'] != null)
                                ht('hAlias71', [tag['alias']]),
                            ].where((v) => v != null).join(' · '),
                          ),
                          onTap: () =>
                              _insert('${tag['value'] ?? tag['name']}'),
                        ),
                      if (widget.description.capabilities.supports(
                            'trendingTags',
                          ) ||
                          (widget.description.capabilities.supports(
                                'relatedTags',
                              ) &&
                              widget.controller.text.trim().isNotEmpty))
                        Wrap(
                          spacing: 6,
                          children: [
                            if (widget.description.capabilities.supports(
                              'trendingTags',
                            ))
                              TextButton.icon(
                                icon: const Icon(
                                  Icons.local_fire_department_outlined,
                                  size: 18,
                                ),
                                onPressed: _trending,
                                label: Text(ht('hPopularTags417')),
                              ),
                            if (widget.description.capabilities.supports(
                                  'relatedTags',
                                ) &&
                                widget.controller.text.trim().isNotEmpty)
                              TextButton.icon(
                                icon: const Icon(Icons.tag_rounded, size: 18),
                                onPressed: () async {
                                  _timer?.cancel();
                                  _request?.cancel();
                                  final token = _request = PluginCancellation();
                                  final generation = ++_generation;
                                  try {
                                    final result = await widget.registry.call(
                                      widget.instanceId,
                                      'relatedTags',
                                      {'query': widget.controller.text.trim()},
                                      cancellation: token,
                                    );
                                    if (mounted && generation == _generation) {
                                      setState(() {
                                        _suggestions = jsonMaps(
                                          result['tags'],
                                        ).take(20).toList();
                                        _error = null;
                                      });
                                    }
                                  } catch (error) {
                                    if (mounted && generation == _generation) {
                                      setState(() => _error = error);
                                    }
                                  }
                                },
                                label: Text(ht('hRelatedTags544')),
                              ),
                          ],
                        ),
                      if (widget.controller.text.trim().isNotEmpty &&
                          widget.description.searchHints.isNotEmpty)
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (final hint in widget.description.searchHints)
                              ActionChip(
                                label: Text('${hint['label']}'),
                                onPressed: () => widget.controller.text =
                                    '${widget.controller.text.trim()} ${hint['suffix']}',
                              ),
                          ],
                        ),
                      if (widget.controller.text.isEmpty && history.isNotEmpty)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              for (final term in history)
                                InputChip(
                                  label: Text('$term'),
                                  deleteButtonTooltipMessage: ht(
                                    'hDeleteSearchTerm425',
                                    [term],
                                  ),
                                  onPressed: () => _submit('$term'),
                                  onDeleted: () => _removeHistory('$term'),
                                ),
                              ActionChip(
                                label: Text(ht('hClearSearchHistory384')),
                                onPressed: () => _removeHistory(null),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
