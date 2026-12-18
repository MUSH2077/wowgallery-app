import 'package:flutter/material.dart';
import '../../core/local_snapshot.dart';
import 'source_widgets.dart';

mixin LocalSnapshotLifecycle<T extends StatefulWidget> on State<T> {
  List<LocalSnapshot> get localSnapshots;
  AppLifecycleListener? _lifecycle;
  bool get snapshotPageActive =>
      ModalRoute.isCurrentOf(context) != false &&
      (WidgetsBinding.instance.lifecycleState == null ||
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed);
  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onStateChange: (_) => _activityChanged());
  }

  void _activityChanged() {
    if (!mounted) return;
    for (final snapshot in localSnapshots) {
      if (!snapshotPageActive) {
        snapshot.cancel();
      } else if (snapshot.needsRefresh) {
        snapshot.refresh();
      }
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _activityChanged();
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    for (final snapshot in localSnapshots) {
      snapshot.dispose();
    }
    super.dispose();
  }
}

class LocalSnapshotView<T> extends StatelessWidget {
  const LocalSnapshotView({
    super.key,
    required this.snapshot,
    required this.builder,
    this.expand = true,
  });
  final LocalSnapshot<T> snapshot;
  final Widget Function(BuildContext, T) builder;
  final bool expand;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: snapshot,
    builder: (context, _) {
      final data = snapshot.data;
      return Column(
        children: [
          if (snapshot.loading && (data != null || !expand))
            const LinearProgressIndicator(),
          if (snapshot.loading && data == null && expand)
            const Expanded(child: Center(child: CircularProgressIndicator())),
          if (snapshot.error case final error?)
            SourceFailure(error, retry: snapshot.refresh),
          if (data != null)
            if (expand)
              Expanded(child: builder(context, data))
            else
              builder(context, data),
          if (data == null && !snapshot.loading && snapshot.error == null)
            const SizedBox.shrink(),
        ],
      );
    },
  );
}
