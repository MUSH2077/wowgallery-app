import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/host_strings.dart';
import '../../plugins/plugin_runtime.dart';
import '../../plugins/source_auth.dart';
import '../../plugins/source_login_automation.dart';
import 'source_widgets.dart';

/// The plugin owns the protocol and credentials; the host renders a bounded flow.
class SourceQrLogin extends ConsumerStatefulWidget {
  const SourceQrLogin(this.instanceId, this.flow, {super.key});
  final String instanceId;
  final Map<String, dynamic> flow;
  @override
  ConsumerState<SourceQrLogin> createState() => _SourceQrLoginState();
}

class _SourceQrLoginState extends ConsumerState<SourceQrLogin>
    with WidgetsBindingObserver {
  final _cancellation = PluginCancellation();
  late final SourceLoginLease _lease;
  late Map<String, dynamic> _flow = widget.flow;
  Timer? _timer;
  SourceAuthentication? _authentication;
  DateTime? _expires;
  Object? _error;
  String? _status;
  bool _busy = false, _ready = false, _foreground = true, _expired = false;

  @override
  void initState() {
    super.initState();
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _foreground = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    WidgetsBinding.instance.addObserver(this);
    _lease = SourceLoginLease(
      onReplaced: () {
        _cancellation.cancel();
        _timer?.cancel();
      },
    );
    unawaited(_start());
  }

  Future<void> _validate() async {
    _cancellation.check();
    _lease.check();
    final registry = _authentication!.registry;
    final source = await registry.package(
      registry.store.find(widget.instanceId).pluginId,
    );
    _cancellation.check();
    _lease.check();
    if (!source.manifest.permissions.contains('auth') ||
        !source.manifest.requiredHostCapabilities.contains('auth.qr') ||
        _flow['_hostLoginContext'] !=
            registry.browseSessionContext(widget.instanceId) ||
        _flow['_hostCredentialRevision'] !=
            registry.store.secrets.revision(widget.instanceId)) {
      throw const PluginExecutionException('账号已变化，请重新加载', code: 'auth_changed');
    }
    final uri = Uri.tryParse('${_flow['url']}');
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.port != 443 ||
        uri.userInfo.isNotEmpty) {
      throw const PluginExecutionException('来源请求地址无效', code: 'permission');
    }
    registry.bridge.checkUri(
      source.manifest,
      registry.store.find(widget.instanceId),
      uri,
    );
    if (_flow['kind'] != 'qr' ||
        _flow['token'] is! String ||
        '${_flow['token']}'.isEmpty ||
        '${_flow['token']}'.length > 512 ||
        _flow['method'] is! String) {
      throw const FormatException('Invalid QR login flow');
    }
  }

  Future<void> _start() async {
    try {
      _authentication = await ref.read(sourceAuthenticationProvider.future);
      await _validate();
      _expires = DateTime.now().add(
        Duration(
          seconds: ((_flow['expiresIn'] as num?)?.toInt() ?? 180).clamp(
            30,
            600,
          ),
        ),
      );
      if (!mounted) return;
      setState(() => _ready = true);
      unawaited(_poll());
    } catch (error) {
      if (mounted) setState(() => _error = error);
    }
  }

  Future<void> _poll() async {
    if (_busy || !_foreground || !_ready || !mounted) return;
    _timer?.cancel();
    _busy = true;
    try {
      await _validate();
      if (DateTime.now().isAfter(_expires!)) {
        setState(() {
          _expired = true;
          _status = null;
        });
        return;
      }
      final result = await _authentication!.complete(widget.instanceId, _flow, {
        'method': _flow['method'],
        'token': _flow['token'],
      }, cancellation: _cancellation);
      if (result['ok'] != true) {
        throw const FormatException('Login was not confirmed');
      }
      // A verified commit changes the credential revision; never check the old
      // revision or poll again after this success.
      _timer?.cancel();
      if (mounted && _lease.isCurrent) Navigator.pop(context);
    } catch (error) {
      if (!mounted || _cancellation.isCancelled || !_lease.isCurrent) return;
      final pending =
          error is PluginExecutionException &&
          ['auth_pending', 'auth_scanned'].contains(error.code);
      setState(() {
        _error = pending ? null : error;
        _status = pending ? sourceError(error) : null;
        _expired =
            error is PluginExecutionException && error.code == 'auth_expired';
      });
      if (pending && _foreground) {
        _timer = Timer(const Duration(seconds: 2), () => unawaited(_poll()));
      }
    } finally {
      _busy = false;
    }
  }

  Future<void> _refresh() async {
    if (_busy) return;
    _busy = true;
    try {
      await _validate();
      final next = await _authentication!.begin(
        widget.instanceId,
        method: '${_flow['method']}',
        cancellation: _cancellation,
      );
      if (!mounted || !_lease.isCurrent) return;
      _flow = next;
      _error = null;
      _status = null;
      _expired = false;
      await _start();
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      _busy = false;
    }
    if (_error == null) unawaited(_poll());
  }

  Future<void> _open() async {
    try {
      await _validate();
      await launchUrl(
        Uri.parse('${_flow['url']}'),
        mode: LaunchMode.externalApplication,
      );
    } catch (error) {
      if (mounted) setState(() => _error = error);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (!_foreground) {
      _timer?.cancel();
    } else if (_error == null && !_expired) {
      unawaited(_poll());
    }
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(
          '${_authentication?.registry.presentUi(widget.instanceId, _flow)['label'] ?? ht('hSignIn170')}',
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Text(ht('hQrLoginHint')),
          const SizedBox(height: 20),
          if (_ready && !_expired)
            Center(
              child: Semantics(
                label: ht('hQrLoginCode'),
                image: true,
                child: Container(
                  color: Colors.white,
                  padding: const EdgeInsets.all(12),
                  child: QrImageView(
                    data: '${_flow['url']}',
                    size: 220,
                    backgroundColor: Colors.white,
                  ),
                ),
              ),
            ),
          if (!_ready && _error == null)
            const Center(child: CircularProgressIndicator()),
          if (_expired) Text(ht('hQrLoginExpired')),
          if (_status != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Text(_status!, textAlign: TextAlign.center),
            ),
          if (_error != null) Text(sourceError(_error!)),
          if (_ready && !_expired)
            OutlinedButton.icon(
              onPressed: _open,
              icon: const Icon(Icons.open_in_new),
              label: Text(ht('hQrLoginOpen')),
            ),
          if (_error != null && !_expired)
            TextButton(onPressed: _poll, child: Text(ht('hRetry659'))),
          if (_ready)
            TextButton(onPressed: _refresh, child: Text(ht('hQrLoginRefresh'))),
        ],
      ),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _cancellation.cancel();
    _lease.release();
    super.dispose();
  }
}
