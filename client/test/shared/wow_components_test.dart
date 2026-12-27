import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/core/theme.dart';
import '../support/isolated/shared/models/creator_library_presence.dart';
import 'package:wowgallery/shared/widgets/wow_components.dart';

void main() {
  testWidgets(
    'work card keeps actions accessible without crowding the footer',
    (tester) async {
      var opened = false;
      var menuOpened = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildLightTheme(),
          home: Scaffold(
            body: SizedBox(
              width: 180,
              height: 260,
              child: GalleryWorkCard(
                media: const ColoredBox(color: Colors.blue),
                title: 'Blue work',
                subtitle: 'Creator',
                onTap: () => opened = true,
                statuses: const [WowStatusBadge(label: '已映射')],
                onLongPress: () => menuOpened = true,
              ),
            ),
          ),
        ),
      );

      expect(find.text('Blue work'), findsOneWidget);
      expect(find.text('Creator'), findsOneWidget);
      expect(find.text('已映射'), findsOneWidget);

      await tester.tap(find.text('Blue work'));
      expect(opened, isTrue);

      expect(find.byIcon(Icons.more_horiz), findsNothing);
      await tester.longPress(find.text('Blue work'));
      expect(menuOpened, isTrue);
    },
  );

  testWidgets('status badge exposes a textual semantic label', (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      MaterialApp(
        theme: buildDarkTheme(),
        home: const Scaffold(
          body: WowStatusBadge(
            label: '服务器已连接',
            color: Colors.green,
            icon: Icons.cloud_done,
          ),
        ),
      ),
    );

    expect(find.bySemanticsLabel(RegExp('服务器已连接')), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('creator chip is green and confirmed only when present', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      MaterialApp(
        theme: buildLightTheme(),
        home: const Scaffold(
          body: Column(
            children: [
              GalleryCreatorChip(
                label: 'Local creator',
                presence: CreatorLibraryPresence.present,
              ),
              GalleryCreatorChip(
                label: 'Remote creator',
                presence: CreatorLibraryPresence.absent,
              ),
            ],
          ),
        ),
      ),
    );

    expect(find.byIcon(Icons.check_circle_outline), findsOneWidget);
    expect(
      find.bySemanticsLabel(RegExp('Local creator.*已在我的图库')),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel(RegExp('Remote creator.*已在我的图库')),
      findsNothing,
    );
    semantics.dispose();
  });

  testWidgets('creator chip remains usable with 2x text in a narrow card', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildLightTheme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: const Scaffold(
          body: SizedBox(
            width: 160,
            child: GalleryCreatorChip(
              label: 'A creator with a very long display name',
              presence: CreatorLibraryPresence.present,
            ),
          ),
        ),
      ),
    );

    expect(find.byType(GalleryCreatorChip), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
