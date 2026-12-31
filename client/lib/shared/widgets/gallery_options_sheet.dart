import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import 'package:flutter/material.dart';
import 'wow_containers.dart';
import 'wow_hierarchy_rails.dart';

typedef GalleryOptionsBuilder =
    Widget Function(BuildContext context, VoidCallback refresh);

/// Declarative descriptor for a single tab/section in [GalleryOptionsButton].
class GalleryOptionsSectionSpec {
  const GalleryOptionsSectionSpec({
    required this.id,
    required this.label,
    required this.builder,
    this.icon,
    this.badgeCount = 0,
  });

  final String id;
  final String label;
  final IconData? icon;
  final int badgeCount;
  final GalleryOptionsBuilder builder;
}

/// Declarative specification driving which tabs appear in the browsing options
/// sheet. Sections that do not apply (e.g. Sort when undeclared, or Filter when
/// no fields exist) are simply omitted from [sections].
class GalleryOptionsSpec {
  const GalleryOptionsSpec({
    required this.sections,
    this.active = false,
    this.initialSectionId,
  });

  final List<GalleryOptionsSectionSpec> sections;
  final bool active;
  final String? initialSectionId;
}

/// Distinct card container for grouping Filter, Sort, and Display sections
/// inside bottom sheets so boundaries stand out clearly instead of relying on
/// plain text headings.
class WowOptionSectionCard extends StatelessWidget {
  const WowOptionSectionCard({
    required this.title,
    required this.child,
    this.icon,
    this.subtitle,
    this.badge,
    this.action,
    this.padding = const EdgeInsets.only(bottom: 4),
    super.key,
  });

