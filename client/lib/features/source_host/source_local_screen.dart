import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../plugins/source_registry.dart';
import 'source_widgets.dart';
import 'source_local_scope.dart';
import 'local_favorites_screen.dart';
import 'creator_library_screen.dart';
import 'source_download_screen.dart';
import 'gallery_library.dart';

class SourceLocalScreen extends ConsumerStatefulWidget {
  const SourceLocalScreen(this.instanceId, {super.key});
  final String instanceId;
  @override
  ConsumerState<SourceLocalScreen> createState() => _SourceLocalScreenState();
}

class _SourceLocalScreenState extends ConsumerState<SourceLocalScreen> {
  int _index = 0;
  final Set<int> _opened = {0};
  @override
  Widget build(BuildContext context) => ref
      .watch(sourceRegistryProvider)
      .when(
        loading: () =>
            const Scaffold(body: Center(child: CircularProgressIndicator())),
        error: (error, _) => Scaffold(body: SourceFailure(error)),
        data: (registry) => SourceLocalScope(
          instanceId: widget.instanceId,
          index: _index,
          onSelected: (value) => setState(() {
            _opened.add(value);
            _index = value;
          }),
          child: IndexedStack(
            index: _index,
            children: [
              for (var i = 0; i < 4; i++)
                !_opened.contains(i)
                    ? const SizedBox.shrink()
                    : switch (i) {
                        0 => const LocalFavoritesScreen(),
                        1 => const CreatorLibraryScreen(),
                        2 => const SourceDownloadScreen(),
                        _ => GalleryLibrary(registry, widget.instanceId),
                      },
            ],
          ),
        ),
      );
}
