import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/core/local_snapshot.dart';
import 'package:wowgallery/features/source_host/local_snapshot_view.dart';

class SnapshotPage extends StatefulWidget {
  const SnapshotPage(this.snapshot, {super.key});
  final LocalSnapshot<String> snapshot;
  @override
  State<SnapshotPage> createState() => _SnapshotPageState();
}

class _SnapshotPageState extends State<SnapshotPage>
    with LocalSnapshotLifecycle<SnapshotPage> {
  @override
  List<LocalSnapshot> get localSnapshots => [widget.snapshot];
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => const Scaffold(body: Text('Covered')),
            ),
          ),
          child: const Text('Cover'),
        ),
      ],
    ),
    body: LocalSnapshotView(
      snapshot: widget.snapshot,
      builder: (_, data) => Text(data),
    ),
  );
}

void main() {
  testWidgets(
    'refresh retains content, covering cancels and unchanged return does not reread',
    (tester) async {
      var count = 0;
      Completer<String>? gate;
      final snapshot = LocalSnapshot<String>((token) async {
        count++;
        return gate?.future ?? Future.value('Existing content');
      });
      await tester.pumpWidget(MaterialApp(home: SnapshotPage(snapshot)));
      await tester.pumpAndSettle();
      expect(find.text('Existing content'), findsOneWidget);
      gate = Completer<String>();
      final refresh = snapshot.refresh();
      await tester.pump();
      expect(find.text('Existing content'), findsOneWidget);
      await tester.tap(find.text('Cover'));
      await tester.pumpAndSettle();
      expect(snapshot.loading, false);
      gate.complete('Stale result');
      await refresh;
      expect(snapshot.data, 'Existing content');
      gate = null;
      Navigator.of(tester.element(find.text('Covered'))).pop();
      await tester.pumpAndSettle();
      final afterResume = count;
      await tester.tap(find.text('Cover'));
      await tester.pumpAndSettle();
      Navigator.of(tester.element(find.text('Covered'))).pop();
      await tester.pumpAndSettle();
      expect(count, afterResume);
      expect(find.text('Existing content'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
