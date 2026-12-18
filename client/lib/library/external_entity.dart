import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'public_snapshot.dart';

class PreparedExternalAction {
  const PreparedExternalAction({
    required this.targetId,
    required this.actionId,
    required this.entity,
    required this.accountEpoch,
    required this.configuration,
    required this.form,
  });
  final String targetId, actionId, configuration;
  final ExternalEntity entity;
  final int accountEpoch;
  final Map<String, dynamic> form;
}

class ExternalEntity {
  ExternalEntity.work(SourceInstance source, SourceWork work)
    : target = 'work',
      ref = work.ref,
      origin = _origin(source),
      snapshot = workSnapshot(work);
  ExternalEntity.creator(
    SourceInstance source,
    CreatorRef creator,
    Map<String, dynamic> profile,
  ) : target = 'creator',
      ref = creator,
      origin = _origin(source),
      snapshot = {
        ...jsonMap(publicData(profile)),
        'id': creator.id,
        if (publicUrl(profile['profileUrl'] as String?) case final String url)
          'profileUrl': url,
        if (publicUrl(profile['avatarUrl'] as String?) case final String url)
          'avatarUrl': url,
      };
  static Map<String, dynamic> _origin(SourceInstance source) => {
    'instanceId': source.id,
    'pluginId': source.pluginId,
    'sourceId': source.sourceId ?? source.pluginId,
    'name': source.name,
  };
  final String target;
  final WorkRef ref;
  final Map<String, dynamic> origin, snapshot;
  Map<String, dynamic> toJson() => {
    'version': 1,
    'target': target,
    'ref': ref.toJson(),
    'source': origin,
    'snapshot': snapshot,
  };
}
