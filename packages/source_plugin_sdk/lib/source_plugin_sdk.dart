library;

import 'source_media_files.dart';
export 'source_media_files.dart';
import 'source_image_search.dart';
export 'source_image_search.dart';

part 'source_presentation.dart';
part 'source_search.dart';
part 'source_interactions.dart';
part 'source_bindings.dart';
part 'source_creators.dart';
part 'source_external_actions.dart';
part 'source_annotations.dart';
part 'source_visibility.dart';
part 'source_localization.dart';
part 'source_performance.dart';
part 'source_dash_media.dart';
part 'source_media_format.dart';
part 'source_playback_sequence.dart';
part 'source_domain_slots.dart';

const pluginSdkVersion = '1.25.0';

// Host container support can advance without changing the embedded metadata
// vocabulary or advertised playback containers of independently signed plugins.
const sourceHostPlayableMimeTypes = {
  ...sourcePlayableMimeTypes,
  'video/x-matroska',
};
String sourceHostFileMime(String name) =>
    name.split('.').last.toLowerCase() == 'mkv'
        ? 'video/x-matroska'
        : sourceMediaFileMime(name);

enum SourcePluginRole {
  content,
  imageSearch;

  static SourcePluginRole fromJson(Object? value) => switch (value) {
        null || 'content' => content,
        'imageSearch' => imageSearch,
        _ => throw const FormatException('Invalid plugin role'),
      };
}

Map<String, dynamic> jsonMap(Object? value) =>
    value is Map ? Map<String, dynamic>.from(value) : {};
List<Map<String, dynamic>> jsonMaps(Object? value) => value is List
    ? value.whereType<Map>().map(Map<String, dynamic>.from).toList()
    : [];

class PluginManifest {
  PluginManifest.fromJson(Map<String, dynamic> json)
      : id = json['id'] as String,
        name = json['name'] as String,
        nameKey = json['nameKey'] as String?,
        nameArgs = Map<String, dynamic>.unmodifiable(jsonMap(json['nameArgs'])),
        version = json['version'] as String,
        sdkMajor = json['sdkMajor'] as int,
        sdkMinimum = jsonMap(json['sdk'])['min'] as String? ?? '1.0.0',
        sdkMaximum = jsonMap(json['sdk'])['maxExclusive'] as String? ?? '2.0.0',
        publisher = json['publisher'] as String,
        entry = json['entry'] as String? ?? 'main.dart',
        permissions = Set<String>.unmodifiable(
          (json['permissions'] as List? ?? []).cast<String>(),
        ),
        domains = List<String>.unmodifiable(json['domains'] as List? ?? []),
        domainSlots = List<SourceDomainSlot>.unmodifiable(
          jsonMaps(json['domainSlots']).map(SourceDomainSlot.fromJson),
        ),
        category = json['category'] as String? ?? 'online',
        role = SourcePluginRole.fromJson(json['role']),
        imageSearchProvider = json['imageSearchProvider'] == null
            ? null
            : SourceImageSearchProvider.fromJson(
                jsonMap(json['imageSearchProvider']),
              ),
        settings = jsonMaps(json['settings']),
        localization = PluginLocalization.fromJson(json['i18n']),
        branding = SourceBranding.fromJson(jsonMap(json['branding'])),
        requiredHostCapabilities = List<String>.from(
          json['requiredHostCapabilities'] as List? ?? [],
        ) {
    final missing = requiredHostCapabilities
        .where((id) => !hostCapabilityIds.contains(id))
        .toList();
    if (missing.isNotEmpty) {
      throw FormatException('此插件需要更新应用：缺少 ${missing.join(', ')}');
    }
    if (!RegExp(r'^[a-z][a-z0-9_.-]{0,63}$').hasMatch(id) ||
        !RegExp(r'^\d+\.\d+\.\d+$').hasMatch(version) ||
        sdkMajor != 1 ||
        !_sdkCompatible(sdkMinimum, sdkMaximum) ||
        entry != 'main.dart' ||
        publisher.isEmpty ||
        !permissions.every(allowedPermissions.contains)) {
      throw const FormatException('插件标识、版本、入口或权限声明无效');
    }
    if (role == SourcePluginRole.imageSearch) {
      final webOnly = imageSearchProvider?.delivery == 'web';
      final minimum = sdkMinimum.split('.').map(int.parse).toList();
      if (minimum[0] != 1 ||
          minimum[1] < 22 ||
          (!webOnly && !permissions.contains('upload')) ||
          (webOnly && permissions.contains('upload')) ||
          !permissions.every(
            const {'http', 'auth', 'secrets', 'upload'}.contains,
          ) ||
          domains.isEmpty ||
          !requiredHostCapabilities.contains('imageSearch.service') ||
          (!webOnly &&
              !requiredHostCapabilities.contains('imageUpload.scoped')) ||
          (webOnly && !requiredHostCapabilities.contains('imageSearch.web'))) {
        throw const FormatException(
          'Image search service requires SDK 1.22 and scoped upload grants',
        );
      }
    } else if (permissions.contains('upload')) {
      throw const FormatException(
        'Upload permission requires an image search service role',
      );
    }
    if (permissions.contains('commentUpload') &&
        (!permissions.contains('http') ||
            !requiredHostCapabilities.contains('comments.imageUpload'))) {
      throw const FormatException('Comment image upload requires scoped HTTP');
    }
    if (permissions.contains('steamWorkshop') &&
        (!permissions.contains('auth') ||
            !permissions.contains('secrets') ||
            !requiredHostCapabilities.contains('steam.workshopClient'))) {
      throw const FormatException(
        'Steam Workshop permission requires auth, secrets and steam.workshopClient capability',
      );
    }
    if (domainSlots.isNotEmpty) {
      if (!permissions.contains('http') ||
          !requiredHostCapabilities.contains('http.userConfiguredDomains')) {
        throw const FormatException(
          'Domain slots require http permission and http.userConfiguredDomains capability',
        );
      }
      if (domainSlots.length > 8 ||
          domainSlots.map((slot) => slot.id).toSet().length !=
              domainSlots.length) {
        throw const FormatException('Invalid or duplicate domain slots');
      }
    }
    if (imageSearchProvider != null &&
        (role != SourcePluginRole.imageSearch ||
            !requiredHostCapabilities.contains(
              'imageSearch.providerMetadata',
            ) ||
            !domains.any(
              (domain) =>
                  imageSearchProvider!.website.host == domain ||
                  domain.startsWith('*.') &&
                      imageSearchProvider!.website.host.endsWith(
                        domain.substring(1),
                      ),
            ))) {
      throw const FormatException(
        'Image search website requires a declared service domain',
      );
    }
  }
  static const allowedPermissions = {
    'compute',
    'http',
    'auth',
    'secrets',
    'media',
    'documents',
    'webdav',
    'smb',
    'steamWorkshop',
    'download',
    'upload',
    'commentUpload',
  };
  final String id, name, version, publisher, entry, category;
  final SourcePluginRole role;
  final String? nameKey;
  final SourceImageSearchProvider? imageSearchProvider;
  final Map<String, dynamic> nameArgs;
  String nameFor(String locale) => localization.text(
        nameKey,
        locale: locale,
        fallback: name,
        args: nameArgs,
      );
  final int sdkMajor;
  final String sdkMinimum, sdkMaximum;
  static bool _sdkCompatible(String minimum, String maximum) {
    int? number(String version) {
      if (!RegExp(r'^\d+\.\d+\.\d+$').hasMatch(version)) return null;
      final parts = version.split('.').map(int.parse).toList();
      if (parts.any((part) => part > 999)) return null;
      return parts[0] * 1000000 + parts[1] * 1000 + parts[2];
    }

    final current = number(pluginSdkVersion)!;
    final min = number(minimum), max = number(maximum);
    return min != null && max != null && min <= current && current < max;
  }

