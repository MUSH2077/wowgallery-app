import 'dart:convert';

/// These are test prerequisites, not application network settings.
enum QaNetworkRequirement { offline, internet, wifiInternet, wifiServiceProbe }

/// Only an active default network counts; histories and other networks do not.
/// AOSP's human-readable format is treated as unsupported when ambiguous.
class QaNetworkSnapshot {
  QaNetworkSnapshot._(
    this.observed,
    this.activeNetwork,
    List<String> transports,
    Set<String> capabilities,
    this.reason,
  ) : transports = List.unmodifiable(transports),
      capabilities = Set.unmodifiable(capabilities);

  factory QaNetworkSnapshot.unavailable(String reason) =>
      QaNetworkSnapshot._(false, null, const [], const {}, reason);

  factory QaNetworkSnapshot.parse(String dump) {
    if (utf8.encode(dump).length > 1024 * 1024) {
      return QaNetworkSnapshot.unavailable('response_too_large');
    }
    final text = dump.replaceAll('\r\n', '\n');
    final defaults = RegExp(
      r'^Active default network: (none|[0-9]+)\s*$',
      multiLine: true,
    ).allMatches(text).toList();
    if (defaults.length != 1) {
      return QaNetworkSnapshot.unavailable('unsupported_format');
    }
    final value = defaults.single.group(1)!;
    if (value == 'none') {
      return QaNetworkSnapshot._(
        true,
        null,
        const [],
        const {},
        'no_default_network',
      );
    }
    final active = int.tryParse(value);
    final section = text.indexOf('Current Networks:\n');
    if (active == null || active <= 0 || section < 0) {
      return QaNetworkSnapshot.unavailable('unsupported_format');
    }
    final lines = const LineSplitter().convert(text.substring(section));
    final agents = <String>[];
    for (final line in lines.skip(1)) {
      if (RegExp(r'^\S').hasMatch(line)) break;
      if (line.trimLeft().startsWith('NetworkAgentInfo{') &&
          RegExp('\\bnetwork\\{$active\\}').hasMatch(line)) {
        agents.add(line);
      }
    }
    if (agents.length != 1) {
      return QaNetworkSnapshot.unavailable('unsupported_format');
    }
    final fields = RegExp(r'\bnc\{\[(.*?)\]\}')
        .allMatches(agents.single)
        .toList();
    final nc = fields.length == 1 ? fields.single.group(1) : null;
    final transportFields = nc == null
        ? null
        : RegExp(r'\bTransports:\s*([A-Z_]+(?:\|[A-Z_]+)*)')
              .allMatches(nc)
              .toList();
    final capabilityFields = nc == null
        ? null
        : RegExp(r'\bCapabilities:\s*([A-Z0-9_]+(?:&[A-Z0-9_]+)*)')
              .allMatches(nc)
              .toList();
    final transports = transportFields?.length == 1
        ? transportFields!.single.group(1)
        : null;
    final caps = capabilityFields?.length == 1
        ? capabilityFields!.single.group(1)
        : null;
    if (transports == null || caps == null) {
      return QaNetworkSnapshot.unavailable('unsupported_format');
    }
    const known = {
      'CELLULAR',
      'WIFI',
      'BLUETOOTH',
      'ETHERNET',
      'VPN',
      'WIFI_AWARE',
      'LOWPAN',
      'TEST',
      'USB',
      'THREAD',
      'SATELLITE',
    };
    return QaNetworkSnapshot._(
      true,
      active,
      transports
          .split('|')
          .map((t) => known.contains(t) ? t : 'OTHER')
          .toSet()
          .toList(),
      caps.split('&').toSet(),
      null,
    );
  }

  final bool observed;
  final int? activeNetwork;
  final List<String> transports;
  final Set<String> capabilities;
  final String? reason;

  String? rejection(QaNetworkRequirement requirement) {
    if (requirement == QaNetworkRequirement.offline) return null;
    if (!observed || activeNetwork == null) return reason;
    if (capabilities.contains('CAPTIVE_PORTAL')) return 'captive_portal';
    if (!capabilities.contains('INTERNET') ||
        (requirement != QaNetworkRequirement.wifiServiceProbe &&
            !capabilities.contains('VALIDATED'))) {
      return 'internet_not_validated';
    }
    if (!capabilities.contains('NOT_SUSPENDED')) return 'network_suspended';
    if ({
          QaNetworkRequirement.wifiInternet,
          QaNetworkRequirement.wifiServiceProbe,
        }.contains(requirement) &&
        !transports.contains('WIFI')) {
      return 'wifi_not_verified';
    }
    return null;
  }

  Map<String, Object?> evidence(QaNetworkRequirement requirement) => {
    'observedAtUtc': DateTime.now().toUtc().toIso8601String(),
    'requirement': requirement.name,
    'observed': observed,
    'activeDefaultNetwork': activeNetwork,
    'transports': transports,
    for (final cap in [
      'INTERNET',
      'VALIDATED',
      'CAPTIVE_PORTAL',
      'NOT_SUSPENDED',
    ])
      cap: observed && activeNetwork != null
          ? capabilities.contains(cap)
          : null,
    'reason': rejection(requirement) ?? reason,
    'passed': rejection(requirement) == null,
    'serviceReachabilityVerified': false,
    'serviceProbeRequired':
        requirement == QaNetworkRequirement.wifiServiceProbe,
  };
}
