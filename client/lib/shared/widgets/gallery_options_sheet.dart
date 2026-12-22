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
    super.key,
  });

  final GalleryOptionsBuilder? filterBuilder;
  final GalleryOptionsBuilder? sortBuilder;
  final GalleryOptionsBuilder? displayBuilder;
  final bool active;
  final int initialTab;

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    if (filterBuilder == null &&
        sortBuilder == null &&
        displayBuilder == null) {
      return const SizedBox.shrink();
    }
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
    final sections = [
      if (options.filterBuilder case final builder?) (0, 'rFilter404', builder),
      if (options.sortBuilder case final builder?) (1, 'rSort333', builder),
      if (options.displayBuilder case final builder?)
        (2, 'rDisplay566', builder),
    ];
    final initial = sections.indexWhere((s) => s.$1 == options.initialTab);
    return DefaultTabController(
      length: sections.length,
      initialIndex: initial < 0 ? 0 : initial,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .78,
        ),
        child: WowFormSheet(
          title: ht('rBrowsingOptions284'),
          closeTooltip: ht('rCloseBrowsingOptions206'),
          body: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (sections.length > 1)
                TabBar(
                  tabs: [
                    for (final section in sections) Tab(text: ht(section.$2)),
                  ],
                ),
              Flexible(
                child: Builder(
                  builder: (context) {
                    final controller = DefaultTabController.of(context);
                    return ListenableBuilder(
                      listenable: controller,
                      builder: (context, _) {
                        final current = sections[controller.index];
                        return GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onHorizontalDragEnd: sections.length == 1
                              ? null
                              : (details) {
                                  final speed = details.primaryVelocity ?? 0;
                                  if (speed.abs() < 100) return;
                                  final next =
                                      controller.index + (speed < 0 ? 1 : -1);
                                  if (next >= 0 && next < sections.length) {
                                    controller.animateTo(next);
                                  }
                                },
                          child: SingleChildScrollView(
                            key: PageStorageKey(('browse', current.$1)),
                            padding: EdgeInsets.fromLTRB(
                              12,
                              12,
                              12,
                              16 + MediaQuery.paddingOf(context).bottom,
                            ),
                            child: current.$3(context, _refresh),
                          ),
                        );
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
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
