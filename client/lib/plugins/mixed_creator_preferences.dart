import 'package:source_plugin_sdk/source_plugin_sdk.dart';

String mixedSourceScope(String instance) => 'mixed/source/$instance';
String mixedAuthorScope(String creator) => 'mixed/author/$creator';

/// The default feed grows with the library; named schemes keep fixed members.
class MixedCreatorSelection {
  const MixedCreatorSelection(this.values, {this.all = false});
  final Map<String, dynamic> values;
  final bool all;
  bool _includes(String key, String id) {
    if (all) {
      return !(values[key == 'authors' ? 'excludedAuthors' : 'excludedAccounts']
                  as List? ??
              const [])
          .contains(id);
    }
    return values[key] is! List || (values[key] as List).contains(id);
  }

  bool includesAuthor(String id) => _includes('authors', id);
  bool includesAccount(String id) => _includes('accounts', id);

  Map<String, dynamic> changeMembers({
    required String creatorId,
    required Iterable<String> accountIds,
    required bool selected,
    bool? authorSelected,
    Iterable<String> eligibleAccountIds = const [],
    required Iterable<String> allAuthors,
    required Iterable<String> allAccounts,
  }) {
    final targets = accountIds.toSet();
    final result =
        selected && authorSelected == true && !includesAuthor(creatorId)
        ? changeMembers(
            creatorId: creatorId,
            accountIds: eligibleAccountIds.where((id) => !targets.contains(id)),
            selected: false,
            allAuthors: allAuthors,
            allAccounts: allAccounts,
          )
        : Map<String, dynamic>.from(values);
    for (final (key, ids, change, defaults) in [
      ('accounts', accountIds, selected, allAccounts),
      if (authorSelected != null)
        ('authors', [creatorId], authorSelected, allAuthors),
    ]) {
      final field = all
          ? key == 'authors'
                ? 'excludedAuthors'
                : 'excludedAccounts'
          : key;
      final members = Set<String>.from(
        result[field] as List? ?? (all ? [] : defaults),
      );
      for (final id in ids) {
        if (all ? !change : change) {
          members.add(id);
        } else {
          members.remove(id);
        }
      }
      result[field] = members.toList();
    }
    if (all) {
      result['selectionVersion'] = 1;
      result.remove('authors');
      result.remove('accounts');
    }
    return result;
  }
}

/// Host-owned participation preferences; never part of plugin request config.
class MixedCreatorPreferences {
  const MixedCreatorPreferences(this.settings);
  final Map<String, dynamic> settings;
  MixedCreatorSelection selection(String scope) => MixedCreatorSelection(
    jsonMap(settings[scope]),
    all: scope == 'mixed/all',
  );

  Map<String, dynamic> source(String instance) =>
      jsonMap(settings[mixedSourceScope(instance)]);
  Map<String, dynamic> author(String creator, String instance) => jsonMap(
    jsonMap(jsonMap(settings[mixedAuthorScope(creator)])['sources'])[instance],
  );

  bool? choice(String instance, {String? creatorId, String? entryId}) {
    final values = creatorId == null
        ? source(instance)
        : author(creatorId, instance);
    final value = entryId == null
        ? values['enabled']
        : jsonMap(values['entries'])[entryId];
    return value is bool ? value : null;
  }

  bool enabled(
    String instance,
    SourceCreatorIntegration integration, {
    String? creatorId,
  }) =>
      (creatorId == null ? null : choice(instance, creatorId: creatorId)) ??
      choice(instance) ??
      integration.mixedDefaultEnabled;

  bool entryEnabled(
    String instance,
    CreatorWorkStream stream, {
    String? creatorId,
  }) =>
      (creatorId == null
          ? null
          : choice(instance, creatorId: creatorId, entryId: stream.id)) ??
      choice(instance, entryId: stream.id) ??
      stream.mixedDefaultEnabled;

  List<CreatorWorkStream> streams(
    String instance,
    SourceCreatorIntegration integration, {
    String? creatorId,
  }) => enabled(instance, integration, creatorId: creatorId)
      ? integration.streams
            .where((s) => entryEnabled(instance, s, creatorId: creatorId))
            .toList()
      : [];
}
