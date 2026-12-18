import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../plugins/host_search_store.dart';
import '../../plugins/saved_search.dart';
import '../../shared/widgets/host_action_theme.dart';
import '../../shared/widgets/wow_components.dart';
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
  @override
  Widget build(BuildContext context) => AnnotatedRegion<SystemUiOverlayStyle>(
    value: wowSystemOverlayStyle(context),
    child: Scaffold(
      appBar: AppBar(title: Text(ht('hSavedSearchLibrary'))),
      body: ListenableBuilder(
        listenable: store,
        builder: (context, _) => ListView(
          padding: wowScrollPadding(context, const EdgeInsets.all(12)),
          children: [
            if (store.schemes.isEmpty)
              WowEmptyState(
                icon: Icons.bookmarks_outlined,
                title: ht('hSavedSearchEmpty'),
              ),
            for (final scheme in store.schemes)
              WowSurfaceCard(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                      title: Text(scheme.name),
                      subtitle: Text(scheme.query),
                    ),
                    Wrap(
                      children: [
                        IconButton(
                          tooltip: ht('hSavedSearchRun'),
                          icon: const HostActionIcon(
                            null,
                            Icons.play_arrow_outlined,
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
                          icon: const HostActionIcon(null, Icons.copy_outlined),
                          onPressed: () => edit(scheme, true),
                        ),
                        IconButton(
                          tooltip: ht('hDelete420'),
                          icon: const HostActionIcon(
                            null,
                            Icons.delete_outline,
                          ),
                          onPressed: () => remove(scheme),
                        ),
                      ],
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