  final SourceBranding branding;
  final PluginLocalization localization;
  final List<String> requiredHostCapabilities;
  final Set<String> permissions;
  final List<String> domains;
  final List<SourceDomainSlot> domainSlots;
  final List<Map<String, dynamic>> settings;

  /// Returns active user-granted hosts grouped by slot ID for [grants] and
  /// [config], excluding disabled opt-in slots and unconfirmed credential slots.
  Map<String, List<String>> activeDomainSlots(
    List<UserDomainGrant> grants, {
    Map<String, dynamic> config = const {},
  }) {
    if (domainSlots.isEmpty) return const {};
    final byId = {for (final slot in domainSlots) slot.id: slot};
    final result = <String, List<String>>{
      for (final slot in domainSlots) slot.id: <String>[],
    };
    for (final grant in grants) {
      final slot = byId[grant.slotId];
      if (slot == null || !slot.isActiveForConfig(config)) continue;
      if (grant.host.startsWith('*.') && !slot.allowsWildcard) continue;
      if (slot.allowCredentials &&
          grant.allowCredentials &&
          slot.requiresExplicitConfirm &&
          !grant.confirmedCredentials) {
        continue;
      }
      final hosts = result[slot.id]!;
      if (hosts.length < slot.maxHosts && !hosts.contains(grant.host)) {
        hosts.add(grant.host);
      }
    }
    return {
      for (final entry in result.entries)
        entry.key: List<String>.unmodifiable(entry.value),
    };
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        if (imageSearchProvider != null)
          'imageSearchProvider': imageSearchProvider!.toJson(),
        if (nameKey != null) 'nameKey': nameKey,
        if (nameArgs.isNotEmpty) 'nameArgs': nameArgs,
        'version': version,
        'sdkMajor': sdkMajor,
        'sdk': {'min': sdkMinimum, 'maxExclusive': sdkMaximum},
        'publisher': publisher,
        'entry': entry,
        'category': category,
        if (role != SourcePluginRole.content) 'role': role.name,
        'permissions': permissions.toList(),
        'domains': domains,
        if (domainSlots.isNotEmpty)
          'domainSlots': [for (final slot in domainSlots) slot.toJson()],
        'settings': settings,
        if (!localization.isEmpty) 'i18n': localization.toJson(),
        if (branding.color != null) 'branding': branding.toJson(),
        if (requiredHostCapabilities.isNotEmpty)
          'requiredHostCapabilities': requiredHostCapabilities,
      };
}

/// Optional signed presentation metadata; old or incomplete packages use host defaults.
class SourceBranding {
  SourceBranding.fromJson(Map<String, dynamic> json)
      : color = parseColor(json['color']),
        light = SourceBrandPalette.fromJson(jsonMap(json['light'])),
        dark = SourceBrandPalette.fromJson(jsonMap(json['dark']));
  final int? color;
  final SourceBrandPalette light, dark;
  static int? parseColor(dynamic value) {
    if (value is! String ||
        !RegExp(r'^#(?:[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$').hasMatch(value))
      return null;
    final number = int.parse(value.substring(1), radix: 16);
    return value.length == 7 ? number | 0xff000000 : number;
  }

