import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/design_tokens.dart';
import '../../plugins/source_registry.dart';
import 'primary_navigation_view.dart';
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

class _SourceLocalScreenState extends ConsumerState<SourceLocalScreen>
    with TickerProviderStateMixin {
  int _index = 0;
  final Set<int> _opened = {0};
  TabController? _tabs;
  bool _reduced = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduced = MediaQuery.disableAnimationsOf(context);
    if (_tabs == null || reduced != _reduced) {
      _reduced = reduced;
      final previous = _tabs;
      _tabs = TabController(
        length: 4,
        initialIndex: _index,
        animationDuration: _reduced
            ? Duration.zero
            : WowDesignTokens.fastMotion,
        vsync: this,
      );
      if (previous != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) => previous.dispose());
      }
    }
  }

  void _selectTab(int value) {
    if (value < 0 || value >= 4 || value == _index) return;
    setState(() {
      _opened.add(value);
      _index = value;
    });
    _tabs?.animateTo(value);
  }

  @override
  void dispose() {
    _tabs?.dispose();
    super.dispose();
  }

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
          onSelected: _selectTab,
          child: PrimaryNavigationViewport(
            controller: _tabs!,
            physics: const NeverScrollableScrollPhysics(),
            children: [
              for (var i = 0; i < 4; i++)
                if (!_opened.contains(i))
                  SizedBox.expand(key: ValueKey('local-pane:$i'))
                else
                  TickerMode(
                    key: ValueKey('local-pane:$i'),
                    enabled: i == _index,
                    child: ExcludeSemantics(
                      excluding: i != _index,
                      child: ExcludeFocus(
                        excluding: i != _index,
                        child: IgnorePointer(
                          ignoring: i != _index,
                          child: HeroMode(
                            enabled: i == _index,
                            child: switch (i) {
                              0 => const LocalFavoritesScreen(),
                              1 => const CreatorLibraryScreen(),
                              2 => const SourceDownloadScreen(),
                              _ => GalleryLibrary(registry, widget.instanceId),
                            },
                          ),
                        ),
                      ),
                    ),
                  ),
            ],
          ),
        ),
      );
}
