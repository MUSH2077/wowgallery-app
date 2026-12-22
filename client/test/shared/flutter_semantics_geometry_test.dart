import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('covered route updates retain modal and restored page semantics', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    try {
      final outer = ValueNotifier('outer');
      final middle = ValueNotifier('middle');
      final inner = ValueNotifier('inner');
      final offset = ValueNotifier(0.0);
      final blocked = ValueNotifier(false);
      addTearDown(blocked.dispose);
      addTearDown(outer.dispose);
      addTearDown(middle.dispose);
      addTearDown(inner.dispose);
      addTearDown(offset.dispose);
      // Geometry topology from flutter/flutter#195316. Keep semantics enabled
      // and verify updated labels are restored after the modal barrier leaves.
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: ValueListenableBuilder<bool>(
            valueListenable: blocked,
            builder: (_, covered, page) => Stack(
              children: [
                page!,
                if (covered)
                  BlockSemantics(
                    child: Semantics(
                      label: 'tag actions',
                      child: const SizedBox.expand(),
                    ),
                  ),
              ],
            ),
            child: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 200,
                height: 200,
                child: ValueListenableBuilder<String>(
                  valueListenable: outer,
                  builder: (_, label, child) => Semantics(
                    container: true,
                    explicitChildNodes: true,
                    label: label,
                    child: child,
                  ),
                  child: ValueListenableBuilder<double>(
                    valueListenable: offset,
                    builder: (_, value, child) => Transform.translate(
                      offset: Offset(value, 0),
                      child: child,
                    ),
                    child: Align(
                      alignment: Alignment.topLeft,
                      child: ValueListenableBuilder<String>(
                        valueListenable: middle,
                        builder: (_, label, child) =>
                            Semantics(label: label, child: child),
                        child: ValueListenableBuilder<String>(
                          valueListenable: inner,
                          builder: (_, label, _) => Semantics(
                            container: true,
                            label: label,
                            child: const SizedBox.shrink(),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      expect(find.semantics.byLabel('outer'), findsOneWidget);
      blocked.value = true;
      await tester.pump();
      offset.value = 1;
      middle.value = 'middle updated';
      await tester.pump();
      outer.value = 'outer updated';
      offset.value = 2;
      inner.value = 'inner updated';
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.semantics.byLabel('tag actions'), findsOneWidget);
      expect(find.semantics.byLabel('outer updated'), findsNothing);
      blocked.value = false;
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.semantics.byLabel('outer updated'), findsOneWidget);
      // The zero-size inner branch retains its updated render semantics but
      // deliberately does not contribute a visible platform node.
      expect(find.bySemanticsLabel('middle updated'), findsOneWidget);
      expect(find.semantics.byLabel('tag actions'), findsNothing);
    } finally {
      semantics.dispose();
    }
  });
}
