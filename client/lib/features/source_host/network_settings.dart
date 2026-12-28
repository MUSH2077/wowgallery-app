import 'settings_location.dart';
import 'settings_search_catalog.dart';
import 'settings_template.dart';
import '../../core/host_strings.dart';
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/design_tokens.dart';
import '../../core/network/system_proxy.dart';
import '../../core/preferences.dart';
import 'source_widgets.dart';
import '../../shared/widgets/wow_toast.dart';

class NetworkProbeResult {
  const NetworkProbeResult({
    required this.ok,
    required this.message,
    required this.elapsed,
    this.statusCode,
  });

  final bool ok;
  final String message;
  final Duration elapsed;
  final int? statusCode;
}

class NetworkProbeService {
  const NetworkProbeService();

  static final defaultTarget = Uri.https('app-api.pixiv.net', '/');
  Future<NetworkProbeResult> test({Uri? target}) async {
    final probeTarget = target ?? defaultTarget;
    final stopwatch = Stopwatch()..start();
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final request = await client.getUrl(probeTarget);
      request.headers.set(
        HttpHeaders.userAgentHeader,
        'WowGallery network probe',
      );
      final response = await request.close().timeout(
        const Duration(seconds: 12),
      );
      final status = response.statusCode;
      await response.drain<void>();
      return NetworkProbeResult(
        ok: status >= 200 && status < 500,
        message: ht('hProxyDnsAndTlsAreAvailableThe146', [status]),
        elapsed: stopwatch.elapsed,
        statusCode: status,
      );
    } on HandshakeException {
      return NetworkProbeResult(
        ok: false,
        message: ht('hTlsHandshakeFailedCheckProxyCertificatesOr711'),
        elapsed: stopwatch.elapsed,
      );
    } on SocketException catch (error) {
      final dns =
          error.osError?.errorCode == 7 || error.message.contains('host');
      return NetworkProbeResult(
        ok: false,
        message: dns
            ? ht('hDnsLookupFailed710')
            : ht('hProxyOrNetworkConnectionFailed148'),
        elapsed: stopwatch.elapsed,
      );
    } on TimeoutException {
      return NetworkProbeResult(
        ok: false,
        message: ht('hConnectionTimedOutCheckTheProxyAddress316'),
        elapsed: stopwatch.elapsed,
      );
    } catch (error) {
      return NetworkProbeResult(
        ok: false,
        message: ht('hNetworkTestFailedCheckConnectionSettings511'),
        elapsed: stopwatch.elapsed,
      );
    } finally {
      client.close(force: true);
    }
  }
}

final networkProbeProvider = Provider<NetworkProbeService>((ref) {
  return const NetworkProbeService();
});

class LocalNetworkSettingsView extends ConsumerStatefulWidget {
  const LocalNetworkSettingsView({super.key});

  @override
  ConsumerState<LocalNetworkSettingsView> createState() =>
      _LocalNetworkSettingsViewState();
}