  static String hex(int value) => '#${value.toRadixString(16).padLeft(8, '0')}';
  Map<String, dynamic> toJson() => {
        if (color != null) 'color': hex(color!),
        'light': light.toJson(),
        'dark': dark.toJson(),
      };
}

class SourceBrandPalette {
  SourceBrandPalette.fromJson(Map<String, dynamic> json)
      : foreground = SourceBranding.parseColor(json['foreground']),
        background = SourceBranding.parseColor(json['background']);
  final int? foreground, background;
  Map<String, dynamic> toJson() => {
        if (foreground != null) 'foreground': SourceBranding.hex(foreground!),
        if (background != null) 'background': SourceBranding.hex(background!),
      };
}

class SourceInstance {
  const SourceInstance({
    required this.id,
    required this.pluginId,
    required this.name,
    this.sourceId,
    this.config = const {},
    this.navigation = const {},
    this.userGrantedDomains = const [],
    this.enabled = true,
    this.role = SourcePluginRole.content,
  });
  factory SourceInstance.fromJson(Map<String, dynamic> json) => SourceInstance(
        id: json['id'] as String,
        pluginId: json['pluginId'] as String,
        sourceId: json['sourceId'] as String?,
        name: json['name'] as String,
        config: jsonMap(json['config']),
        navigation: jsonMap(json['navigation']),
        userGrantedDomains: _parseUserDomainGrants(json['userGrantedDomains']),
        enabled: json['enabled'] != false,
        role: SourcePluginRole.fromJson(json['role']),
      );
  static List<UserDomainGrant> _parseUserDomainGrants(Object? raw) {
    final result = <UserDomainGrant>[];
    for (final entry in jsonMaps(raw)) {
      try {
        result.add(UserDomainGrant.fromJson(entry));
      } on FormatException {
        // Ignore malformed legacy/edited entries instead of breaking startup.
      }
    }
    return List<UserDomainGrant>.unmodifiable(result);
  }

  final String id, pluginId, name;
  final String? sourceId;
  final Map<String, dynamic> config, navigation;
  final List<UserDomainGrant> userGrantedDomains;
  final bool enabled;
  final SourcePluginRole role;
  SourceInstance copyWith({
    String? name,
    Map<String, dynamic>? config,
    Map<String, dynamic>? navigation,
    List<UserDomainGrant>? userGrantedDomains,
    bool? enabled,
  }) =>
      SourceInstance(
        id: id,
        pluginId: pluginId,
        sourceId: sourceId,
        name: name ?? this.name,
        config: config ?? this.config,
        navigation: navigation ?? this.navigation,
        userGrantedDomains: userGrantedDomains ?? this.userGrantedDomains,
        enabled: enabled ?? this.enabled,
        role: role,
      );
  Map<String, dynamic> toJson() => {
        'id': id,
        'pluginId': pluginId,
        'sourceId': sourceId ?? pluginId,
        'name': name,
        'config': config,
        'navigation': navigation,
        if (userGrantedDomains.isNotEmpty)
          'userGrantedDomains': [
            for (final grant in userGrantedDomains) grant.toJson(),
          ],
        'enabled': enabled,
        if (role != SourcePluginRole.content) 'role': role.name,
      };
}

class WorkRef {
  const WorkRef(this.instanceId, this.id);
  final String instanceId, id;
  Map<String, dynamic> toJson() => {'instanceId': instanceId, 'id': id};
}

class CreatorRef extends WorkRef {
  const CreatorRef(super.instanceId, super.id);
}

class AssetRef {
  const AssetRef(
    this.work,
    this.id, {
    this.quality = 'original',
    this.variantId,
  });
  final WorkRef work;
  final String id, quality;
  final String? variantId;
  Map<String, dynamic> toJson() => {
        'instanceId': work.instanceId,
        'workId': work.id,
        'id': id,
        'quality': quality,
        if (variantId != null) 'variantId': variantId,
      };
}

class SourceCapabilities {
  SourceCapabilities.fromJson(Map<String, dynamic> json)
      : operations = Set<String>.from(json['operations'] as List? ?? []),
        disabledEntries = {
          for (final entry in jsonMaps(json['entries']))
            if (entry['enabled'] == false && entry['id'] is String)
              entry['id'] as String,
        },
        entries = jsonMaps(json['entries'])
            .where((e) => e['enabled'] != false)
            .toList(),
        filters = jsonMaps(json['filters']),
        browseSpecs = jsonMaps(json['browseSpecs']),
        queryLanguage = json['queryLanguage'] as String? {
    BrowseControls.validate(filters, const []);
    for (final spec in browseSpecs) {
      BrowseControls.validate(
        jsonMaps(spec['filters']),
        jsonMaps(spec['sorts']),
      );
    }
  }
  final Set<String> operations, disabledEntries;
  final String? queryLanguage;
  final List<Map<String, dynamic>> entries, filters;
  final List<Map<String, dynamic>> browseSpecs;
  bool supports(String operation) => operations.contains(operation);
  String template(String? entry) =>
      entries.where((value) => value['id'] == entry).firstOrNull?['template']
          as String? ??
      'gallery';

  SourceEntryPresentation entryPresentation(String? entry) {
    final raw = entries.where((value) => value['id'] == entry).firstOrNull;
    return SourceEntryPresentation.fromJson(raw);
  }

