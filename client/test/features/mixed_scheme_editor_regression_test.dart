import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/mixed_browse_scheme_editor.dart';
import 'package:wowgallery/plugins/creator_library.dart';
import 'package:wowgallery/plugins/mixed_browse_scheme.dart';
import 'package:wowgallery/plugins/mixed_participation.dart';

void main() {
  testWidgets(
    'selecting a rebound account replaces the stale member reference',
    (tester) async {
      final creator = LibraryCreator.fromJson({
        'id': 'artist',
        'name': 'Artist',
        'accounts': [
          {
            'id': 'account',
            'instanceId': 'site',
            'creatorId': 'new',
            'name': 'Account',
          },
        ],
      });
      final description = SourceDescription.fromJson({
        'operations': ['creatorWorks'],
      });
      final scheme = MixedBrowseScheme(
        id: 'saved',
        name: 'Saved',
        members: [
          MixedBrowseMember(
            creatorId: 'artist',
            accountId: 'account',
            instanceId: 'site',
            remoteId: 'old',
            name: 'Old account',
            streams: ['works'],
          ),
        ],
      );
      MixedBrowseSchemeEdit? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  result = await Navigator.of(context)
                      .push<MixedBrowseSchemeEdit>(
                        MaterialPageRoute(
                          builder: (_) => MixedBrowseSchemeEditor(
                            scheme: scheme,
                            creators: [creator],
                            streams: {
                              mixedMemberKey('artist', 'account'):
                                  description.creatorIntegration.streams,
                            },
                            availableInstances: {'site'},
                            catalog: MixedParticipationCatalog(
                              instances: {'site': description},
                            ),
                          ),
                        ),
                      );
                },
                child: const Text('Edit'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('mixed-author-expand:artist')),
      );
      await tester.pumpAndSettle();
      final account = find.byKey(
        ValueKey('mixed-member:${mixedMemberKey('artist', 'account')}'),
      );
      await tester.ensureVisible(account);
      await tester.tap(account);
      await tester.pumpAndSettle();
      expect(tester.widget<CheckboxListTile>(account).value, true);
      await tester.tap(find.byKey(const ValueKey('mixed-scheme-save')));
      await tester.pumpAndSettle();
      expect(result!.members.single.remoteId, 'new');
      expect(result!.expectedAccounts.single.creatorId, 'artist');
    },
  );
}