class _LocalNetworkSettingsViewState
    extends ConsumerState<LocalNetworkSettingsView> {
  late final TextEditingController _host;
  late final TextEditingController _port;
  late final TextEditingController _exclusions;
  bool _testing = false;
  NetworkProbeResult? _result;

  @override
  void initState() {
    super.initState();
    final value = ref.read(localPreferencesProvider);
    _host = TextEditingController(text: value.manualProxyHost);
    _port = TextEditingController(text: '${value.manualProxyPort}');
    _exclusions = TextEditingController(text: value.proxyExclusions.join('\n'));
  }

  @override
  void dispose() {
    _host.dispose();
    _port.dispose();
    _exclusions.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final preferences = ref.watch(localPreferencesProvider);
    final tokens = WowDesignTokens.of(context);
    final modeHint = switch (preferences.proxyMode) {
      ProxyMode.system => ht('hUseTheCurrentAndroidNetworkProxyFor188'),
      ProxyMode.direct => ht('hIgnoreTheAndroidSystemProxyAndConnect244'),
      ProxyMode.manual => ht('hUseOnlyTheHttpProxyBelowProxy281'),
    };
    return SettingsPageBody(
      children: [
        SettingsGroup(
          ht('hNetworkAndProxy512'),
          footer: modeHint,
          children: [
            SettingAnchor(
              'app.dataSaver',
              child: settingsSwitchTile(
                key: const ValueKey('data-saver'),
                title: Text(HostStrings.messages.dataSaver),
                subtitle: Text(hostSetting('app.dataSaver').hint!),
                value: preferences.dataSaver,
                onChanged: (value) => _save(
                  ref
                      .read(localPreferencesProvider.notifier)
                      .change((current) => current.copyWith(dataSaver: value)),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: SettingAnchor(
                'app.proxyMode',
                child: SegmentedButton<ProxyMode>(
                  key: const Key('proxyModeSelector'),
                  segments: [
                    ButtonSegment(
                      value: ProxyMode.system,
                      label: Text(ht('hFollowSystem217')),
                    ),
                    ButtonSegment(
                      value: ProxyMode.direct,
                      label: Text(ht('hDirectConnection654')),
                    ),
                    ButtonSegment(
                      value: ProxyMode.manual,
                      label: Text(ht('hManual454')),
                    ),
                  ],
                  selected: {preferences.proxyMode},
                  onSelectionChanged: (value) => _setMode(value.single),
                ),
              ),
            ),
          ],
        ),
        if (preferences.proxyMode == ProxyMode.manual)
          SettingsGroup(
            ht('hManual454'),
            children: [
              Padding(
                padding: const EdgeInsets.all(WowDesignTokens.space16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SettingAnchor(
                      'app.proxyHost',
                      child: TextField(
                        key: const Key('manualProxyHost'),
                        controller: _host,
                        decoration: InputDecoration(
                          labelText: hostSettingTitle('app.proxyHost'),
                        ),
                      ),
                    ),
                    const SizedBox(height: WowDesignTokens.space12),
                    SettingAnchor(
                      'app.proxyPort',
                      child: TextField(
                        key: const Key('manualProxyPort'),
                        controller: _port,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                          labelText: hostSettingTitle('app.proxyPort'),
                        ),
                      ),
                    ),
                    const SizedBox(height: WowDesignTokens.space12),
                    SettingAnchor(
                      'app.proxyExclusions',
                      child: TextField(
                        controller: _exclusions,
                        minLines: 2,
                        maxLines: 5,
                        decoration: InputDecoration(
                          labelText: hostSettingTitle('app.proxyExclusions'),
                          hintText: ht('hOneDomainPerLineForExampleLocal346'),
                        ),
                      ),
                    ),
                    const SizedBox(height: WowDesignTokens.space16),
                    FilledButton.icon(
                      onPressed: _saveManual,
                      icon: const Icon(Icons.save_outlined),
                      label: Text(ht('hSaveAndApply45')),
                    ),
                  ],
                ),
              ),
            ],
          ),
        SettingsGroup(
          hostSettingTitle('app.proxyTest'),
          children: [
            Padding(
              padding: const EdgeInsets.all(WowDesignTokens.space16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SettingAnchor(
                    'app.proxyTest',
                    child: FilledButton.tonalIcon(
                      key: const Key('proxyConnectionTest'),
                      onPressed: _testing ? null : _test,
                      icon: _testing
                          ? const SizedBox.square(
                              dimension: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.network_check),
                      label: Text(
                        _testing
                            ? ht('hTesting646')
                            : hostSettingTitle('app.proxyTest'),
                      ),
                    ),
                  ),
                  const SizedBox(height: WowDesignTokens.space8),
                  Center(
                    child: Text(
                      NetworkProbeService.defaultTarget.host,
                      style: Theme.of(
                        context,
                      ).textTheme.bodySmall?.copyWith(color: tokens.muted),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        if (_result != null)
          SettingsStatusBanner(
            tone: _result!.ok
                ? SettingsBannerTone.success
                : SettingsBannerTone.danger,
            title: _result!.ok
                ? ht('hConnectionAvailable319')
                : ht('hConnectionFailed317'),
            message: ht('hElapsedMs2', [
              _result!.message,
              _result!.elapsed.inMilliseconds,
            ]),
          ),
      ],
    );
  }

  Future<void> _setMode(ProxyMode mode) async {
    await _save(
      ref
          .read(localPreferencesProvider.notifier)
          .change((current) => current.copyWith(proxyMode: mode)),
    );
  }

  Future<void> _saveManual() async {
    final host = _host.text.trim();
    final port = int.tryParse(_port.text.trim());
    if (host.isEmpty || port == null || port < 1 || port > 65535) {
      _notify(ht('hEnterAValidProxyHostAndPort387'));
      return;
    }
    final exclusions = _exclusions.text
        .split(RegExp(r'[\r\n,]+'))
        .map((item) => item.trim())
        .where((item) => item.isNotEmpty)
        .toList();
    final saved = await _save(
      ref
          .read(localPreferencesProvider.notifier)
          .change(
            (current) => current.copyWith(
              proxyMode: ProxyMode.manual,
              manualProxyHost: host,
              manualProxyPort: port,
              proxyExclusions: exclusions,
            ),
          ),
    );
    if (saved) _notify(ht('hProxySettingsAppliedToApiRequestsAnd149'));
  }

  Future<bool> _save(Future<void> write) async {
    try {
      await write;
      return true;
    } catch (error) {
      if (mounted) _notify(sourceError(error));
      return false;
    }
  }

  Future<void> _test() async {
    setState(() {
      _testing = true;
      _result = null;
    });
    final result = await ref.read(networkProbeProvider).test();
    if (mounted) {
      setState(() {
        _testing = false;
        _result = result;
      });
    }
  }

  void _notify(String message) {
    showWowToast(context, message);
  }
}
