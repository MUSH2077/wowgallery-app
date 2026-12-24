part of 'source_plugin_sdk.dart';

/// Strict HTTPS hostname validator for user-configured domain slots.
/// Rejects bare wildcards, IP literals, localhost/LAN suffixes, ports, paths,
/// userinfo, and non-HTTPS schemes.
class SourceDomainHostValidator {
  static final _labelPattern = RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$');
  static final _ipv4Pattern = RegExp(r'^\d{1,3}(?:\.\d{1,3}){3}$');
  static const _reservedSuffixes = [
    '.localhost',
    '.local',
    '.internal',
    '.lan',
    '.home.arpa',
    '.arpa',
    '.invalid',
    '.test',
  ];

  /// Normalizes a bare hostname, `*.domain.tld` pattern, or `https://host`
  /// input to lowercase; returns `null` when invalid or unsafe.
  static String? normalizeAndValidate(
    String raw, {
    bool allowWildcard = true,
  }) {
    var text = raw.trim().toLowerCase();
    if (text.isEmpty || text.length > 253) return null;
    if (text.contains('://')) {
      if (!text.startsWith('https://')) return null;
      final uri = Uri.tryParse(text);
      if (uri == null ||
          uri.scheme != 'https' ||
          uri.hasPort ||
          uri.userInfo.isNotEmpty ||
          uri.hasQuery ||
          uri.hasFragment ||
          (uri.path.isNotEmpty && uri.path != '/')) {
        return null;
      }
      text = uri.host.toLowerCase();
    }
    if (text.endsWith('.')) text = text.substring(0, text.length - 1);
    if (text.isEmpty ||
        text.length > 253 ||
        text.contains('/') ||
        text.contains(':') ||
        text.contains('@') ||
        text.contains(' ') ||
        text.contains('?') ||
        text.contains('#')) {
      return null;
    }
    var wildcard = false;
    var base = text;
    if (text.startsWith('*.')) {
      if (!allowWildcard) return null;
      wildcard = true;
      base = text.substring(2);
    } else if (text.contains('*')) {
      return null;
    }
    if (base.isEmpty || base.contains('*')) return null;
    if (base == 'localhost' ||
        _ipv4Pattern.hasMatch(base) ||
        _reservedSuffixes.any(base.endsWith)) {
      return null;
    }
    final labels = base.split('.');
    // Require at least two DNS labels (e.g. example.com or *.example.com).
    if (labels.length < 2) return null;
    // Reject all-numeric TLDs (e.g. obfuscated IP forms).
    if (RegExp(r'^\d+$').hasMatch(labels.last)) return null;
    for (final label in labels) {
      if (!_labelPattern.hasMatch(label)) return null;
    }
    return wildcard ? '*.$base' : base;
  }

  /// Checks whether a normalized [pattern] (`host` or `*.domain.tld`) matches
  /// a concrete lowercase [host].
  static bool matchesHost(String pattern, String host) {
    final normalizedHost = host.trim().toLowerCase();
    final normalizedPattern = pattern.trim().toLowerCase();
    if (normalizedHost.isEmpty || normalizedPattern.isEmpty) return false;
    if (normalizedPattern.startsWith('*.')) {
      final suffix = normalizedPattern.substring(1); // '.domain.tld'
      return normalizedHost.endsWith(suffix) &&
          normalizedHost.length > suffix.length;
    }
    return normalizedPattern == normalizedHost;
  }
}

/// Declarative per-plugin slot allowing users to attach extra HTTPS domains
/// (such as CDN mirrors, community services, or self-hosted endpoints) without
/// modifying signed plugin code.
class SourceDomainSlot {
  SourceDomainSlot({
    required this.id,
    required this.purpose,
    required this.label,
    this.labelKey,
    this.hint,
    this.hintKey,
    this.allowCredentials = false,
    bool? requiresExplicitConfirm,
    this.optInSetting,
    this.defaultHosts = const [],
    this.maxHosts = 8,
  }) : requiresExplicitConfirm =
           allowCredentials || (requiresExplicitConfirm == true) {
    if (!RegExp(r'^[a-z][a-zA-Z0-9_-]{0,31}$').hasMatch(id)) {
      throw const FormatException('Invalid domain slot ID');
    }
    if (!const {'media', 'api'}.contains(purpose)) {
      throw const FormatException('Invalid domain slot purpose');
    }
    if (label.trim().isEmpty) {
      throw const FormatException('Invalid domain slot label');
    }
    if (maxHosts < 1 || maxHosts > 16) {
      throw const FormatException('Invalid domain slot maxHosts');
    }
    if (optInSetting != null &&
        !RegExp(r'^[a-zA-Z][a-zA-Z0-9_.-]{0,63}$').hasMatch(optInSetting!)) {
      throw const FormatException('Invalid domain slot optInSetting');
    }
    if (defaultHosts.length > 8) {
      throw const FormatException('Too many default hosts in domain slot');
    }
    for (final host in defaultHosts) {
      final normalized = SourceDomainHostValidator.normalizeAndValidate(
        host,
        allowWildcard: purpose == 'media',
      );
      if (normalized == null || normalized != host.toLowerCase()) {
        throw FormatException('Invalid default host in domain slot: $host');
      }
    }
  }

