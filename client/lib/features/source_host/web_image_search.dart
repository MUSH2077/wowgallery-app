import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/host_strings.dart';
import '../../plugins/web_image_search_preferences.dart';
import '../../plugins/source_downloads.dart';
import '../../plugins/source_registry.dart';
import '../image_search/image_search_catalog.dart';
import 'source_widgets.dart';

Future<void> showWebImageSearch(
  BuildContext context, {
  required SharedPreferences preferences,
  required int page,
  required Future<DownloadEnqueueResult> Function(bool)? saveCurrentImage,
  SourceRegistry? registry,
}) async {
  final destinations = registry == null
      ? null
      : imageSearchWebsites(await imageSearchPackages(registry));
  if (!context.mounted) return;
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => FractionallySizedBox(
      heightFactor: .85,
      child: WebImageSearchSheet(
        preferences: preferences,
        page: page,
        saveCurrentImage: saveCurrentImage,
        destinations: destinations,
      ),
    ),
  );
}

class WebImageSearchSheet extends StatefulWidget {
  const WebImageSearchSheet({
    required this.preferences,
    this.page,
    this.saveCurrentImage,
    this.destinations,
    this.openExternal,
    super.key,
  });
  final SharedPreferences preferences;
  final int? page;
  final Future<DownloadEnqueueResult> Function(bool)? saveCurrentImage;
  final List<WebImageSearchDestination>? destinations;
  final Future<bool> Function(Uri)? openExternal;
  @override
  State<WebImageSearchSheet> createState() => _WebImageSearchSheetState();
}

class _WebImageSearchSheetState extends State<WebImageSearchSheet> {
  late final _choices = WebImageSearchPreferences(
    widget.preferences,
    sites: widget.destinations,
  );
  String? _status;
  String? _statusAnchor;
  bool _busy = false, _manage = false;
  bool _unavailableSavedFile = false;
  @override
  void dispose() {
    _choices.dispose();
    super.dispose();
  }

  Future<void> _perform(
    Future<void> Function() action, {
    String? anchor,
  }) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _status = null;
      _statusAnchor = anchor;
    });
    try {
      await action();
    } catch (error) {
      if (mounted) setState(() => _status = sourceError(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _open(WebImageSearchDestination site) => _perform(() async {
    try {
      // Deliberately pass only a constant official URL. The browser receives no
      // media URL, file, source identity, credential or automatic upload.
      final opened =
          await (widget.openExternal?.call(site.uri) ??
              launchUrl(site.uri, mode: LaunchMode.externalApplication));
      if (mounted) {
        setState(
          () => _status = ht(
            opened ? 'hWebSearchOpened' : 'hWebSearchBrowserUnavailable',
          ),
        );
      }
    } catch (_) {
      if (mounted) setState(() => _status = ht('hWebSearchBrowserUnavailable'));
    }
  }, anchor: site.id);

  Future<void> _save({bool resaveUnavailable = false}) => _perform(() async {
    final result = await widget.saveCurrentImage!(resaveUnavailable);
    if (mounted) {
      setState(() {
        _unavailableSavedFile = result.unavailable > 0;
        _status = ht('hDownloadEnqueueCounts', [
          result.added,
          result.queued,
          result.saved,
          result.unavailable,
        ]);
      });
    }
  }, anchor: 'save');

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    return AnimatedBuilder(
      animation: _choices,
      builder: (context, _) => ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          ListTile(
            title: Text(ht('hWebSearchTitle')),
            subtitle: widget.page == null
                ? null
                : Text(ht('hWebSearchCurrentPage', [widget.page])),
            trailing: IconButton(
              tooltip: ht(
                _manage ? 'hWebSearchDoneManaging' : 'hWebSearchManage',
              ),
              icon: Icon(_manage ? Icons.check : Icons.tune),
              onPressed: _busy
                  ? null
                  : () => setState(() => _manage = !_manage),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Text(ht('hWebSearchManualOnly')),
          ),
          if (_status != null && _statusAnchor == null)
            Padding(padding: const EdgeInsets.all(16), child: Text(_status!)),
          for (final site in _choices.sites)
            if (_manage)
              Column(
                children: [
                  SwitchListTile(
                    title: Text(site.label),
                    value: _choices.enabled(site.id),
                    onChanged: _busy
                        ? null
                        : (value) => _perform(
                            () => _choices.setEnabled(site.id, value),
                          ),
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      IconButton(
                        tooltip: ht('hWebSearchMoveUp', [site.label]),
                        icon: const Icon(Icons.arrow_upward),
                        onPressed: _busy || _choices.order.first == site.id
                            ? null
                            : () => _perform(() => _choices.move(site.id, -1)),
                      ),
                      IconButton(
                        tooltip: ht('hWebSearchMoveDown', [site.label]),
                        icon: const Icon(Icons.arrow_downward),
                        onPressed: _busy || _choices.order.last == site.id
                            ? null
                            : () => _perform(() => _choices.move(site.id, 1)),
                      ),
                    ],
                  ),
                ],
              )
            else if (_choices.enabled(site.id))
              ListTile(
                key: ValueKey('web-search-${site.id}'),
                leading: const Icon(Icons.open_in_browser),
                title: Text(site.label),
                subtitle: Text(
                  _statusAnchor == site.id && _status != null
                      ? _status!
                      : ht('hWebSearchOpenAndChoose'),
                ),
                enabled: !_busy,
                onTap: () => _open(site),
              ),
          if (!_manage &&
              !_choices.sites.any((site) => _choices.enabled(site.id)))
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(ht('hWebSearchAllHidden')),
            ),
          if (widget.saveCurrentImage != null) const Divider(),
          if (widget.saveCurrentImage != null)
            ListTile(
              key: const ValueKey('web-search-save-current'),
              leading: const Icon(Icons.save_alt),
              title: Text(ht('hWebSearchSaveCurrent')),
              subtitle: Text(
                _statusAnchor == 'save' && _status != null
                    ? _status!
                    : ht('hWebSearchSaveExplanation'),
              ),
              enabled: !_busy,
              onTap: _save,
            ),
          if (_unavailableSavedFile)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextButton(
                onPressed: _busy ? null : () => _save(resaveUnavailable: true),
                child: Text(ht('hDownloadResaveUnchecked')),
              ),
            ),
          if (_busy) const LinearProgressIndicator(),
        ],
      ),
    );
  }
}
