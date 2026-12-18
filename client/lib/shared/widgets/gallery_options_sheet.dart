import '../../core/host_strings.dart';
import 'package:flutter/material.dart';
import 'wow_containers.dart';

typedef GalleryOptionsBuilder =
    Widget Function(BuildContext context, VoidCallback refresh);

/// One entry point for page-specific filters, ordering and presentation.
/// Call [refresh] after changing page-local state; provider widgets can watch
/// their own state directly inside the sheet.
class GalleryOptionsButton extends StatelessWidget {
  const GalleryOptionsButton({
    this.filterBuilder,
    this.sortBuilder,
    this.displayBuilder,
    this.active = false,
    this.initialTab = 0,
    this.filterHint = '当前页面没有额外筛选条件。',
    this.sortHint = '按来源提供的顺序显示。',
    this.displayHint = '当前页面使用固定显示方式。',
    super.key,
  });

  final GalleryOptionsBuilder? filterBuilder;
  final GalleryOptionsBuilder? sortBuilder;
  final GalleryOptionsBuilder? displayBuilder;
  final bool active;
  final int initialTab;
  final String filterHint;
  final String sortHint;
  final String displayHint;

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    return IconButton(
      tooltip: ht('rBrowsingOptions284'),
      color: active ? Theme.of(context).colorScheme.primary : null,
      icon: Badge(isLabelVisible: active, child: const Icon(Icons.tune)),
      onPressed: () => showWowFormSheet<void>(
        context: context,
        builder: (_) => _GalleryOptionsSheet(options: this),
      ),
    );
  }
}

class _GalleryOptionsSheet extends StatefulWidget {
  const _GalleryOptionsSheet({required this.options});
  final GalleryOptionsButton options;

  @override
  State<_GalleryOptionsSheet> createState() => _GalleryOptionsSheetState();
}

class _GalleryOptionsSheetState extends State<_GalleryOptionsSheet> {
  void _refresh() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final options = widget.options;
    return DefaultTabController(
      length: 3,
      initialIndex: options.initialTab,
      child: WowFormSheet(
        title: ht('rBrowsingOptions284'),
        closeTooltip: ht('rCloseBrowsingOptions206'),
        maxHeightFraction: 0.68,
        body: Column(
          children: [
            TabBar(
              tabs: [
                Tab(text: ht('rFilter404')),
                Tab(text: ht('rSort333')),
                Tab(text: ht('rDisplay566')),
              ],
            ),
            Expanded(
              child: TabBarView(
                children: [
                  _page(options.filterBuilder, options.filterHint),
                  _page(options.sortBuilder, options.sortHint),
                  _page(options.displayBuilder, options.displayHint),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _page(GalleryOptionsBuilder? builder, String hint) =>
      SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          12,
          16,
          12,
          20 + MediaQuery.paddingOf(context).bottom,
        ),
        child:
            builder?.call(context, _refresh) ??
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text(hostLabel(hint)),
            ),
      );
}

class GalleryOptionChoice<T> extends StatelessWidget {
  const GalleryOptionChoice({
    required this.title,
    required this.value,
    required this.options,
    required this.onChanged,
    super.key,
  });

  final String title;
  final T value;
  final Map<T, String> options;
  final ValueChanged<T>? onChanged;

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Text(title, style: Theme.of(context).textTheme.titleSmall),
        ),
        for (final entry in options.entries)
          ListTile(
            title: Text(entry.value),
            selected: entry.key == value,
            enabled: onChanged != null,
            leading: Icon(
              entry.key == value
                  ? Icons.radio_button_checked
                  : Icons.radio_button_unchecked,
            ),
            onTap: onChanged == null ? null : () => onChanged!(entry.key),
          ),
      ],
    );
  }
}