  Set<String> refreshOperations(String operation, String? entry) => {
        for (final spec in browseSpecs.where(
          (spec) =>
              (spec['operation'] ?? 'browse') == operation &&
              (spec['entry'] == null || spec['entry'] == entry),
        ))
          ...List<String>.from(spec['refreshOn'] as List? ?? []),
      };

  /// A plugin may declare different controls for each operation and entry.
  /// Old packages retain their existing browse/search filters only.
  BrowseControls controls(String operation, String? entry) {
    final matches = browseSpecs.where(
      (spec) =>
          (spec['operation'] ?? 'browse') == operation &&
          (spec['entry'] == null || spec['entry'] == entry),
    );
    if (matches.isEmpty) {
      return BrowseControls(
        filters: browseSpecs.isEmpty &&
                (operation == 'browse' || operation == 'search')
            ? filters
            : const [],
      );
    }
    final spec = matches.last;
    return BrowseControls(
      filters: jsonMaps(spec['filters']),
      sorts: jsonMaps(spec['sorts']),
      defaults: jsonMap(spec['defaults']),
    );
  }
}

class BrowseControls {
  const BrowseControls({
    this.filters = const [],
    this.sorts = const [],
    this.defaults = const {},
  });
  final List<Map<String, dynamic>> filters, sorts;
  final Map<String, dynamic> defaults;
  static Iterable<Map<String, dynamic>> leafFields(
    List<Map<String, dynamic>> fields,
  ) sync* {
    for (final field in fields) {
      if (field['type'] == 'group') {
        yield* leafFields(jsonMaps(field['children']));
      } else {
        yield field;
      }
    }
  }

  Iterable<Map<String, dynamic>> get leaves => leafFields(filters);
  static bool visible(
    Map<String, dynamic> field,
    Map<String, dynamic> values,
  ) =>
      jsonMap(field['when'])
          .entries
          .every((entry) => values[entry.key] == entry.value);

  static bool loaded(Map<String, dynamic> field) => field['scope'] == 'loaded';
  static void validate(
    List<Map<String, dynamic>> filters,
    List<Map<String, dynamic>> sorts,
  ) {
    final keys = <String>{};
    void checkTree(List<Map<String, dynamic>> fields, int depth) {
      if (depth > 8) throw const FormatException('浏览分组层级过深');
      for (final field in fields) {
        if (field['type'] == 'group') {
          if (field['children'] is! List)
            throw const FormatException('浏览分组的子项必须是列表');
          checkTree(jsonMaps(field['children']), depth + 1);
        } else {
          if (field['key'] is! String ||
              '${field['key']}'.isEmpty ||
              !keys.add('${field['key']}')) {
            throw const FormatException('浏览条件的字段键必须唯一');
          }
          if (const ['tristate', 'multiselect'].contains(field['type'])) {
            final options = jsonMaps(field['options']);
            final values = options.map((o) => o['value']).toSet();
            if (options.isEmpty ||
                values.length != options.length ||
                values.any((v) => v is! String && v is! num && v is! bool)) {
              throw const FormatException('浏览选项需要唯一的稳定值');
            }
            if (field['type'] == 'tristate' &&
                (options.length != 3 ||
                    !options.map((o) => o['state']).toSet().containsAll([
                      'ignore',
                      'include',
                      'exclude',
                    ]))) {
              throw const FormatException('三态选项必须声明不限、包含和排除');
            }
          }
        }
      }
    }

    checkTree(filters, 0);
    for (final field in [...leafFields(filters), ...sorts]) {
      final scope = field['scope'] ?? 'remote';
      if (scope != 'remote' && scope != 'loaded') {
        throw const FormatException('筛选或排序作用范围不受支持');
      }
      if (loaded(field) &&
          (!RegExp(r'^[a-zA-Z][a-zA-Z0-9_]*(\.[a-zA-Z][a-zA-Z0-9_]*)*$')
                  .hasMatch('${field['dataKey'] ?? ''}') ||
              !const [
                'equals',
                'contains',
                'min',
                'max',
              ].contains(field['match'] ?? 'equals') ||
              !const ['asc', 'desc'].contains(field['direction'] ?? 'desc'))) {
        throw const FormatException('本地筛选或排序声明无效，请更新插件');
      }
    }
  }

  bool isLoadedChange(String key, dynamic value) => key == 'sort'
      ? sorts.any(
          (sort) =>
              loaded(sort) &&
              (sort['value'] == value ||
                  sort['reverse'] != null && sort['reverse'] == value),
        )
      : leaves.any((field) => field['key'] == key && loaded(field));

  Map<String, dynamic> remoteValues(Map<String, dynamic> values) {
    final result = normalize(values);
    for (final field in leaves.where(loaded)) {
      result.remove(field['key']);
    }
    if (isLoadedChange('sort', result['sort'])) {
      result.remove('sort');
      result.remove('direction');
    }
    return result;
  }

  static Object? _value(Map<String, dynamic> item, String key) {
    Object? value = item;
    for (final segment in key.split('.')) {
      value = value is Map ? value[segment] : null;
    }
    return value;
  }

