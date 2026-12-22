import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/source_operation_policy.dart';

void main() {
  test(
    'shared binding checks explicitly named operations, scope, optional read and entity',
    () {
      final d = SourceDescription.fromJson({
        'operations': ['showShelf', 'saveShelf', 'readShelf', 'follow', 'pin'],
        'actions': [
          {'id': 'star', 'operation': 'pin', 'confirmedWrite': true},
        ],
      });
      final a = <String, dynamic>{
        'id': 'tile-42',
        'operation': 'showShelf',
        'page': true,
        'scope': 'work',
        'when': {'author.kind': 'artist'},
      };
      bool visible(
        Map<String, dynamic> action, {
        String scope = 'work',
        String kind = 'artist',
      }) => sourceActionAvailable(
        d,
        action,
        scope: scope,
        entity: {
          'author': {'kind': kind},
        },
      );
      expect(visible(a), isTrue);
      expect(visible(a, scope: 'creator'), isFalse);
      expect(visible(a, kind: 'reader'), isFalse);
      for (final invalid in ['follow', 'pin', 'missing', '', null]) {
        expect(visible({...a, 'operation': invalid}), isFalse);
      }
      expect(visible({...a, 'enabled': false}), isFalse);
      expect(visible({...a, 'read': 'undeclared'}), isFalse);
      expect(visible({...a, 'read': 'follow'}), isFalse);
      expect(visible({...a, 'read': 'readShelf'}), isTrue);
      expect(canRepeatAfterAuth(d, 'pin'), isFalse);
      expect(canRepeatAfterAuth(d, 'saveShelf'), isFalse);
    },
  );
  test('reply reading and writing are independent from opening the feed', () {
    final d = SourceDescription.fromJson({
      'operations': ['notes', 'answer', 'sendComment', 'listChildren'],
      'actions': [
        {
          'id': 'chat',
          'operation': 'notes',
          'page': true,
          'placement': 'body',
          'intent': 'comments',
        },
      ],
      'commentFeed': {
        'repliesOperation': 'listChildren',
        'workIdPrefix': 'clip:',
      },
      'commentEditor': {
        'operation': 'answer',
        'workIdPrefix': 'clip:1',
        'replyMode': 'none',
      },
    });
    final bound = SourceComments(d, 'clip:1');
    expect(bound.read, 'notes');
    expect(bound.replies, 'listChildren');
    expect(bound.send, 'answer');
    expect(bound.canReply, isFalse);
    expect(bound.imageLimit, 0);
    expect(SourceComments(d, 'clip:2').send, isNull);
    expect(SourceComments(d, 'photo:1').read, isNull);
    expect(SourceComments(d, 'photo:1').replies, isNull);
    final readOnly = SourceDescription.fromJson({
      'operations': ['comments', 'sendComment'],
      'actions': [
        {
          'id': 'thread',
          'operation': 'comments',
          'page': true,
          'readOnly': true,
        },
      ],
    });
    expect(SourceComments(readOnly).read, 'comments');
    expect(SourceComments(readOnly).send, isNull);
    expect(SourceComments(readOnly).replies, isNull);
  });
}
