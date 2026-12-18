import 'dart:convert';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

Map<String, dynamic> mergeMixedDefaultDraft(
  Map<String, dynamic> previous,
  MixedBrowseScheme scheme, {
  required Map<String, bool> authorChanges,
  required Map<String, bool> accountChanges,
  required Set<String> streamChanges,
}) {
  final authors = Set<String>.from(previous['excludedAuthors'] as List? ?? []);
  final accounts = Set<String>.from(
    previous['excludedAccounts'] as List? ?? [],
  );
  for (final entry in authorChanges.entries) {
    entry.value ? authors.remove(entry.key) : authors.add(entry.key);
  }
  for (final entry in accountChanges.entries) {
    entry.value ? accounts.remove(entry.key) : accounts.add(entry.key);
  }
  final changedStreams = {
    ...streamChanges,
    for (final member in scheme.members)
      if (accountChanges[member.accountId] == true) member.key,
  };
  return {
    ...previous,
    'sort': scheme.sort,
    'mediaRange': scheme.mediaRange,
    'excludedAuthors': authors.toList(),
    'excludedAccounts': accounts.toList(),
    'memberStreams': [
      for (final member in jsonMaps(previous['memberStreams']))
        if (!changedStreams.contains(
          mixedMemberKey('${member['creatorId']}', '${member['accountId']}'),
        ))
          member,
      for (final member in scheme.members)
        if (changedStreams.contains(member.key)) member.toJson(),
    ],
  };
}

String mixedMemberKey(String creator, String account) =>
    jsonEncode([creator, account]);

/// Local references only. No account credentials, page cursors or media URLs.
class MixedBrowseMember {
  MixedBrowseMember({
    required this.creatorId,
    required this.accountId,
    required this.instanceId,
    required this.remoteId,
    required this.name,
    required List<String> streams,
  }) : streams = List.unmodifiable(streams.toSet());
  factory MixedBrowseMember.fromJson(Map<String, dynamic> json) =>
      MixedBrowseMember(
        creatorId: json['creatorId'] as String,
        accountId: json['accountId'] as String,
        instanceId: json['instanceId'] as String,
        remoteId: json['remoteId'] as String,
        name: json['name'] as String,
        streams: List<String>.from(json['streams'] as List),
      );
  final String creatorId, accountId, instanceId, remoteId, name;
  final List<String> streams;
  String get key => mixedMemberKey(creatorId, accountId);
  bool matches(
    String creator,
    String account,
    String instance,
    String remote,
  ) =>
      creatorId == creator &&
      accountId == account &&
      instanceId == instance &&
      remoteId == remote;
  MixedBrowseMember withStreams(List<String> values) => MixedBrowseMember(
    creatorId: creatorId,
    accountId: accountId,
    instanceId: instanceId,
    remoteId: remoteId,
    name: name,
    streams: values,
  );
  Map<String, dynamic> toJson() => {
    'creatorId': creatorId,
    'accountId': accountId,
    'instanceId': instanceId,
    'remoteId': remoteId,
    'name': name,
    'streams': streams,
  };
}

class MixedBrowseScheme {
  MixedBrowseScheme({
    required this.id,
    required String name,
    required List<MixedBrowseMember> members,
    this.sort = 'newest',
    this.mediaRange = 'image',
  }) : name = name.trim(),
       members = List.unmodifiable(members) {
    if (id.isEmpty ||
        this.name.isEmpty ||
        this.name.length > 80 ||
        !sorts.contains(sort) ||
        !mediaRanges.contains(mediaRange) ||
        members.map((m) => m.key).toSet().length != members.length) {
      throw const FormatException('Invalid mixed browsing scheme');
    }
  }
  factory MixedBrowseScheme.fromJson(Map<String, dynamic> json) =>
      MixedBrowseScheme(
        id: json['id'] as String,
        name: json['name'] as String,
        members: jsonMaps(
          json['members'],
        ).map(MixedBrowseMember.fromJson).toList(),
        sort: json['sort'] as String? ?? 'newest',
        mediaRange: json['mediaRange'] as String? ?? 'image',
      );
  static const sorts = ['newest', 'oldest', 'arrival', 'balanced'];
  static const mediaRanges = ['image', 'video', 'all'];
  static const settingsKey = 'mixed/schemes/v1';
  final String id, name, sort, mediaRange;
  final List<MixedBrowseMember> members;
  MixedBrowseScheme copy({
    String? id,
    String? name,
    String? sort,
    String? mediaRange,
    List<MixedBrowseMember>? members,
  }) => MixedBrowseScheme(
    id: id ?? this.id,
    name: name ?? this.name,
    sort: sort ?? this.sort,
    mediaRange: mediaRange ?? this.mediaRange,
    members: members ?? this.members,
  );
  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'members': members.map((m) => m.toJson()).toList(),
    'sort': sort,
    'mediaRange': mediaRange,
  };
}