  List<Map<String, dynamic>> applyLoaded(
    List<Map<String, dynamic>> items,
    Map<String, dynamic> values,
  ) {
    final effective = normalize(values);
    final result = items.where((item) {
      for (final field in leaves.where(loaded)) {
        final wanted = effective[field['key']];
        if (wanted == null ||
            wanted == '' ||
            wanted == field['inactiveValue'] ||
            (field['type'] == 'boolean' && wanted == false)) continue;
        final actual = _value(item, '${field['dataKey']}');
        if (field['type'] == 'multiselect') {
          if (wanted is! List || wanted.isEmpty) continue;
          if (!wanted.any(
            (v) => actual is List ? actual.contains(v) : actual == v,
          )) return false;
          continue;
        }
        if (field['type'] == 'tristate') {
          final state = jsonMaps(field['options'])
              .where((o) => o['value'] == wanted)
              .firstOrNull?['state'];
          if (state == 'ignore') continue;
          final matches = actual == (field['matchValue'] ?? true);
          if (state == 'include' ? !matches : matches) return false;
          continue;
        }
        switch (field['match'] ?? 'equals') {
          case 'contains':
            if (actual is List
                ? !actual.contains(wanted)
                : actual is! String ||
                    !actual.toLowerCase().contains('$wanted'.toLowerCase()))
              return false;
          case 'min':
          case 'max':
            final a = actual is num ? actual : num.tryParse('$actual');
            final b = wanted is num ? wanted : num.tryParse('$wanted');
            if (a == null ||
                b == null ||
                (field['match'] == 'min' ? a < b : a > b)) return false;
          default:
            if (actual != wanted) return false;
        }
      }
      return true;
    }).toList();
    final sort = sorts
        .where(
          (sort) =>
              loaded(sort) &&
              (sort['value'] == effective['sort'] ||
                  sort['reverse'] != null &&
                      sort['reverse'] == effective['sort']),
        )
        .firstOrNull;
    if (sort == null) return result;
    var ascending = (sort['direction'] ?? 'desc') == 'asc';
    if (sort['reverse'] == effective['sort']) ascending = !ascending;
    final indices = {for (var i = 0; i < result.length; i++) result[i]: i};
    result.sort((left, right) {
      final a = _value(left, '${sort['dataKey']}');
      final b = _value(right, '${sort['dataKey']}');
      if (a == null || b == null) {
        return a == b
            ? indices[left]!.compareTo(indices[right]!)
            : a == null
                ? 1
                : -1;
      }
      final comparison =
          a is num && b is num ? a.compareTo(b) : '$a'.compareTo('$b');
      return comparison == 0
          ? indices[left]!.compareTo(indices[right]!)
          : ascending
              ? comparison
              : -comparison;
    });
    return result;
  }

  BrowseControls forValues(Map<String, dynamic> values) {
    final effective = {
      for (final field in leaves) '${field['key']}': field['default'],
      ...defaults,
      ...values,
    };
    var allowed = {
      for (final field in leaves) field['key'],
      'sort',
      'direction',
    };
    List<Map<String, dynamic>> prune(List<Map<String, dynamic>> fields) => [
          for (final field in fields)
            if (visible(field, effective))
              if (field['type'] == 'group')
                {...field, 'children': prune(jsonMaps(field['children']))}
              else if (allowed.contains(field['key']))
                field,
        ];
    var fields = filters;
    // Removing a hidden control also removes its ability to activate another
    // control through an old value. Visibility converges monotonically.
    for (var pass = 0; pass <= leaves.length; pass++) {
      fields = prune(filters);
      final next = {
        for (final field in leafFields(fields)) field['key'],
        'sort',
        'direction',
      };
      if (next.length == allowed.length) break;
      allowed = next;
      effective.removeWhere((key, _) => !allowed.contains(key));
    }
    return BrowseControls(
      filters: fields,
      sorts: sorts.where((s) => visible(s, effective)).toList(),
      defaults: Map<String, dynamic>.from(defaults)
        ..removeWhere((key, _) => !allowed.contains(key)),
    );
  }

  Map<String, dynamic> normalize(Map<String, dynamic> values) {
    final allowed = {
      for (final field in leaves) field['key'],
      'sort',
      'direction',
    };
    final result = <String, dynamic>{
      for (final field in leaves)
        if (field.containsKey('default')) '${field['key']}': field['default'],
      ...defaults,
      ...Map<String, dynamic>.from(values)
        ..removeWhere((key, value) => !allowed.contains(key)),
    };
    final options = {
      for (final sort in sorts) sort['value'],
      for (final sort in sorts)
        if (sort['reverse'] != null) sort['reverse'],
    };
    if (!options.contains(result['sort'])) {
      result.remove('sort');
      if (options.contains(defaults['sort'])) result['sort'] = defaults['sort'];
    }
    for (final field in leaves) {
      if (const ['select', 'tristate'].contains(field['type']) &&
          result.containsKey(field['key'])) {
        final options =
            jsonMaps(field['options']).map((option) => option['value']).toSet();
        if (!options.contains(result[field['key']])) {
          result.remove(field['key']);
          if (options.contains(field['default'])) {
            result['${field['key']}'] = field['default'];
          }
        }
      }
    }
    for (final field in leaves) {
      final key = '${field['key']}';
      if (field['type'] == 'multiselect') {
        final options =
            jsonMaps(field['options']).map((o) => o['value']).toSet();
        final selected = result[key] is List
            ? result[key] as List
            : field['default'] is List
                ? field['default'] as List
                : const [];
        result[key] = selected.where(options.contains).toSet().toList();
      } else if (field['type'] == 'boolean' &&
          result[key] != null &&
          result[key] is! bool) {
        result[key] = field['default'] == true;
      }
    }
    final active = forValues(result);
    final visibleKeys = {
      for (final field in active.leaves) field['key'],
      'sort',
      'direction',
    };
    result.removeWhere((key, _) => !visibleKeys.contains(key));
    final visibleSorts = {
      for (final sort in active.sorts) sort['value'],
      for (final sort in active.sorts)
        if (sort['reverse'] != null) sort['reverse'],
    };
    if (!visibleSorts.contains(result['sort'])) result.remove('sort');
    if (result['sort'] == null) result.remove('direction');
    return result;
  }
}