  final String title;
  final IconData? icon;
  final String? subtitle;
  final String? badge;
  final Widget? action;
  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final tokens = WowDesignTokens.of(context);
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: tokens.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(WowDesignTokens.cardRadius),
          side: BorderSide(
            color: tokens.border.withValues(alpha: dark ? 0.65 : 0.55),
            width: 0.6,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
              color: tokens.subtle.withValues(alpha: dark ? 0.55 : 0.72),
              child: Row(
                children: [
                  if (icon != null) ...[
                    Container(
                      width: 26,
                      height: 26,
                      decoration: BoxDecoration(
                        color: scheme.primary.withValues(
                          alpha: dark ? 0.18 : 0.12,
                        ),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(icon, size: 15, color: scheme.primary),
                    ),
                    const SizedBox(width: 9),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.titleSmall
                                    ?.copyWith(
                                      fontWeight: FontWeight.w700,
                                      color: tokens.text,
                                    ),
                              ),
                            ),
                            if (badge != null && badge!.isNotEmpty) ...[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 1.5,
                                ),
                                decoration: BoxDecoration(
                                  color: scheme.primary.withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(
                                    WowDesignTokens.pillRadius,
                                  ),
                                ),
                                child: Text(
                                  badge!,
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    color: scheme.primary,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        if (subtitle != null && subtitle!.isNotEmpty) ...[
                          const SizedBox(height: 1),
                          Text(
                            subtitle!,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(color: tokens.muted, fontSize: 11.5),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (action != null) action!,
                ],
              ),
            ),
            Divider(
              height: 0.6,
              thickness: 0.6,
              color: tokens.border.withValues(alpha: 0.55),
            ),
            Padding(padding: padding, child: child),
          ],
        ),
      ),
    );
  }
}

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
  }) : spec = null;

  const GalleryOptionsButton.declarative({
    required GalleryOptionsSpec this.spec,
    super.key,
  }) : filterBuilder = null,
       sortBuilder = null,
       displayBuilder = null,
       active = false,
       initialTab = 0;

  final GalleryOptionsBuilder? filterBuilder;
  final GalleryOptionsBuilder? sortBuilder;
  final GalleryOptionsBuilder? displayBuilder;
  final bool active;
  final int initialTab;
  final GalleryOptionsSpec? spec;

  List<GalleryOptionsSectionSpec> _resolvedSections() {
    if (spec != null) return spec!.sections;
    return [
      if (filterBuilder case final builder?)
        GalleryOptionsSectionSpec(
          id: 'filter',
          label: ht('rFilter404'),
          icon: Icons.filter_alt_outlined,
          builder: builder,
        ),
      if (sortBuilder case final builder?)
        GalleryOptionsSectionSpec(
          id: 'sort',
          label: ht('rSort333'),
          icon: Icons.swap_vert_rounded,
          builder: builder,
        ),
      if (displayBuilder case final builder?)
        GalleryOptionsSectionSpec(
          id: 'display',
          label: ht('rDisplay566'),
          icon: Icons.palette_outlined,
          builder: builder,
        ),
    ];
  }

  bool get _isActive => spec?.active ?? active;

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final sections = _resolvedSections();
    if (sections.isEmpty) {
      return const SizedBox.shrink();
    }
    return IconButton(
      tooltip: ht('rBrowsingOptions284'),
      color: _isActive ? Theme.of(context).colorScheme.primary : null,
      icon: Badge(isLabelVisible: _isActive, child: const Icon(Icons.tune)),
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
    final tokens = WowDesignTokens.of(context);
    final sections = options._resolvedSections();
    final initialId =
        options.spec?.initialSectionId ??
        switch (options.initialTab) {
          0 => 'filter',
          1 => 'sort',
          2 => 'display',
          _ => null,
        };
    final initial = sections.indexWhere((s) => s.id == initialId);
    final closeButton = IconButton(
      tooltip: ht('rCloseBrowsingOptions206'),
      visualDensity: VisualDensity.compact,
      icon: const Icon(Icons.close_rounded, size: 20),
      onPressed: () => Navigator.of(context).maybePop(),
    );
    return DefaultTabController(
      length: sections.length,
      initialIndex: initial < 0 ? 0 : initial,
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .82,
          ),
          child: Builder(
            builder: (context) {
              final controller = DefaultTabController.of(context);
              final content = Flexible(
                child: ColoredBox(
                  color: tokens.canvas,
                  child: ListenableBuilder(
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
                          key: PageStorageKey(('browse', current.id)),
                          padding: EdgeInsets.fromLTRB(
                            12,
                            12,
                            sections.length == 1 ? 48 : 12,
                            16 + MediaQuery.paddingOf(context).bottom,
                          ),
                          child: current.builder(context, _refresh),
                        ),
                      );
                    },
                  ),
                ),
              );
              if (sections.length <= 1) {
                return Stack(
                  children: [
                    Column(mainAxisSize: MainAxisSize.min, children: [content]),
                    Positioned(top: 4, right: 4, child: closeButton),
                  ],
                );
              }
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: double.infinity,
                    decoration: BoxDecoration(
                      color: tokens.surface,
                      border: Border(
                        bottom: BorderSide(
                          color: tokens.border.withValues(alpha: 0.55),
                          width: 0.5,
                        ),
                      ),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: buildWowDetailTabBar(
                            context,
                            tabs: [
                              for (final section in sections)
                                Tab(
                                  height: 44,
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (section.icon != null) ...[
                                        Icon(section.icon, size: 16),
                                        const SizedBox(width: 5),
                                      ],
                                      Text(section.label),
                                      if (section.badgeCount > 0) ...[
                                        const SizedBox(width: 5),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 5,
                                            vertical: 1,
                                          ),
                                          decoration: BoxDecoration(
                                            color: Theme.of(context)
                                                .colorScheme
                                                .primary
                                                .withValues(alpha: 0.16),
                                            borderRadius: BorderRadius.circular(
                                              WowDesignTokens.pillRadius,
                                            ),
                                          ),
                                          child: Text(
                                            '${section.badgeCount}',
                                            style: TextStyle(
                                              fontSize: 10,
                                              fontWeight: FontWeight.w700,
                                              color: Theme.of(
                                                context,
                                              ).colorScheme.primary,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.only(right: 4),
                          child: closeButton,
                        ),
                      ],
                    ),
                  ),
                  content,
                ],
              );
            },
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
