import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/host_strings.dart';
import '../../library/library_providers.dart';
import '../../plugins/source_registry.dart';
import '../../plugins/plugin_updates.dart';
import '../../shared/widgets/wow_components.dart';
import 'mixed_browse_schemes.dart';
import 'creator_messages.dart';
import 'source_widgets.dart';

class HostHome extends ConsumerWidget {
  const HostHome({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    HostStrings.bind(context);
    final registry = ref.watch(sourceRegistryProvider);
    final library = ref.watch(creatorLibraryProvider);
    ref.watch(pluginUpdatesProvider);
    return SourceScaffold(
      title: ht('hMixedImages255'),
      titleWidget: WowPillSearchTrigger(
        hintText: ht('hSearchLibraryWorksCreatorsTagsOrIds474'),
        heroTag: kGlobalSearchHeroTag,
        onTap: () => context.push('/search'),
        onImageSearch: () => context.push('/image-search'),
      ),
      actions: const [CreatorInboxButton()],
      body: registry.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => SourceFailure(
          error,
          retry: () => ref.invalidate(sourceRegistryProvider),
        ),
        data: (registry) => library.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (error, _) => SourceFailure(
            error,
            retry: () => ref.invalidate(creatorLibraryProvider),
          ),
          data: (library) =>
              MixedBrowseSchemes(registry, library, key: ObjectKey(registry)),
        ),
      ),
    );
  }
}