/// Navigation is declared by the plugin; unavailable entries are omitted.
class SourceDestination {
  SourceDestination.fromJson(Map<String, dynamic> json)
      : id = json['id'] as String,
        label = json['label'] as String,
        kind = json['kind'] as String? ?? 'browse',
        section = switch (json['kind']) {
          'history' => json['section'] as String? ?? 'local',
          'settings' => 'settings',
          _ => json['section'] as String? ?? 'browse',
        },
        scope = json['scope'] as String? ??
            (const {'history', 'settings'}.contains(json['kind'])
                ? 'local'
                : 'remote'),
        icon = json['icon'] as String? ?? 'gallery',
        entries = List<String>.from(json['entries'] as List? ?? []) {
    if (!RegExp(r'^[a-zA-Z0-9_.-]{1,64}$').hasMatch(id) ||
        label.isEmpty ||
        label.length > 48 ||
        !{'browse', 'settings', 'history'}.contains(kind) ||
        !{
          'browse',
          'activity',
          'personal',
          'local',
          'settings',
        }.contains(section) ||
        !{'local', 'remote'}.contains(scope) ||
        (kind != 'browse' && scope != 'local') ||
        (kind == 'browse' &&
            !const {'browse', 'activity', 'personal'}.contains(section))) {
      throw const FormatException('来源导航声明无效');
    }
  }

  /// Where this destination's feature data is owned. This grants no access.
  final String id, label, kind, icon, section, scope;
  final List<String> entries;
}

class SourceNavigation {
  SourceNavigation.fromJson(
    Map<String, dynamic> json,
    SourceCapabilities caps,
  ) {
    final raw = json['destinations'] == null
        ? [
            if (caps.entries.isNotEmpty)
              {
                'id': 'browse',
                'label': '浏览',
                'entries': caps.entries.map((e) => e['id']).toList(),
              },
            {
              'id': 'settings',
              'label': '设置',
              'kind': 'settings',
              'icon': 'settings',
            },
          ]
        : jsonMaps(json['destinations']);
    if (raw.isEmpty || raw.length > 16) {
      throw const FormatException('来源导航需要一至十六个栏目');
    }
    final ids = <String>{};
    final allowed = caps.entries.map((entry) => entry['id']).toSet();
    destinations = [];
    for (final value in raw) {
      if (value['enabled'] == false) continue;
      final destination = SourceDestination.fromJson(value);
      if (!ids.add(destination.id)) throw const FormatException('来源栏目标识重复');
      destination.entries.removeWhere((entry) => !allowed.contains(entry));
      if (destination.kind == 'settings' ||
          destination.kind == 'history' ||
          destination.entries.isNotEmpty ||
          destination.section == 'personal') {
        destinations.add(destination);
      }
    }
    startDestination = destinations
        .where((d) => d.kind == 'browse' && d.id == json['startDestination'])
        .firstOrNull
        ?.id;
  }
  late final List<SourceDestination> destinations;
  late final String? startDestination;
}

class AuthSpec {
  AuthSpec.fromJson(Map<String, dynamic> json) : data = json {
    final rules = data['publicReads'];
    if (rules == null) return;
    if (rules is! List || rules.length > 16) {
      throw const FormatException('Invalid public read declaration');
    }
    for (final value in rules) {
      final rule = jsonMap(value);
      final operation = rule['operation'];
      final object = rule['urlQueryObject'];
      final conditions = rule['parameters'];
      if (operation is! String ||
          !RegExp(r'^[a-zA-Z][a-zA-Z0-9_]{0,63}$').hasMatch(operation) ||
          rule.keys.any(
            (key) => !const {
              'operation',
              'urlQueryObject',
              'parameters',
            }.contains(key),
          ) ||
          (operation == 'search' &&
              !const {'works', 'creators'}.contains(object)) ||
          (operation != 'search' && object != null) ||
          (conditions != null &&
              (conditions is! Map ||
                  conditions.length > 8 ||
                  conditions.values.any(
                    (value) =>
                        value is! String && value is! num && value is! bool,
                  )))) {
        throw const FormatException('Invalid public read declaration');
      }
    }
  }
  final Map<String, dynamic> data;
  String get kind => data['kind'] as String? ?? 'none';

  /// This only selects whether automatic renewal is needed. It grants no I/O,
  /// changes no credentials and does not relax execution-context validation.
  bool isPublicRead(
    String operation,
    Map<String, dynamic> parameters,
    SourceSearchDescription search,
  ) =>
      jsonMaps(data['publicReads']).any((rule) {
        if (rule['operation'] != operation ||
            !jsonMap(rule['parameters'])
                .entries
                .every((entry) => parameters[entry.key] == entry.value)) {
          return false;
        }
        if (operation != 'search') return true;
        final query = '${parameters['query'] ?? ''}';
        return Uri.tryParse(query.trim())?.scheme == 'https' &&
            RegExp(
              r'^https://[^/:@]+/',
              caseSensitive: false,
            ).hasMatch(query.trim()) &&
            search.acceptsUrlQuery(query, '${rule['urlQueryObject']}');
      });
}

