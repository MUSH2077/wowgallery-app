import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/features/source_host/creator_library_actions.dart';
import 'package:wowgallery/plugins/creator_library.dart';
import 'package:wowgallery/plugins/creator_library_service.dart';
import 'source_host_test.dart' show fixture;

class DelayedCreatorMapping extends CreatorLibraryService {
  DelayedCreatorMapping(super.library, super.registry);
  final result = Completer<List<Map<String, dynamic>>>();
  @override
  Future<List<Map<String, dynamic>>> searchMapping(
    String query, {
    String? provider,
  }) => result.future;
}

void main() {
  testWidgets(
    'cancel focused mapping search ignores a late response and keeps no author',
    (tester) async {
      final library = CreatorLibraryStore(Directory.systemTemp);
      final service = DelayedCreatorMapping(library, await fixture());
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => createLibraryCreator(context, service),
                child: const Text('add'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('add'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('搜索作者映射'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'artist');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      await tester.tap(find.text('取消'));
      await tester.pump();
      service.result.complete([
        {'name': 'late', 'recordId': '7'},
      ]);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('查找作者映射'), findsNothing);
      expect(library.items, isEmpty);
    },
  );
}