  factory SourceDomainSlot.fromJson(Map<String, dynamic> json) {
    final rawDefaults = json['defaultHosts'] as List? ?? const [];
    final allowCreds = json['allowCredentials'] == true;
    return SourceDomainSlot(
      id: '${json['id'] ?? ''}',
      purpose: '${json['purpose'] ?? ''}',
      label: '${json['label'] ?? ''}',
      labelKey: json['labelKey'] as String?,
      hint: json['hint'] as String?,
      hintKey: json['hintKey'] as String?,
      allowCredentials: allowCreds,
      requiresExplicitConfirm:
          allowCreds || json['requiresExplicitConfirm'] == true,
      optInSetting: json['optInSetting'] as String?,
      defaultHosts: List<String>.unmodifiable(
        rawDefaults.map((v) => '$v'),
      ),
      maxHosts: (json['maxHosts'] as num?)?.toInt() ?? 8,
    );
  }

  final String id;
  final String purpose;
  final String label;
  final String? labelKey;
  final String? hint;
  final String? hintKey;
  final bool allowCredentials;
  final bool requiresExplicitConfirm;
  final String? optInSetting;
  final List<String> defaultHosts;
  final int maxHosts;

  bool get allowsWildcard => purpose == 'media';

  bool isActiveForConfig(Map<String, dynamic> config) =>
      optInSetting == null || config[optInSetting] == true;

  String labelFor(PluginLocalization localization, String locale) =>
      localization.text(labelKey, locale: locale, fallback: label);

  String? hintFor(PluginLocalization localization, String locale) =>
      hint == null && hintKey == null
          ? null
          : localization.text(hintKey, locale: locale, fallback: hint ?? '');

  Map<String, dynamic> toJson() => {
    'id': id,
    'purpose': purpose,
    'label': label,
    if (labelKey != null) 'labelKey': labelKey,
    if (hint != null) 'hint': hint,
    if (hintKey != null) 'hintKey': hintKey,
    if (allowCredentials) 'allowCredentials': true,
    if (requiresExplicitConfirm) 'requiresExplicitConfirm': true,
    if (optInSetting != null) 'optInSetting': optInSetting,
    if (defaultHosts.isNotEmpty) 'defaultHosts': defaultHosts,
    if (maxHosts != 8) 'maxHosts': maxHosts,
  };
}

/// Per-instance user authorization binding one validated host (or wildcard for
/// media slots) to a declared [SourceDomainSlot].
class UserDomainGrant {
  const UserDomainGrant({
    required this.slotId,
    required this.host,
    this.allowCredentials = false,
    this.confirmedCredentials = false,
    this.grantedAt,
  });

  factory UserDomainGrant.fromJson(Map<String, dynamic> json) {
    final slotId = '${json['slotId'] ?? ''}'.trim();
    final rawHost = '${json['host'] ?? ''}'.trim();
    final normalized = SourceDomainHostValidator.normalizeAndValidate(
      rawHost,
      allowWildcard: true,
    );
    if (slotId.isEmpty || normalized == null) {
      throw const FormatException('Invalid user domain grant');
    }
    return UserDomainGrant(
      slotId: slotId,
      host: normalized,
      allowCredentials: json['allowCredentials'] == true,
      confirmedCredentials: json['confirmedCredentials'] == true,
      grantedAt: json['grantedAt'] as String?,
    );
  }

  final String slotId;
  final String host;
  final bool allowCredentials;
  final bool confirmedCredentials;
  final String? grantedAt;

  Map<String, dynamic> toJson() => {
    'slotId': slotId,
    'host': host,
    if (allowCredentials) 'allowCredentials': true,
    if (confirmedCredentials) 'confirmedCredentials': true,
    if (grantedAt != null) 'grantedAt': grantedAt,
  };
}

/// Result of host domain authorization check for an outgoing request URI.
enum SourceDomainAuthorizationKind { signedManifest, userGrantedSlot }

class SourceDomainAuthorization {
  const SourceDomainAuthorization({
    required this.kind,
    required this.allowCredentials,
    required this.allowRedirects,
    this.slotId,
  });

  static const signedManifest = SourceDomainAuthorization(
    kind: SourceDomainAuthorizationKind.signedManifest,
    allowCredentials: true,
    allowRedirects: true,
  );

  final SourceDomainAuthorizationKind kind;
  final bool allowCredentials;
  final bool allowRedirects;
  final String? slotId;

  bool get isUserSlot => kind == SourceDomainAuthorizationKind.userGrantedSlot;
}