class SettingsSpec {
  const SettingsSpec(this.fields);
  final List<Map<String, dynamic>> fields;

  static const supportedFieldTypes = <String?>{
    null,
    'string',
    'text',
    'boolean',
    'select',
    'multiselect',
    'slider',
    'tags',
    'directory',
    'number',
    'integer',
    'password',
    'url',
  };

  /// Evaluates optional `dependsOn` conditions against current form values.
  /// Supports `{'otherKey': expectedValue}` or `{'otherKey': [v1, v2]}`.
  static bool isFieldVisible(
    Map<String, dynamic> field,
    Map<String, dynamic> values,
  ) {
    if (field['hidden'] == true || field['visible'] == false) return false;
    final condition = field['dependsOn'];
    if (condition is! Map) return true;
    for (final entry in condition.entries) {
      final actual = values['${entry.key}'];
      final expected = entry.value;
      if (expected is List) {
        if (!expected.any((item) => item == actual || '$item' == '$actual')) {
          return false;
        }
      } else if (expected is bool) {
        if ((actual == true || actual == 'true') != expected) return false;
      } else if (actual != expected && '$actual' != '$expected') {
        return false;
      }
    }
    return true;
  }
}

class SourceDescription {
  SourceDescription.fromJson(
    Map<String, dynamic> json, {
    PluginLocalization? localization,
    String Function()? uiLocale,
  })  : _raw = json,
        _localization = localization,
        _uiLocale = uiLocale {
    _ensureValues();
  }
  final Map<String, dynamic> _raw;
  final PluginLocalization? _localization;
  final String Function()? _uiLocale;
  String? _lastLocale;
  _SourceDescriptionValues? _lastValues;
  _SourceDescriptionValues get _values {
    _ensureValues();
    return _lastValues!;
  }

  void _ensureValues() {
    final locale = _uiLocale?.call() ?? '';
    if (_lastValues == null || _lastLocale != locale) {
      _lastLocale = locale;
      _lastValues = _SourceDescriptionValues.fromJson(
        _localization?.declaration(_raw, locale) ?? _raw,
      );
    }
  }

  SourceCapabilities get capabilities => _values.capabilities;
  SourcePerformance get performance =>
      SourcePerformance.fromJson(jsonMap(_raw['performance']));
  AuthSpec get auth => _values.auth;
  SettingsSpec get settings => _values.settings;
  List<Map<String, dynamic>> get actions => _values.actions;
  List<Map<String, dynamic>> get commentEmojis => _values.commentEmojis;
  List<Map<String, dynamic>> get searchHints => _values.searchHints;
  List<SourceInteraction> get interactions => _values.interactions;
  List<SourceExternalAction> get externalActions => _values.externalActions;
  Map<String, dynamic> get commentEditor => _values.commentEditor;
  Map<String, dynamic> get commentFeed => _values.commentFeed;
  Map<String, dynamic> get visibility => _values.visibility;
  SourcePlaybackDescription get playback => _values.playback;
  String? get notice => _values.notice;
  List<String> get mediaQualities => _values.mediaQualities;
  SourcePresentation get presentation => _values.presentation;
  SourceNavigation get navigation => _values.navigation;
  SourceSearchDescription get search => _values.search;
  SourceImageSearchDescription? get imageSearch => _values.imageSearch;
  SourceCreatorIntegration get creatorIntegration => _values.creatorIntegration;
}

class _SourceDescriptionValues {
  _SourceDescriptionValues.fromJson(Map<String, dynamic> json)
      : capabilities = SourceCapabilities.fromJson(json),
        auth = AuthSpec.fromJson(jsonMap(json['auth'])),
        settings = SettingsSpec(jsonMaps(json['settings'])),
        actions = jsonMaps(json['actions']),
        interactions = jsonMaps(json['interactions'])
            .map(SourceInteraction.fromJson)
            .toList(),
        externalActions = jsonMaps(json['externalActions'])
            .map(SourceExternalAction.fromJson)
            .toList(),
        commentEditor = jsonMap(json['commentEditor']),
        commentFeed = jsonMap(json['commentFeed']),
        visibility = jsonMap(json['visibility']),
        playback = SourcePlaybackDescription.fromJson(json['playback']),
        imageSearch = json['imageSearch'] == null
            ? null
            : json['imageSearch'] is Map<String, dynamic>
                ? SourceImageSearchDescription.fromJson(
                    json['imageSearch'] as Map<String, dynamic>,
                  )
                : throw const FormatException(
                    'Invalid image search declaration'),
        commentEmojis = jsonMaps(json['commentEmojis']),
        searchHints = jsonMaps(json['searchHints']),
        mediaQualities = (json['mediaQualities'] as List? ?? [])
            .whereType<String>()
            .where(
              (q) => const ['thumbnail', 'medium', 'large', 'original']
                  .contains(q),
            )
            .toList(),
        presentation = SourcePresentation.fromJson(json['presentation']),
        notice = json['notice'] as String? {
    navigation = SourceNavigation.fromJson(
      jsonMap(json['navigation']),
      capabilities,
    );
    search = SourceSearchDescription.fromJson(
      jsonMap(json['search']),
      capabilities,
    );
    creatorIntegration = SourceCreatorIntegration.fromJson(
      jsonMap(json['creatorIntegration']),
      capabilities,
      search.inputs,
    );
  }
  final SourceCapabilities capabilities;
  final AuthSpec auth;
  final SettingsSpec settings;
  final List<Map<String, dynamic>> actions, commentEmojis, searchHints;
  final List<SourceInteraction> interactions;
  final List<SourceExternalAction> externalActions;
  final Map<String, dynamic> commentEditor;
  final Map<String, dynamic> commentFeed;
  final Map<String, dynamic> visibility;
  final SourcePlaybackDescription playback;
  final SourceImageSearchDescription? imageSearch;
  final String? notice;
  final List<String> mediaQualities;
  final SourcePresentation presentation;
  late final SourceNavigation navigation;
  late final SourceSearchDescription search;
  late final SourceCreatorIntegration creatorIntegration;
}

