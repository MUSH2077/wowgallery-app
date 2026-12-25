import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../plugins/host_search_store.dart';
import '../../plugins/saved_search.dart';
import '../../shared/widgets/host_action_theme.dart';
import '../../shared/widgets/wow_components.dart';
import '../../shared/widgets/wow_containers.dart';
import '../../shared/widgets/wow_navigation_bar.dart';

class SavedSearchLibrary extends StatelessWidget {
  const SavedSearchLibrary({
    required this.store,
    required this.edit,
    required this.remove,
    super.key,
  });
  final HostSearchStore store;
  final Future<void> Function(SavedSearch, bool copy) edit;
  final Future<void> Function(SavedSearch) remove;

  Future<void> _moreActions(BuildContext context, SavedSearch scheme) async {
    final tokens = WowDesignTokens.of(context);
    await showWowActionSheet<void>(
      context: context,
      builder: (sheet) => WowActionSheet(
        title: scheme.name,
        sections: [
          WowActionSection(
            children: [
              ListTile(
                leading: const Icon(Icons.play_arrow_rounded),
                title: Text(ht('hSavedSearchRun')),
                onTap: () {
                  Navigator.pop(sheet);
                  Navigator.pop(context, scheme);
                },
              ),
              ListTile(
                leading: const Icon(Icons.edit_outlined),
                title: Text(ht('hSavedSearchEdit')),
                onTap: () {
                  Navigator.pop(sheet);
                  edit(scheme, false);
                },
              ),
              ListTile(
                leading: const Icon(Icons.copy_outlined),
                title: Text(ht('hSavedSearchCopy')),
                onTap: () {
                  Navigator.pop(sheet);
                  edit(scheme, true);
                },
              ),
            ],
          ),
          WowActionSection(
            destructive: true,
            children: [
              ListTile(
                leading: Icon(Icons.delete_outline, color: tokens.danger),
                title: Text(
                  ht('hDelete420'),
                  style: TextStyle(color: tokens.danger),
                ),
                onTap: () {
                  Navigator.pop(sheet);
                  remove(scheme);
                },
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final tokens = WowDesignTokens.of(context);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: wowSystemOverlayStyle(context),
      child: Scaffold(
        appBar: AppBar(title: Text(ht('hSavedSearchLibrary'))),
        body: ListenableBuilder(
          listenable: store,
          builder: (context, _) => ListView(
            padding: wowScrollPadding(
              context,
              const EdgeInsets.all(WowDesignTokens.space16),
            ),
            children: [
              if (store.schemes.isEmpty)
                WowEmptyState(
                  icon: Icons.bookmarks_outlined,
                  title: ht('hSavedSearchEmpty'),
                ),
              for (final scheme in store.schemes)
                WowSurfaceCard(
                  margin: const EdgeInsets.only(
                    bottom: WowDesignTokens.space12,
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: WowDesignTokens.space12,
                    vertical: WowDesignTokens.space8,
                  ),
                  onTap: () => Navigator.pop(context, scheme),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              scheme.name,
                              style: Theme.of(context).textTheme.titleSmall
                                  ?.copyWith(fontWeight: FontWeight.w600),
                            ),
                            if (scheme.query.trim().isNotEmpty) ...[
                              const SizedBox(height: WowDesignTokens.space2),
                              Text(
                                scheme.query,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(color: tokens.muted),
                              ),
                            ],
                            const SizedBox(height: WowDesignTokens.space8),
                            Wrap(
                              spacing: WowDesignTokens.space8,
                              runSpacing: WowDesignTokens.space4,
                              children: [
                                WowStatusBadge(
                                  label: scheme.object == 'creators'
                                      ? ht('hCreator695')
                                      : ht('hWork686'),
                                  color: tokens.accent,
                                ),
                                WowStatusBadge(
                                  label: '${scheme.sources.length}',
                                  icon: Icons.extension_outlined,
                                  color: tokens.muted,
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: ht('hSavedSearchRun'),
                        icon: const HostActionIcon(
                          null,
                          Icons.play_arrow_rounded,
                        ),
                        onPressed: () => Navigator.pop(context, scheme),
                      ),
                      IconButton(
                        tooltip: ht('hSavedSearchEdit'),
                        icon: const HostActionIcon(null, Icons.edit_outlined),
                        onPressed: () => edit(scheme, false),
                      ),
                      IconButton(
                        tooltip: ht('hSavedSearchCopy'),
                        icon: Icon(
                          Icons.more_horiz_rounded,
                          color: tokens.muted,
                        ),
                        onPressed: () => _moreActions(context, scheme),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
