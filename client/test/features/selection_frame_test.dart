import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/creator_selection_overlay.dart';
import 'package:wowgallery/features/source_host/work_selection_overlay.dart';
import 'package:wowgallery/shared/widgets/wow_card_selection_drag.dart';
import 'package:wowgallery/shared/widgets/gallery_card_view.dart';

void main() {
  for (final large in [false, true]) {
    testWidgets(
      'selection never moves artwork, titles or avatars large=$large',
      (tester) async {
        final works = WorkSelectionController();
        final people = CreatorSelectionController();
        addTearDown(works.dispose);
        addTearDown(people.dispose);
        final work = SourceWork.fromJson('site.one', {'id': '1'});
        final other = SourceWork.fromJson('site.two', {'id': '1'});
        const person = SelectableCreator(key: 'one', name: '林');
        await tester.pumpWidget(
          MaterialApp(
            theme: large ? ThemeData.dark() : ThemeData.light(),
            home: Scaffold(
              body: MediaQuery(
                data: MediaQueryData(
                  textScaler: TextScaler.linear(large ? 2 : 1),
                  disableAnimations: large,
                ),
                child: SizedBox(
                  width: 360,
                  child: Column(
                    children: [
                      WorkSelectionScope(
                        controller: works,
                        child: WorkSelectionCardWrapper(
                          work: work,
                          child: GalleryCardView(
                            settings: const {'layout': 'list'},
                            title: '作品',
                            pageCount: 1,
                            media: const ColoredBox(
                              key: ValueKey('cover'),
                              color: Colors.green,
                            ),
                            onTap: () => works.toggle(work),
                          ),
                        ),
                      ),
                      CreatorSelectionScope(
                        controller: people,
                        child: CreatorSelectionCardWrapper(
                          creator: person,
                          child: ListTile(
                            leading: const CircleAvatar(),
                            title: const Text('林'),
                            onTap: () => people.toggle(person),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        List<Rect> bounds() => [
          for (final f in [
            find.byKey(const ValueKey('cover')),
            find.text('作品'),
            find.byType(CircleAvatar),
            find.text('林'),
          ])
            tester.getRect(f),
        ];
        final original = bounds();
        works.toggle(other);
        await tester.pumpAndSettle();
        expect(works.isSelected(work.ref), isFalse);
        expect(
          tester
              .widget<WowSelectionMark>(find.byType(WowSelectionMark))
              .selected,
          isFalse,
        );
        await tester.tap(find.text('作品'));
        await tester.tap(find.text('林'));
        await tester.pump();
        expect(bounds(), original);
        await tester.pumpAndSettle();
        expect(bounds(), original);
        expect(find.byType(WowSelectionMark), findsNWidgets(2));
        for (final e in tester.widgetList<WowSelectionMark>(
          find.byType(WowSelectionMark),
        )) {
          expect(e.selected, isTrue);
        }
        works.clear();
        people.clear();
        await tester.pumpAndSettle();
        expect(bounds(), original);
        expect(find.byType(WowSelectionMark), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