class SourceWork {
  SourceWork.fromJson(this.instanceId, Map<String, dynamic> json) : data = json;
  final String instanceId;
  final Map<String, dynamic> data;
  String get id => '${data['id']}';
  String get title => data['title'] as String? ?? id;
  String? get description => data['description'] as String?;
  String? get descriptionHtml => data['descriptionHtml'] as String?;
  bool get titleIsDescription => data['titleIsDescription'] == true;
  String? get pageUrl => data['pageUrl'] as String?;
  Map<String, dynamic> get creator => jsonMap(data['creator']);
  List<Map<String, dynamic>> get assets => jsonMaps(data['assets']);
  List<SourceMediaItem> get mediaItems =>
      assets.map(SourceMediaItem.fromJson).toList();
  SourcePlaybackSequence? get playbackSequence => data['playbackSequence'] ==
          null
      ? null
      : SourcePlaybackSequence.fromJson(data['playbackSequence'], work: this);

  /// A list's starting video part. The host still verifies the loaded work
  /// and matching part before using any prepared tracks.
  String? get initialPlaybackAssetId {
    final value = data['initialPlaybackAssetId'];
    return type == 'video' &&
            value is String &&
            RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9_.:-]{0,127}$').hasMatch(value)
        ? value
        : null;
  }

  Map<String, dynamic> get extensions => jsonMap(data['extensions']);
  List<String> get tags => (data['tags'] as List? ?? [])
      .map((tag) => tag is Map ? '${tag['name']}' : '$tag')
      .toList();
  bool get isFavorite => data['isFavorite'] == true;
  String get type =>
      data['type'] as String? ??
      (jsonMap(data['animation']).isNotEmpty ? 'animation' : 'image');

  /// A list cover is not proof that all media (or its count) is known.
  bool get mediaComplete => data['mediaComplete'] != false;
  int? get knownPageCount =>
      (data['pageCount'] as num?)?.toInt() ??
      (mediaComplete ? assets.length : null);
  int get pageCount => knownPageCount ?? 0;
  bool get isAiGenerated => data['isAiGenerated'] == true;
  String? get rating => data['rating'] as String?;
  Map<String, dynamic> get series => jsonMap(data['series']);
  List<Map<String, dynamic>> get tagDetails => jsonMaps(data['tags']);
  WorkRef get ref => WorkRef(instanceId, id);
}

class SourcePage {
  SourcePage.fromJson(String instanceId, Map<String, dynamic> json)
      : works = jsonMaps(json['items'])
            .map((value) => SourceWork.fromJson(instanceId, value))
            .toList(),
        collections = jsonMaps(json['collections']),
        creators = jsonMaps(json['creators']),
        records = jsonMaps(json['records']),
        cursor = json['cursor'],
        warning = json['warning'] as String?,
        warningMetadata = {
          for (final key in [
            'warning',
            'warningKey',
            'warningArgs',
            'sourceWarning',
            'hostWarnings',
          ])
            if (json[key] != null) key: json[key],
        };
  final List<SourceWork> works;
  final List<Map<String, dynamic>> collections, creators, records;
  final Object? cursor;
  final String? warning;
  final Map<String, dynamic> warningMetadata;
  bool get isEmpty =>
      works.isEmpty &&
      creators.isEmpty &&
      collections.isEmpty &&
      records.isEmpty;
  Map<String, dynamic> toJson() => {
        'items': works.map((work) => work.data).toList(),
        'collections': collections,
        'creators': creators,
        'records': records,
        'cursor': cursor,
        ...warningMetadata,
      };
}

class MediaResource {
  MediaResource.fromJson(Map<String, dynamic> json)
      : kind = json['kind'] as String,
        locator = json['locator'] as String,
        mimeType = json['mimeType'] as String? ?? 'image/jpeg',
        quality = json['quality'] as String? ?? 'original',
        headers = jsonMap(json['headers']).map((k, v) => MapEntry(k, '$v'));
  final String kind, locator, mimeType, quality;
  final Map<String, String> headers;
}

abstract interface class SourcePlugin {
  Future<SourceDescription> describe(SourceInstance instance);
  Future<SourcePage> browse(
    SourceInstance instance,
    Map<String, dynamic> request,
  );
  Future<SourcePage> search(
    SourceInstance instance,
    Map<String, dynamic> request,
  );
  Future<SourceWork> getWork(WorkRef ref);
  Future<MediaResource> resolveMedia(AssetRef ref);
  Future<Map<String, dynamic>> invoke(
    SourceInstance instance,
    String operation,
    Map<String, dynamic> request,
  );
}
