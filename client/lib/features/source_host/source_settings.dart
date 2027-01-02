import '../../shared/widgets/wow_containers.dart';
import '../../core/haptics.dart';
import 'package:wowgallery/plugins/source_browse_policy.dart';
import 'source_identity_icon.dart';
import 'source_appearance_settings.dart';
import 'gallery_settings_body.dart';
import 'gallery_card_fields.dart';
import 'source_user_backup_settings.dart';
import 'mixed_creator_settings.dart';
import '../../core/error_message.dart';
import '../../core/host_strings.dart';
import '../../core/design_tokens.dart';
import 'host_action_theme.dart';
import '../../shared/widgets/wow_interactive_button.dart';
import '../../shared/widgets/wow_toast.dart';
import 'source_branding.dart' show sourceContrast;
import '../../core/localization.dart';
import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';
import '../../plugins/source_registry.dart';
import '../../plugins/source_auth.dart';
import '../../plugins/source_login_automation.dart';
import '../../plugins/source_login_capture.dart';
import '../../plugins/plugin_runtime.dart';
import '../../plugins/source_downloads.dart';
import '../../plugins/host_bridge.dart';
import 'source_widgets.dart';
import 'host_library_actions.dart';
import 'web_manga.dart';
import 'browsing_experience_editor.dart';
import 'source_capability_settings.dart';
import 'source_default_home_settings.dart';
import 'source_bottom_bar_editor.dart';
import '../../shared/widgets/wow_motion_kit.dart';
import 'video_settings.dart';
import 'gallery_controls.dart';
import 'gallery_actions.dart';
import 'settings_template.dart';
import 'settings_search.dart' show sourceSettingsSearchHeroTag;
import 'settings_summary.dart';
import 'settings_location.dart';
import '../../shared/widgets/wow_components.dart';
import 'settings_search_catalog.dart';
import 'source_qr_login.dart';
import 'source_plugin_version.dart';

class SourceSettingsSnapshot {
  factory SourceSettingsSnapshot.capture(
    SourceRegistry registry,
    String instanceId,
  ) {
    final metadata = registry.store.metadata(instanceId);
    if (metadata == null) {
      throw PluginExecutionException(
        ht('rAccountChangedReload647'),
        code: 'auth_changed',
      );
    }
    return SourceSettingsSnapshot._(
      registry,
      instanceId,
      metadata,
      registry.accountVersion(instanceId),
      registry.packages.activationContext(metadata.pluginId),
      registry.cachedDescription(instanceId),
    );
  }
  const SourceSettingsSnapshot._(
    this.registry,
    this.instanceId,
    this.metadata,
    this.account,
    this.activation,
    this.description,
  );
  final SourceRegistry registry;
  final String instanceId;
  final ({
    String name,
    String pluginId,
    bool enabled,
    String configurationJson,
    SourcePluginRole role,
  })
  metadata;
  final int account;
  final String activation;
  final SourceDescription? description;
  bool matches(SourceRegistry? current) {
    if (!identical(current, registry)) return false;
    final now = registry.store.metadata(instanceId);
    return now != null &&
        now.pluginId == metadata.pluginId &&
        now.role == metadata.role &&
        now.enabled == metadata.enabled &&
        now.configurationJson == metadata.configurationJson &&
        account == registry.accountVersion(instanceId) &&
        activation == registry.packages.activationContext(now.pluginId) &&
        identical(description, registry.cachedDescription(instanceId));
  }
}

class SourceSettings extends ConsumerStatefulWidget {
  const SourceSettings(
    this.instanceId, {
    this.section,
    this.localMetadataOnly = false,
    this.initialSnapshot,
    super.key,
  });
  final String instanceId;
  final String? section;
  final bool localMetadataOnly;
  final SourceSettingsSnapshot? initialSnapshot;
  @override
  ConsumerState<SourceSettings> createState() => _SourceSettingsState();
}

class _SourceSettingsState extends ConsumerState<SourceSettings> {
  SourceRegistry? _registry;
  SourceDescription? _description;
  SourceDescription? _navigationDescription;
  int _navigationGeneration = 0;
  Object? _error;
  final Map<String, TextEditingController> _text = {};
  final Map<String, dynamic> _values = {};
  final _searchController = TextEditingController();
  String _searchQuery = '';
  bool _busy = false;
  bool _initialSnapshotAccepted = false;
  String? _notice;
  String? _verifiedAccountLabel, _storedAccountName;
  bool _authorized = false, _hasSavedFields = false, _needsLogin = false;
  final _loginCancellation = PluginCancellation();
  String get _accountLabel => _needsLogin
      ? ht('hOpsSignInRequired')
      : _verifiedAccountLabel ??
            _description?.auth.data['statusLabel'] as String? ??
            _storedAccountName ??
            (_authorized ? ht('hAuthorizationSaved574') : ht('hSignedOut513'));
  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final registry = await ref.read(sourceRegistryProvider.future);
      if (!mounted) return;
      final instance = registry.store.find(widget.instanceId);
      final snapshot = widget.localMetadataOnly
          ? SourceSettingsSnapshot.capture(registry, instance.id)
          : null;
      void checkSnapshot() {
        if (!widget.localMetadataOnly) return;
        final current = ref.read(sourceRegistryProvider).asData?.value;
        if (snapshot?.matches(current) != true ||
            !_initialSnapshotAccepted &&
                widget.initialSnapshot != null &&
                !widget.initialSnapshot!.matches(current)) {
          throw PluginExecutionException(
            ht('rAccountChangedReload647'),
            code: 'auth_changed',
          );
        }
      }

      Future<SourceDescription> localDescription() async {
        final cached = registry.cachedDescription(instance.id);
        if (cached != null) return cached;
        try {
          return await registry.localSpecification(instance.id);
        } on PluginExecutionException catch (error) {
          if (!mounted) rethrow;
          checkSnapshot();
          if (error.code != 'auth_changed') rethrow;
          // A same-account renewal can invalidate a local declaration. Read it
          // once more with fresh credentials; account/config/plugin changes
          // still fail the binding check above and every declaration's guards.
          return registry.localSpecification(instance.id);
        }
      }

      checkSnapshot();
      final description = widget.localMetadataOnly
          ? await localDescription()
          : await registry.specification(instance.id);
      if (!mounted) return;
      checkSnapshot();
      _values.addAll(instance.config);
      _text.putIfAbsent(
        '_name',
        () => TextEditingController(text: instance.name),
      );
      for (final field in description.settings.fields) {
        final key = '${field['key']}';
        final type = field['type'];
        final secret = field['secret'] == true;
        final value = secret
            ? await registry.store.secrets.read(instance.id, key)
            : instance.config[key] ?? field['default'];
        if (!mounted) return;
        checkSnapshot();
        if (type == 'boolean') {
          _values[key] = value == true || value == 'true';
        } else if (type == 'multiselect') {
          _values[key] = _normalizeStringList(value);
        } else if (type == 'tags') {
          _values[key] = _normalizeStringList(value);
        } else if (type == 'slider') {
          final minVal = (field['min'] as num? ?? 0).toDouble();
          final maxVal = (field['max'] as num? ?? 100).toDouble();
          final parsed = value is num
              ? value.toDouble()
              : double.tryParse('$value') ?? minVal;
          _values[key] = parsed.clamp(minVal, maxVal);
        } else {
          _values[key] = value;
        }
        _text.putIfAbsent(
          key,
          () => TextEditingController(
            text: type == 'tags' || value == null ? '' : '$value',
          ),
        );
      }
      final account = await registry.accountSummary(instance.id, description);
      if (mounted) {
        checkSnapshot();
        setState(() {
          _initialSnapshotAccepted = true;
          _storedAccountName = account.name.isNotEmpty ? account.name : null;
          _authorized = account.configured;
          _hasSavedFields = account.hasSavedFields;
          _needsLogin = account.state == SourceAccountState.needsLogin;
          _registry = registry;
          _description = description;
          if (widget.localMetadataOnly) _navigationDescription = description;
          _error = null;
        });
        if (!widget.localMetadataOnly) unawaited(_refreshNavigation());
      }
    } catch (error) {
      if (mounted) {
        setState(() => _error = error);
      }
    }
  }

  static List<String> _normalizeStringList(dynamic raw) {
    if (raw is List) {
      return raw
          .map((item) => '$item'.trim())
          .where((item) => item.isNotEmpty)
          .toSet()
          .toList();
    }
    if (raw is String && raw.trim().isNotEmpty) {
      return raw
          .split(RegExp(r'[,，\n]'))
          .map((item) => item.trim())
          .where((item) => item.isNotEmpty)
          .toSet()
          .toList();
    }
    return <String>[];
  }

  Future<void> _save() async {
    final registry = _registry!;
    final instance = registry.store.find(widget.instanceId);
    final config = {...instance.config};
    final secrets = <String, String?>{};
    var accessChanged = false;
    var configChanged = false;
    dynamic normalized(Map<String, dynamic> field, dynamic value) {
      final type = field['type'];
      if (type == 'boolean') return value == true || value == 'true';
      if (type == 'select') return value;
      if (type == 'multiselect') return jsonEncode(_normalizeStringList(value));
      if (type == 'tags') {
        final list = _normalizeStringList(value);
        return field['valueFormat'] == 'csv'
            ? list.join(', ')
            : jsonEncode(list);
      }
      if (type == 'slider') {
        final numVal = value is num
            ? value
            : double.tryParse('$value') ?? (field['min'] as num? ?? 0);
        return field['integer'] == true ? numVal.round() : numVal.toDouble();
      }
      return value == null ? '' : '$value'.trim();
    }

    for (final field in _sectionFields) {
      final key = '${field['key']}';
      final type = field['type'];
      dynamic value;
      if (type == 'boolean') {
        value = _values[key] == true;
      } else if (type == 'select') {
        value = _values[key];
      } else if (type == 'multiselect') {
        value = _normalizeStringList(_values[key]);
      } else if (type == 'tags') {
        final pending = _text[key]?.text.trim() ?? '';
        final combined = {
          ..._normalizeStringList(_values[key]),
          if (pending.isNotEmpty) ..._normalizeStringList(pending),
        }.toList();
        _values[key] = combined;
        _text[key]?.clear();
        value = field['valueFormat'] == 'csv' ? combined.join(', ') : combined;
      } else if (type == 'slider') {
        final numVal = (_values[key] as num?) ?? (field['min'] as num? ?? 0);
        value = field['integer'] == true ? numVal.round() : numVal.toDouble();
      } else {
        value = _text[key]!.text.trim();
      }
      if (field['secret'] == true) {
        final saved = '$value'.isEmpty ? null : '$value';
        final old = await registry.store.secrets.read(instance.id, key);
        if (normalized(field, saved) != normalized(field, old)) {
          secrets[key] = saved;
          accessChanged = true;
        }
      } else if (value != null) {
        if (normalized(field, value) !=
            normalized(field, instance.config[key] ?? field['default'])) {
          configChanged = true;
          if (['account', 'connection'].contains(_group(field))) {
            accessChanged = true;
          }
          config[key] = value;
        }
      }
    }
    if (configChanged || accessChanged) {
      await registry.invalidateAccount(
        instance.id,
        revokeFavoriteCovers: accessChanged,
      );
    }
    if (accessChanged) _verifiedAccountLabel = null;
    for (final entry in secrets.entries) {
      if (entry.value == null) {
        await registry.store.secrets.delete(instance.id, entry.key);
      } else {
        await registry.store.secrets.write(
          instance.id,
          entry.key,
          entry.value!,
        );
      }
    }
    await registry.store.save(
      instance.copyWith(
        name:
            widget.section != 'advanced' || _text['_name']!.text.trim().isEmpty
            ? instance.name
            : _text['_name']!.text.trim(),
        config: config,
      ),
    );
    if (configChanged || accessChanged) {
      registry.invalidateMedia();
      ref.invalidate(sourceDescriptionProvider(widget.instanceId));
    }
  }

  Future<void> _refreshNavigation() async {
    final generation = ++_navigationGeneration;
    final registry = _registry;
    if (registry == null) return;
    try {
      final value = await registry.describe(
        registry.store.find(widget.instanceId),
      );
      await _accountStatus(value, generation);
      if (mounted && generation == _navigationGeneration) {
        setState(() {
          _navigationDescription = value;
          _description = value;
        });
      }
    } catch (error) {
      // Configuration remains usable offline or after authentication expires.
      if (mounted && generation == _navigationGeneration) {
        setState(
          () => _notice = ht('hBrowsingDestinationNotLoaded328', [
            sourceError(error),
          ]),
        );
        setState(
          () => _navigationDescription = SourceDescription.fromJson({
            'navigation': {
              'destinations': [
                {
                  'id': 'settings',
                  'label': ht('hSettings433'),
                  'kind': 'settings',
                },
              ],
            },
          }),
        );
      }
    }
  }

  Future<void> _accountStatus(
    SourceDescription description,
    int generation,
  ) async {
    final registry = _registry!;
    final account = await registry.accountSummary(
      widget.instanceId,
      description,
    );
    if (!mounted || generation != _navigationGeneration) return;
    _storedAccountName = account.name.isNotEmpty ? account.name : null;
    _authorized = account.configured;
    _hasSavedFields = account.hasSavedFields;
    _needsLogin = account.state == SourceAccountState.needsLogin;
  }

  Future<void> _refreshAccountLabel() async {
    final generation = ++_navigationGeneration;
    final registry = _registry!;
    final description = await registry.describe(
      registry.store.find(widget.instanceId),
    );
    await _accountStatus(description, generation);
    if (mounted && generation == _navigationGeneration) {
      setState(() {
        _description = description;
        _navigationDescription = description;
      });
    }
  }

  Future<void> _run(
    Future<void> Function() action, {
    bool announce = true,
  }) async {
    setState(() {
      ++_navigationGeneration;
      _busy = true;
      _notice = null;
    });
    try {
      await action();
      await _refreshAccountLabel();
      if (widget.section != 'account') unawaited(_refreshNavigation());
      if (mounted && announce) {
        showWowToast(context, ht('hCompleted589'), tone: WowToastTone.success);
      }
    } catch (error) {
      if (mounted) {
        showWowToast(context, sourceError(error), tone: WowToastTone.error);
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _login({String? method}) async {
    await _save();
    await _refreshAccountLabel();
    final descriptor = _description!;
    if (descriptor.auth.kind == 'form' && method == null) {
      final fields = jsonMaps(descriptor.auth.data['fields']);
      if (fields.isEmpty) {
        if (mounted) {
          showWowToast(
            context,
            ht('hConfigurationSavedYouCanReturnToSource361'),
            tone: WowToastTone.success,
          );
        }
        return;
      }
      if (!mounted) return;
      final id = widget.instanceId;
      final registry = _registry!;
      final session = registry.browseSessionContext(id);
      final revision = registry.store.secrets.revision(id);
      final params = await showSettingsFormSheet(
        context: context,
        title: '${descriptor.auth.data['label'] ?? ht('hSignIn170')}',
        fields: fields,
        submitLabel: ht('hSignIn170'),
        present: () => descriptor.auth.data,
      );
      if (params != null && mounted) {
        final auth = await ref.read(sourceAuthenticationProvider.future);
        if (!mounted ||
            id != widget.instanceId ||
            registry != auth.registry ||
            session != registry.browseSessionContext(id) ||
            revision != registry.store.secrets.revision(id)) {
          return;
        }
        final flow = await auth.begin(id, cancellation: _loginCancellation);
        if (!mounted || flow['kind'] == 'completed') return;
        await auth.complete(id, flow, params, cancellation: _loginCancellation);
      }
      return;
    }
    final authentication = await ref.read(sourceAuthenticationProvider.future);
    if (!mounted) return;
    final result = await authentication.begin(
      widget.instanceId,
      method: method,
      cancellation: _loginCancellation,
    );
    if (!mounted) return;
    if (result['kind'] == 'form') {
      final params = await showSettingsFormSheet(
        context: context,
        title: '${result['label'] ?? ht('hSignIn170')}',
        fields: jsonMaps(result['fields']),
        submitLabel: ht('hSignIn170'),
        present: () => _registry!.presentUi(widget.instanceId, result),
      );
      if (params != null && mounted) {
        await authentication.complete(
          widget.instanceId,
          result,
          params,
          cancellation: _loginCancellation,
        );
      }
    } else if (result['kind'] == 'qr') {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => SourceQrLogin(widget.instanceId, result),
        ),
      );
    } else if (result['url'] != null) {
      try {
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (context) => SourceLogin(widget.instanceId, result),
          ),
        );
      } finally {
        await authentication.cancelBrowser(result);
      }
    }
  }

  Future<void> _directory(String key) async {
    final value = await const MethodChannel(
      'io.wowgallery.wowgallery/source_platform',
    ).invokeMethod<String>('chooseDirectory');
    if (value != null && mounted) {
      setState(() => _text[key]!.text = value);
    }
  }

  Future<void> _authForm(Map<String, dynamic> form) async {
    final id = widget.instanceId;
    final registry = _registry!;
    final session = registry.browseSessionContext(id);
    final values = await showSettingsFormSheet(
      context: context,
      title: '${form['label']}',
      fields: jsonMaps(form['fields']),
      submitLabel: ht('hSubmit478'),
      present: () => _registry!.presentUi(widget.instanceId, form),
    );
    if (values != null &&
        mounted &&
        widget.instanceId == id &&
        identical(registry, _registry) &&
        session == registry.browseSessionContext(id)) {
      await registry.call(id, '${form['operation']}', values);
    }
  }

  @override
  void dispose() {
    // The browser reports its own account state after returning from settings.
    hideWowToast(owner: context);
    _searchController.dispose();
    _loginCancellation.cancel();
    for (final text in _text.values) {
      text.dispose();
    }
    super.dispose();
  }

  bool get _deviceAuthorization => _description?.auth.kind == 'permission';
  String _sectionTitle(String key) => key == 'mixed'
      ? ht('hMixedDisplay')
      : SourceSettingsTemplate.sectionTitle(key, _description);

  String _group(Map<String, dynamic> field) => sourceSettingGroup(field);
  List<Map<String, dynamic>> get _sectionFields => _description!.settings.fields
      .where((field) => _group(field) == widget.section)
      .toList();

  Future<void> _open(String page) async {
    if (page == 'video') {
      final catalogSettingsAvailable = hasCatalogVideoSettings(_description);
      await Navigator.of(context).push(
        wowBidirectionalRoute<void>(
          reducedMotion: MediaQuery.disableAnimationsOf(context),
          builder: (_) => VideoSettings(
            _registry!,
            instanceId: widget.instanceId,
            initialCatalogSettingsAvailable: catalogSettingsAvailable,
          ),
        ),
      );
      return;
    }
    await Navigator.of(context).push(
      wowBidirectionalRoute<void>(
        reducedMotion: MediaQuery.disableAnimationsOf(context),
        builder: (_) => SourceSettings(
          widget.instanceId,
          section: page,
          localMetadataOnly: widget.localMetadataOnly,
        ),
      ),
    );
    if (mounted) await _load();
  }

  Widget _field(Map<String, dynamic> field) =>
      SettingAnchor('field:${field['key']}', child: _fieldControl(field));

  Widget _fieldControl(Map<String, dynamic> field) {
    final key = '${field['key']}';
    final labels = settingFieldLabels(
      field,
      _registry!.messageCatalogs[_registry!.store
          .find(widget.instanceId)
          .pluginId],
      Localizations.localeOf(context).languageCode == 'zh' ? 'zh-Hans' : 'en',
    );
    final label = labels.first;
    final hint = labels.length > 1 ? labels[1] : null;
    if (field['type'] == 'boolean') {
      return settingsSwitchTile(
        title: Text(label),
        subtitle: hint == null ? null : Text(hint),
        value: _values[key] == true,
        onChanged: _busy ? null : (v) => setState(() => _values[key] = v),
      );
    }
    if (field['type'] == 'select') {
      final options = jsonMaps(field['options']);
      return DropdownButtonFormField<String>(
        itemHeight: null,
        initialValue: options.any((o) => '${o['value']}' == '${_values[key]}')
            ? '${_values[key]}'
            : null,
        isExpanded: true,
        decoration: InputDecoration(
          labelText: label,
          helperText: hint,
          helperMaxLines: 4,
        ),
        items: [
          for (final o in options)
            DropdownMenuItem(
              value: '${o['value']}',
              child: Text('${o['label']}'),
            ),
        ],
        onChanged: _busy ? null : (v) => setState(() => _values[key] = v),
      );
    }
    if (field['type'] == 'multiselect') {
      final options = jsonMaps(field['options']);
      final selected = _normalizeStringList(_values[key]);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: Theme.of(context).textTheme.titleSmall),
          if (hint != null) ...[
            const SizedBox(height: 4),
            Text(
              hint,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final option in options)
                FilterChip(
                  label: Text('${option['label'] ?? option['value']}'),
                  selected: selected.contains('${option['value']}'),
                  onSelected: _busy
                      ? null
                      : (checked) {
                          final next = [...selected];
                          final val = '${option['value']}';
                          if (checked) {
                            if (!next.contains(val)) next.add(val);
                          } else {
                            if (field['allowEmpty'] == true ||
                                next.length > 1) {
                              next.remove(val);
                            }
                          }
                          setState(() => _values[key] = next);
                        },
                ),
            ],
          ),
        ],
      );
    }
    if (field['type'] == 'slider') {
      final minVal = (field['min'] as num? ?? 0).toDouble();
      final maxVal = (field['max'] as num? ?? 100).toDouble();
      final step = (field['step'] as num?)?.toDouble();
      final integer = field['integer'] == true;
      final divisions =
          (field['divisions'] as num?)?.toInt() ??
          (step != null && step > 0
              ? ((maxVal - minVal) / step).round().clamp(1, 200)
              : null);
      final current = ((_values[key] as num?)?.toDouble() ?? minVal).clamp(
        minVal,
        maxVal,
      );
      final keyStr = integer ? '${current.round()}' : '$current';
      final valueLabels = jsonMap(field['valueLabels']);
      final unit = field['unit'] is String ? field['unit'] as String : '';
      final readout = valueLabels[keyStr] != null
          ? '${valueLabels[keyStr]}'
          : '${integer ? current.round() : current.toStringAsFixed(1)}$unit';
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
              Text(
                readout,
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  color: Theme.of(context).colorScheme.primary,
                ),
              ),
            ],
          ),
          if (hint != null) ...[
            const SizedBox(height: 2),
            Text(
              hint,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
          Slider(
            value: current,
            min: minVal,
            max: maxVal,
            divisions: divisions,
            onChanged: _busy ? null : (v) => setState(() => _values[key] = v),
          ),
        ],
      );
    }
    if (field['type'] == 'tags') {
      final tags = _normalizeStringList(_values[key]);
      void addTags() {
        final raw = _text[key]?.text.trim() ?? '';
        if (raw.isEmpty) return;
        final next = {...tags, ..._normalizeStringList(raw)}.toList();
        _text[key]?.clear();
        setState(() => _values[key] = next);
      }

      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: Theme.of(context).textTheme.titleSmall),
          if (hint != null) ...[
            const SizedBox(height: 4),
            Text(
              hint,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _text[key],
                  enabled: !_busy,
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: ht('hSourceSettingsAddTagHint'),
                    border: const OutlineInputBorder(),
                  ),
                  onSubmitted: (_) => addTags(),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filledTonal(
                tooltip: ht('hSourceSettingsAddTag'),
                icon: const Icon(Icons.add),
                onPressed: _busy ? null : addTags,
              ),
            ],
          ),
          if (tags.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final tag in tags)
                  InputChip(
                    label: Text(tag),
                    onDeleted: _busy
                        ? null
                        : () => setState(
                            () => _values[key] = tags
                                .where((t) => t != tag)
                                .toList(),
                          ),
                  ),
              ],
            ),
          ],
        ],
      );
    }
    return TextField(
      controller: _text[key],
      enabled: !_busy,
      obscureText: field['secret'] == true,
      autocorrect: field['secret'] != true,
      enableSuggestions: field['secret'] != true,
      keyboardType: field['type'] == 'number' || field['type'] == 'integer'
          ? TextInputType.number
          : null,
      decoration: InputDecoration(
        labelText: label,
        helperText: hint,
        helperMaxLines: 4,
        suffixIcon: field['type'] == 'directory'
            ? IconButton(
                tooltip: ht('hReauthorizeFolder'),
                icon: const Icon(Icons.folder_open_outlined, size: 20),
                onPressed: _busy ? null : () => _run(() => _directory(key)),
              )
            : null,
      ),
    );
  }

  Future<void> _signOut() async {
    await _registry!.invalidateAccount(widget.instanceId);
    final declared = _description!.auth.data['credentialKeys'];
    final keys = declared is List
        ? declared.cast<String>().where(
            SourceHostBridge.credentialFields.contains,
          )
        : SourceHostBridge.credentialFields;
    for (final field in keys) {
      await _registry!.store.secrets.delete(widget.instanceId, field);
      _text[field]?.clear();
      _values.remove(field);
    }
    _storedAccountName = null;
    _verifiedAccountLabel = null;
    _authorized = false;
    _hasSavedFields = false;
    _needsLogin = false;
  }

  Widget _accountHeader(BuildContext context, String name) {
    final tokens = WowDesignTokens.of(context);
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: WowDesignTokens.space16),
      child: Material(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(WowDesignTokens.cardRadius),
        child: Padding(
          padding: const EdgeInsets.all(WowDesignTokens.space16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  SourceIdentityIcon(
                    widget.instanceId,
                    size: 48,
                    heroTag: sourceIdentityHeroTag(widget.instanceId),
                  ),
                  const SizedBox(width: WowDesignTokens.space12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name,
                          style: text.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: WowDesignTokens.space4),
                        Text(
                          _deviceAuthorization
                              ? ht('hAccessDeviceContent199')
                              : _accountLabel,
                          style: text.bodyMedium,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: WowDesignTokens.space12),
              Text(
                _deviceAuthorization
                    ? ht('hAccessIsLimitedToGrantedScopesAdjust276')
                    : ht('hThisAccountIsUsedOnlyByThe634'),
                style: text.bodySmall?.copyWith(color: tokens.muted),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _loginButton(
    BuildContext context,
    String label,
    IconData icon, {
    String? method,
    bool primary = true,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final fill = primary && !_authorized
        ? scheme.primary
        : scheme.secondaryContainer;
    return Padding(
      padding: const EdgeInsets.only(bottom: WowDesignTokens.space8),
      child: WowPressScale(
        enabled: !_busy,
        child: FilledButton.icon(
          key: method == null ? null : ValueKey('source-login-method:$method'),
          onPressed: _busy
              ? null
              : () {
                  unawaited(WowHaptics.selectionClick());
                  // Back or cancel is not a completed login. The account label is
                  // refreshed from the registry after every return.
                  unawaited(
                    _run(() => _login(method: method), announce: false),
                  );
                },
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(48),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(
                WowDesignTokens.controlRadius,
              ),
            ),
            backgroundColor: fill,
            foregroundColor: sourceContrast(fill),
          ),
          icon: Icon(icon),
          label: Text(label, textAlign: TextAlign.center),
        ),
      ),
    );
  }

  Widget _accountAction(
    String label,
    Future<void> Function() action, {
    bool destructive = false,
  }) => WowPressScale(
    enabled: !_busy,
    child: TextButton(
      style: TextButton.styleFrom(
        minimumSize: const Size.fromHeight(48),
        foregroundColor: destructive
            ? WowDesignTokens.of(context).danger
            : null,
      ),
      onPressed: _busy
          ? null
          : () {
              unawaited(
                destructive
                    ? WowHaptics.mediumImpact()
                    : WowHaptics.selectionClick(),
              );
              unawaited(_run(action));
            },
      child: Text(label, textAlign: TextAlign.center),
    ),
  );

  List<Widget> _contents(BuildContext context) {
    final registry = _registry!;
    final instance = registry.store.find(widget.instanceId);
    if (widget.section == null) {
      final groups = SourceSettingsTemplate.groups(_description!);
      // Account metadata remains in the template for search and direct routes.
      final account = groups
          .expand((group) => group.entries)
          .where((entry) => entry.id == 'account')
          .firstOrNull;
      return [
        Padding(
          padding: const EdgeInsets.only(bottom: WowDesignTokens.space16),
          child: Material(
            color: WowDesignTokens.of(context).surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(WowDesignTokens.cardRadius),
              side: BorderSide(
                color: WowDesignTokens.of(
                  context,
                ).border.withValues(alpha: 0.5),
                width: 0.5,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: Semantics(
              hint: account?.title,
              child: ListTile(
                key: const ValueKey('source-settings:account-header'),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: WowDesignTokens.space16,
                  vertical: WowDesignTokens.space8,
                ),
                leading: SourceIdentityIcon(
                  widget.instanceId,
                  size: 44,
                  heroTag: sourceIdentityHeroTag(widget.instanceId),
                ),
                title: Text(
                  instance.name,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                subtitle: Text(
                  _description!.auth.kind == 'none'
                      ? ht('hIndependentBrowsingAndDisplayPreferences184')
                      : _deviceAuthorization
                      ? ht('hDeviceAccessAuthorization430')
                      : _accountLabel,
                ),
                trailing: account == null
                    ? null
                    : Icon(
                        Icons.chevron_right_rounded,
                        color: WowDesignTokens.of(context).muted,
                      ),
                onTap: account == null || _busy
                    ? null
                    : () => _open(account.id),
              ),
            ),
          ),
        ),
        if (_description!.creatorStreams.isNotEmpty)
          SettingsGroup(
            ht('hMixedDisplay'),
            children: [
              SettingsMenuTile(
                key: const ValueKey('source-settings:mixed'),
                title: ht('hMixedParticipation'),
                subtitle: ht('hMixedSourceDefaultsHint'),
                icon: Icons.merge_type,
                onTap: () => _open('mixed'),
              ),
            ],
          ),
        for (final group in groups)
          if (group.entries.any((entry) => entry.id != 'account'))
            SettingsGroup(
              group.title,
              children: [
                for (final entry in group.entries.where(
                  (entry) => entry.id != 'account',
                ))
                  SettingsMenuTile(
                    key: ValueKey('source-settings:${entry.id}'),
                    title: entry.title,
                    subtitle: entry.hint,
                    icon: entry.icon,
                    sourceInstanceId: entry.sourceSpecific
                        ? widget.instanceId
                        : null,
                    onTap: () {
                      if (entry.action != null) {
                        showGalleryAction(
                          context,
                          registry,
                          WorkRef(widget.instanceId, ''),
                          entry.action!,
                        );
                      } else if (entry.id == 'local-tags') {
                        context.push(
                          '${sourcePath(widget.instanceId)}/local-tags',
                        );
                      } else if (entry.id == 'blocking') {
                        context.push(
                          '${sourcePath(widget.instanceId)}/blocking',
                        );
                      } else if (entry.id == 'application-download') {
                        context.push('/settings/downloads');
                      } else {
                        _open(entry.id);
                      }
                    },
                  ),
              ],
            ),
      ];
    }
    if (widget.section == 'mixed') {
      return [
        SourceMixedSettings(
          widget.instanceId,
          _description!.creatorIntegration,
        ),
      ];
    }
    final items = <Widget>[];
    {
      if (widget.section == 'account') {
        items.add(_accountHeader(context, instance.name));
        final notice = _description!.notice?.trim();
        if (notice != null && notice.isNotEmpty) {
          items.add(SettingsStatusBanner(message: notice));
        }
        final status = _description!.auth.data['statusOperation'];
        if (status is String) {
          items.add(
            Padding(
              padding: const EdgeInsets.only(bottom: WowDesignTokens.space8),
              child: FilledButton.tonalIcon(
                onPressed: _busy
                    ? null
                    : () => _run(() async {
                        final result = await registry.call(
                          widget.instanceId,
                          status,
                          {},
                        );
                        if (mounted) {
                          setState(
                            () => _verifiedAccountLabel = [
                              result['name'],
                              result['level'],
                              if (result['tagQueryLimit'] != null)
                                ht('hQueryTagLimit115', [
                                  result['tagQueryLimit'],
                                ]),
                            ].where((v) => v != null).join(' · '),
                          );
                        }
                      }),
                icon: const Icon(Icons.verified_user_outlined, size: 20),
                label: Text(ht('hVerifyAccountAndPermissions242')),
              ),
            ),
          );
        }
      }
      if (widget.section == 'advanced') {
        if (_description!.notice != null &&
            !SourceSettingsTemplate.groups(_description!).any(
              (group) => group.entries.any((entry) => entry.id == 'account'),
            )) {
          items.add(SettingsStatusBanner(message: _description!.notice!));
        }
        items.addAll([
          SettingsGroup(
            ht('hInstanceName440'),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  WowDesignTokens.space16,
                  WowDesignTokens.space12,
                  WowDesignTokens.space16,
                  WowDesignTokens.space12,
                ),
                child: TextField(
                  controller: _text['_name'],
                  decoration: InputDecoration(
                    labelText: ht('hInstanceName440'),
                  ),
                ),
              ),
              settingsSwitchTile(
                title: Text(ht('hEnableThisInstance374')),
                value: instance.enabled,
                onChanged: _busy
                    ? null
                    : (value) => _run(() async {
                        final current = registry.store.find(widget.instanceId);
                        await registry.store.save(
                          current.copyWith(enabled: value),
                        );
                        if (!value) {
                          await (await ref.read(
                            sourceDownloadsProvider.future,
                          )).pauseInstance(widget.instanceId);
                        }
                      }),
              ),
            ],
          ),
          ActiveSourcePackage(
            packages: registry.packages,
            pluginId: instance.pluginId,
            builder: (context, snapshot) {
              final manifest = snapshot.data?.manifest;
              final tokens = WowDesignTokens.of(context);
              return SettingsGroup(
                ht('hInstancesAndPlugins442'),
                children: [
                  SettingsValueRow(
                    ht('hPluginVersion99'),
                    manifest?.version ?? ht('rExtraUnknown25'),
                    subtitle:
                        manifest?.nameFor(uiLocaleCode(HostStrings.locale)) ??
                        instance.pluginId,
                  ),
                  if (manifest != null && manifest.permissions.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.all(WowDesignTokens.space16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            ht('hPermissions412'),
                            style: Theme.of(context).textTheme.bodyMedium,
                          ),
                          const SizedBox(height: WowDesignTokens.space8),
                          Wrap(
                            spacing: WowDesignTokens.space8,
                            runSpacing: WowDesignTokens.space4,
                            children: [
                              for (final p in manifest.permissions)
                                WowStatusBadge(label: p, color: tokens.muted),
                            ],
                          ),
                        ],
                      ),
                    )
                  else
                    ListTile(
                      title: Text(ht('hPermissions412')),
                      subtitle: Text(manifest?.permissions.join(' · ') ?? ''),
                    ),
                  if (manifest != null && manifest.domains.isNotEmpty)
                    ListTile(
                      title: Text(ht('hAllowedDomains611')),
                      subtitle: SelectableText(manifest.domains.join('\n')),
                    ),
                  if (manifest != null && manifest.domainSlots.isNotEmpty)
                    _buildDomainSlotsSection(
                      context,
                      registry,
                      instance,
                      manifest,
                    ),
                  ListTile(
                    leading: const Icon(Icons.extension_outlined),
                    title: Text(ht('hPluginUpdatesAndRollback100')),
                    trailing: const Icon(Icons.chevron_right_rounded, size: 20),
                    onTap: () => context.push('/plugins'),
                  ),
                ],
              );
            },
          ),
        ]);
      }
      final visibleFields = [
        for (final field in _sectionFields)
          if (SettingsSpec.isFieldVisible(field, _values)) field,
      ];
      if (visibleFields.isNotEmpty) {
        items.add(
          SettingsGroup(
            '',
            children: [
              for (final field in visibleFields)
                field['type'] == 'boolean'
                    ? _field(field)
                    : Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: WowDesignTokens.space16,
                          vertical: WowDesignTokens.space12,
                        ),
                        child: _field(field),
                      ),
            ],
          ),
        );
      }
      if (_sectionFields.isNotEmpty || widget.section == 'advanced') {
        items.add(
          Padding(
            padding: const EdgeInsets.only(bottom: WowDesignTokens.space12),
            child: FilledButton(
              onPressed: _busy ? null : () => _run(_save),
              child: Text(ht('hSaveConfiguration49')),
            ),
          ),
        );
      }
      if (widget.section == 'account') {
        final auth = _description!.auth;
        final methods = jsonMaps(auth.data['methods']);
        final hasLogin =
            auth.kind != 'none' &&
            (auth.kind != 'form' ||
                methods.isNotEmpty ||
                jsonMaps(auth.data['fields']).isNotEmpty);
        // Some older form plugins do not declare their credential keys.
        // Keep their only sign-out path even when status cannot be inferred.
        final canSignOut =
            auth.kind != 'none' &&
            !_deviceAuthorization &&
            (_authorized ||
                _hasSavedFields ||
                _storedAccountName != null ||
                sourceCredentialKeys(_description!).isEmpty);
        final canRestore =
            _description!.capabilities.supports('refreshAuth') &&
            (_authorized ||
                _hasSavedFields ||
                _sectionFields.any((field) => field['key'] == 'refreshToken'));
        items.addAll([
          if (hasLogin && methods.isEmpty)
            _loginButton(
              context,
              '${auth.data['label'] ?? ht('rExtraSignInAuthorize13')}',
              Icons.login,
            ),
          if (hasLogin)
            for (final method in methods)
              _loginButton(
                context,
                '${method['label']}',
                sourceNavigationIcon('${method['icon'] ?? 'login'}'),
                method: '${method['id']}',
                primary: identical(method, methods.first),
              ),
          if (canRestore)
            _accountAction(ht('hRestoreSignInWithRefreshToken443'), () async {
              await _save();
              await _registry!.call(widget.instanceId, 'refreshAuth', {});
            }),
          for (final form in jsonMaps(auth.data['forms']))
            _accountAction('${form['label']}', () => _authForm(form)),
          if (canSignOut)
            _accountAction(
              ht('hSignOutOfCurrentAccount505'),
              _signOut,
              destructive: true,
            ),
          if (_busy) const LinearProgressIndicator(),
          if (_notice != null)
            Semantics(
              liveRegion: true,
              child: SettingsStatusBanner(message: renderHostStatus(_notice!)),
            ),
          const SizedBox(height: WowDesignTokens.space16),
          HostLocalActionTray(
            padding: EdgeInsets.zero,
            child: HostActionTheme(
              mark: true,
              borderRadius: WowDesignTokens.cardRadius,
              child: Material(
                type: MaterialType.transparency,
                borderRadius: BorderRadius.circular(WowDesignTokens.cardRadius),
                clipBehavior: Clip.antiAlias,
                child: SourcePluginVersion(
                  packages: registry.packages,
                  pluginId: instance.pluginId,
                  onOpenManagement: () async {
                    await context.push('/plugins');
                    if (mounted) await _load();
                  },
                ),
              ),
            ),
          ),
        ]);
      }
      if (widget.section == 'download') {
        items.addAll([
          SettingsGroup(
            ht('hAppDownloadSettings597'),
            footer:
                '${ht('hSaveImage52')} · ${ht('hHoldAnImageInDetailOrFullscreen629')}',
            children: [
              SettingsMenuTile(
                icon: Icons.download_outlined,
                title: ht('hAppDownloadSettings597'),
                subtitle: ht('hConcurrencyNetworkLimitsFoldersAndNaming73'),
                onTap: () => context.push('/settings/downloads'),
              ),
            ],
          ),
        ]);
      }
    }
    return items;
  }

  Widget _buildDomainSlotsSection(
    BuildContext context,
    SourceRegistry registry,
    SourceInstance instance,
    PluginManifest manifest,
  ) {
    final locale = uiLocaleCode(HostStrings.locale);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 8),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              ht('hDomainSlotsTitle'),
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              ht('hDomainSlotsHint'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            for (final slot in manifest.domainSlots) ...[
              const Divider(height: 20),
              Builder(
                builder: (context) {
                  final granted = instance.userGrantedDomains
                      .where((g) => g.slotId == slot.id)
                      .toList();
                  final hint = slot.hintFor(manifest.localization, locale);
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              slot.labelFor(manifest.localization, locale),
                              style: theme.textTheme.titleSmall,
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: slot.allowCredentials
                                  ? scheme.errorContainer
                                  : scheme.secondaryContainer,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              ht(
                                slot.allowCredentials
                                    ? 'hDomainSlotCredentialsBadge'
                                    : 'hDomainSlotNoCredentialsBadge',
                              ),
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: slot.allowCredentials
                                    ? scheme.onErrorContainer
                                    : scheme.onSecondaryContainer,
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (hint != null && hint.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          hint,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                      const SizedBox(height: 8),
                      if (granted.isNotEmpty)
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (final g in granted)
                              InputChip(
                                label: Text(g.host),
                                deleteButtonTooltipMessage: ht(
                                  'hDomainSlotRemoveTooltip',
                                ),
                                onDeleted: _busy
                                    ? null
                                    : () => _run(() async {
                                        final current = registry.store.find(
                                          widget.instanceId,
                                        );
                                        final next = current.userGrantedDomains
                                            .where(
                                              (item) =>
                                                  !(item.slotId == g.slotId &&
                                                      item.host == g.host),
                                            )
                                            .toList();
                                        await registry.store.save(
                                          current.copyWith(
                                            userGrantedDomains: next,
                                          ),
                                        );
                                        if (mounted) setState(() {});
                                      }),
                              ),
                          ],
                        ),
                      if (slot.defaultHosts.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              ht('hDomainSlotSuggested'),
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                            for (final suggested in slot.defaultHosts)
                              if (!granted.any((g) => g.host == suggested))
                                ActionChip(
                                  label: Text('+ $suggested'),
                                  onPressed: _busy
                                      ? null
                                      : () => _addDomainGrant(
                                          context,
                                          registry,
                                          slot,
                                          suggested,
                                        ),
                                ),
                          ],
                        ),
                      ],
                      const SizedBox(height: 6),
                      OutlinedButton.icon(
                        onPressed: _busy || granted.length >= slot.maxHosts
                            ? null
                            : () => _promptAddDomainGrant(
                                context,
                                registry,
                                slot,
                              ),
                        icon: const Icon(Icons.add_rounded, size: 18),
                        label: Text(ht('hDomainSlotAdd')),
                      ),
                    ],
                  );
                },
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _promptAddDomainGrant(
    BuildContext context,
    SourceRegistry registry,
    SourceDomainSlot slot,
  ) async {
    final session = registry.browseSessionContext(widget.instanceId);
    final submitted = await showWowNameSheet(
      context: context,
      title: ht('hDomainSlotAdd'),
      label: ht(
        slot.allowsWildcard
            ? 'hDomainSlotHostHint'
            : 'hDomainSlotHostHintExact',
      ),
      confirmLabel: ht('hDomainSlotAdd'),
      validator: (raw) =>
          SourceDomainHostValidator.normalizeAndValidate(
                raw,
                allowWildcard: slot.allowsWildcard,
              ) ==
              null
          ? ht('hDomainSlotInvalidHost')
          : null,
    );
    if (!mounted ||
        registry.browseSessionContext(widget.instanceId) != session) {
      return;
    }
    if (submitted == null || !context.mounted) return;
    await _addDomainGrant(context, registry, slot, submitted);
  }

  Future<void> _addDomainGrant(
    BuildContext context,
    SourceRegistry registry,
    SourceDomainSlot slot,
    String rawHost,
  ) async {
    final normalized = SourceDomainHostValidator.normalizeAndValidate(
      rawHost,
      allowWildcard: slot.allowsWildcard,
    );
    if (normalized == null) {
      if (mounted) {
        showWowToast(
          context,
          ht('hDomainSlotInvalidHost'),
          tone: WowToastTone.error,
        );
      }
      return;
    }
    final current = registry.store.find(widget.instanceId);
    final slotGrants = current.userGrantedDomains
        .where((g) => g.slotId == slot.id)
        .toList();
    if (slotGrants.any((g) => g.host == normalized)) {
      if (mounted) {
        showWowToast(context, ht('hDomainSlotDuplicate'));
      }
      return;
    }
    if (slotGrants.length >= slot.maxHosts) {
      if (mounted) {
        showWowToast(
          context,
          ht('hDomainSlotLimitReached', [slot.maxHosts]),
          tone: WowToastTone.error,
        );
      }
      return;
    }
    var confirmedCredentials = false;
    if (slot.allowCredentials) {
      final session = registry.browseSessionContext(widget.instanceId);
      final ok = await showWowConfirmDialog(
        context: context,
        title: ht('hDomainSlotConfirmCredentialsTitle'),
        message: ht('hDomainSlotConfirmCredentialsBody', [normalized]),
        confirmLabel: ht('hTrustAndContinue554'),
      );
      if (!ok ||
          !mounted ||
          registry.browseSessionContext(widget.instanceId) != session) {
        return;
      }
      confirmedCredentials = true;
    }
    await _run(() async {
      final latest = registry.store.find(widget.instanceId);
      final next = [
        ...latest.userGrantedDomains,
        UserDomainGrant(
          slotId: slot.id,
          host: normalized,
          allowCredentials: slot.allowCredentials,
          confirmedCredentials: confirmedCredentials,
          grantedAt: DateTime.now().toUtc().toIso8601String(),
        ),
      ];
      await registry.store.save(latest.copyWith(userGrantedDomains: next));
      if (mounted) setState(() {});
    });
  }

  Widget _buildInlineSearchResults(BuildContext context) {
    final description = _description;
    if (description == null) return const SizedBox.shrink();
    final tokens = _searchQuery
        .trim()
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((s) => s.isNotEmpty)
        .toList();
    bool matches(String text) {
      final lower = text.toLowerCase();
      return tokens.every(lower.contains);
    }

    final matchedEntries = <Widget>[];
    final matchedFields = <Widget>[];

    for (final group in SourceSettingsTemplate.groups(description)) {
      for (final entry in group.entries) {
        if (matches(
          '${group.title} ${entry.title} ${entry.hint} ${entry.id}',
        )) {
          matchedEntries.add(
            SettingsMenuTile(
              key: ValueKey('source-settings-search-entry:${entry.id}'),
              icon: entry.icon,
              title: entry.title,
              subtitle: entry.hint,
              onTap: () {
                FocusScope.of(context).unfocus();
                if (entry.action != null && _registry != null) {
                  showGalleryAction(
                    context,
                    _registry!,
                    WorkRef(widget.instanceId, ''),
                    entry.action!,
                  );
                } else if (entry.id == 'local-tags') {
                  context.push('${sourcePath(widget.instanceId)}/local-tags');
                } else if (entry.id == 'blocking') {
                  context.push('${sourcePath(widget.instanceId)}/blocking');
                } else if (entry.id == 'application-download') {
                  context.push('/settings/downloads');
                } else {
                  _open(entry.id);
                }
              },
            ),
          );
        }
      }
    }

    for (final field in description.settings.fields) {
      if (field['hidden'] == true || field['visible'] == false) continue;
      final key = '${field['key'] ?? ''}';
      final label = '${field['label'] ?? key}';
      final hint = '${field['hint'] ?? ''}';
      if (!matches('$key $label $hint')) continue;
      final group = sourceSettingGroup(field);
      matchedFields.add(
        SettingsMenuTile(
          key: ValueKey('source-settings-search-field:$key'),
          icon: Icons.tune_outlined,
          title: label,
          subtitle: SourceSettingsTemplate.sectionTitle(group, description),
          onTap: () {
            FocusScope.of(context).unfocus();
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => SettingsLocation(
                  target: 'field:$key',
                  child: SourceSettings(widget.instanceId, section: group),
                ),
              ),
            );
          },
        ),
      );
    }

    if (matchedFields.isEmpty && matchedEntries.isEmpty) {
      return SettingsPageBody(
        children: [
          WowEmptyState(
            icon: Icons.search_off_rounded,
            title: ht('hOpsNoMatch'),
            subtitle: ht('hOpsSearchHint'),
          ),
        ],
      );
    }

    return SettingsPageBody(
      children: [
        if (matchedFields.isNotEmpty)
          SettingsGroup(
            HostStrings.messages.hSettingsSearchSource,
            children: matchedFields,
          ),
        if (matchedEntries.isNotEmpty)
          SettingsGroup(ht('hSourceSettings310'), children: matchedEntries),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    if (widget.section == 'display' &&
        _registry != null &&
        _error == null &&
        SettingsLocation.of(context) == null) {
      return BrowsingExperienceEditorScreen(
        _registry!,
        instanceId: widget.instanceId,
        description: _description,
      );
    }
    final searchingInline =
        widget.section == null &&
        _searchQuery.trim().isNotEmpty &&
        _description != null;
    return SourceScaffold(
      instanceId: widget.instanceId,
      resolveDescription: !widget.localMetadataOnly,
      showBack: widget.section != null,
      showNavigation: widget.section == null,
      section: 'settings',
      description: _navigationDescription ?? _description,
      destination: (_navigationDescription ?? _description)
          ?.navigation
          .destinations
          .where((tab) => tab.kind == 'settings')
          .firstOrNull
          ?.id,
      title: widget.section == null
          ? ht('hSourceSettings310')
          : _sectionTitle(widget.section!),
      titleWidget: widget.section == null
          ? WowSearchHero(
              tag: sourceSettingsSearchHeroTag(widget.instanceId),
              child: WowSearchBar(
                fieldKey: const ValueKey('source-settings-inline-search'),
                controller: _searchController,
                hintText: ht('hOpsSearchHint'),
                onChanged: (value) => setState(() => _searchQuery = value),
              ),
            )
          : null,
      body: _error != null
          ? SourceFailure(
              _error!,
              retry:
                  widget.localMetadataOnly &&
                      _error is PluginExecutionException &&
                      (_error as PluginExecutionException).code ==
                          'auth_changed'
                  ? null
                  : _load,
            )
          : _registry == null
          ? const Center(child: CircularProgressIndicator())
          : searchingInline
          ? _buildInlineSearchResults(context)
          : widget.section == 'user-backup'
          ? SourceUserBackupSettings(_registry!, widget.instanceId)
          : widget.section == 'capabilities'
          ? SourceCapabilitySettings(_registry!, widget.instanceId)
          : widget.section == 'start-page'
          ? SourceDefaultHomeSettings(_registry!, widget.instanceId)
          : widget.section == 'bottom-bar'
          ? SourceBottomBarEditor(_registry!, widget.instanceId)
          : widget.section == 'appearance'
          ? SourceAppearanceSettings(_registry!, widget.instanceId)
          : widget.section == 'history'
          ? ListenableBuilder(
              listenable: _registry!.gallery,
              builder: (context, _) {
                final registry = _registry!;
                final local = registry.gallery.local(widget.instanceId);
                final count = jsonMaps(local['history']).length;
                return SettingsPageBody(
                  children: [
                    SettingsGroup(
                      ht('hBrowsingHistory329'),
                      footer: ht('hSeenHistoryPolicy'),
                      children: [
                        settingsSwitchTile(
                          key: const ValueKey('source-settings-record-history'),
                          title: Text(ht('hRecordBrowsingHistory258')),
                          value: local['recordHistory'] != false,
                          onChanged: _busy
                              ? null
                              : (v) => _run(
                                  () => registry.gallery.updateLocal(
                                    widget.instanceId,
                                    (s) => {...s, 'recordHistory': v},
                                  ),
                                ),
                        ),
                        SettingsMenuTile(
                          key: const ValueKey('source-settings-open-history'),
                          icon: Icons.history_outlined,
                          title: ht('hBrowsingHistory329'),
                          trailingValue: '$count',
                          onTap: () => context.push(
                            '${sourcePath(widget.instanceId)}/history',
                          ),
                        ),
                      ],
                    ),
                    SettingsGroup(
                      '',
                      destructive: true,
                      children: [
                        SettingsMenuTile(
                          key: const ValueKey('source-settings-clear-history'),
                          icon: Icons.delete_sweep_outlined,
                          title: ht('hClearBrowsingHistory382'),
                          subtitle: ht('hClearHistorySeen'),
                          onTap: _busy
                              ? null
                              : () async {
                                  final confirmed = await showWowConfirmDialog(
                                    context: context,
                                    title: ht('hClearBrowsingHistory382'),
                                    message: ht('hClearHistorySeen'),
                                    confirmLabel: ht(
                                      'hClearBrowsingHistory382',
                                    ),
                                    destructive: true,
                                  );
                                  if (!confirmed || !mounted) return;
                                  await _run(
                                    () => registry.gallery.clearHistory(
                                      widget.instanceId,
                                    ),
                                  );
                                },
                        ),
                      ],
                    ),
                  ],
                );
              },
            )
          : [
              'display',
              'image',
              'manga',
              'reader',
              'sharing',
            ].contains(widget.section)
          ? GallerySettingsBody(
              _registry!,
              instanceId: widget.instanceId,
              showVisualStudio: true,
              sections: switch (widget.section) {
                'display' => const [
                  GalleryDisplaySection.layout,
                  GalleryDisplaySection.cards,
                ],
                'image' => const [
                  GalleryDisplaySection.imageQuality,
                  GalleryDisplaySection.imageViewer,
                ],
                'manga' => const [
                  GalleryDisplaySection.mangaQuality,
                  GalleryDisplaySection.mangaReading,
                  GalleryDisplaySection.progress,
                ],
                'sharing' => const [GalleryDisplaySection.sharing],
                _ => const [
                  GalleryDisplaySection.quality,
                  GalleryDisplaySection.reading,
                  GalleryDisplaySection.progress,
                ],
              },
              qualities: _description!.mediaQualities,
              description: _description,
              cardFields: widget.section == 'display'
                  ? galleryCardFields(_description)
                  : const [],
              extraChildren: [
                if (widget.section == 'image' || widget.section == 'reader')
                  SettingsFootnote(
                    '${ht('hOriginalImage214')} · ${ht('hTheFullscreenHdButtonChangesOnlyThis406')}',
                  ),
                if (_notice != null)
                  SettingsStatusBanner(message: renderHostStatus(_notice!)),
                if (_busy) const LinearProgressIndicator(),
              ],
            )
          : SettingsPageBody(
              children: [
                ..._contents(context),
                if (widget.section != 'account' && _notice != null)
                  SettingsStatusBanner(message: renderHostStatus(_notice!)),
                if (widget.section != 'account' && _busy)
                  const LinearProgressIndicator(),
              ],
            ),
    );
  }
}

class SourceLogin extends ConsumerStatefulWidget {
  const SourceLogin(this.instanceId, this.flow, {this.workPage, super.key});
  final String instanceId;
  final String? workPage;
  final Map<String, dynamic> flow;
  @override
  ConsumerState<SourceLogin> createState() => _SourceLoginState();
}

class _SourceLoginState extends ConsumerState<SourceLogin> {
  final _captureCancellation = PluginCancellation();
  late final SourceLoginLease _lease;
  SourceLoginPolicy? _loginPolicy;
  PluginManifest? _loginManifest;
  SourceRegistry? _loginRegistry;
  SourceLoginAutoComplete? _automation;
  Timer? _autoTimer;
  String? _loginContext;
  int? _loginCredentialRevision;
  WebViewController? _web;
  Object? _error;
  bool _finishing = false;
  bool _captureBusy = false;
  bool _savingBook = false;
  SourceDescription? _webBooks;
  Uri? _bookPage;

  @override
  void initState() {
    super.initState();
    _lease = SourceLoginLease(
      onReplaced: () {
        _captureCancellation.cancel();
        _autoTimer?.cancel();
        _automation?.dispose();
      },
    );
    unawaited(_start());
  }

  Future<void> _start() async {
    try {
      final registry = await ref.read(sourceRegistryProvider.future);
      final instance = registry.store.find(widget.instanceId);
      _loginContext =
          widget.flow['_hostLoginContext'] as String? ??
          registry.browseSessionContext(widget.instanceId);
      _loginCredentialRevision =
          widget.flow['_hostCredentialRevision'] as int? ??
          registry.store.secrets.revision(widget.instanceId);
      _checkLoginContext(registry);
      final source = await registry.package(instance.pluginId);
      _checkLoginContext(registry);
      final initial = Uri.parse('${widget.flow['url']}');
      _loginPolicy = SourceLoginPolicy(source.manifest, widget.flow);
      _loginManifest = source.manifest;
      _loginRegistry = registry;
      _automation = SourceLoginAutoComplete(_loginPolicy!);
      registry.bridge.checkUri(source.manifest, instance, initial);
      var target = initial;
      if (webMangaFlow(source.manifest, widget.flow)) {
        _webBooks = await registry.descriptionFor(instance.id);
        _checkLoginContext(registry);
      }
      if (widget.workPage != null) {
        final book = _webBooks == null
            ? null
            : webMangaLink(_webBooks!, widget.workPage, origin: initial);
        if (book == null) throw const FormatException('无效的漫画链接');
        registry.bridge.checkUri(
          source.manifest,
          instance,
          book,
          requireCredentials: true,
        );
        target = book;
      }
      await _lease.withJar(() => WebViewCookieManager().clearCookies());
      _checkLoginContext(registry);
      final controller = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..setNavigationDelegate(
          NavigationDelegate(
            onUrlChange: (change) => _locationChanged(change.url),
            onNavigationRequest: (request) async {
              final uri = Uri.parse(request.url);
              if (uri.scheme == widget.flow['callbackScheme'] &&
                  uri.host == widget.flow['callbackHost']) {
                if (!_finishing) {
                  _finishing = true;
                  try {
                    final auth = await ref.read(
                      sourceAuthenticationProvider.future,
                    );
                    _checkLoginContext(registry);
                    final completed = await auth.callback(
                      uri,
                      expectedInstance: widget.instanceId,
                      sequence: widget.flow['_hostBrowserSequence'] as int?,
                      cancellation: _captureCancellation,
                    );
                    if (mounted && completed == widget.instanceId) {
                      Navigator.pop(context);
                    }
                  } catch (error) {
                    if (mounted) {
                      setState(() => _error = error);
                    }
                  } finally {
                    _finishing = false;
                  }
                }
                return NavigationDecision.prevent;
              }
              if (_loginPolicy!.skips(uri)) {
                unawaited(_tryAutoComplete());
                return NavigationDecision.prevent;
              }
              try {
                registry.bridge.checkUri(source.manifest, instance, uri);
                return NavigationDecision.navigate;
              } catch (error) {
                if (mounted) {
                  setState(() => _error = error);
                }
                return NavigationDecision.prevent;
              }
            },
            onPageFinished: (_) => unawaited(_tryAutoComplete()),
          ),
        );
      await controller.loadRequest(target);
      _checkLoginContext(registry);
      if (mounted) {
        setState(() => _web = controller);
        if (_loginPolicy!.automatic) {
          _autoTimer = Timer.periodic(
            const Duration(seconds: 2),
            (_) => unawaited(_tryAutoComplete()),
          );
          unawaited(_tryAutoComplete());
        }
      }
    } catch (error) {
      if (mounted) {
        setState(() => _error = error);
      }
    }
  }

  void _locationChanged(String? url) {
    final desc = _webBooks;
    if (desc == null || !mounted || !_lease.isCurrent) return;
    final next = webMangaLink(
      desc,
      url,
      origin: Uri.parse('${widget.flow['url']}'),
    );
    if (next != _bookPage) setState(() => _bookPage = next);
  }

  Future<void> _returnToBook() async {
    final target = widget.workPage;
    if (_web == null || target == null || _webBooks == null) return;
    try {
      _checkLoginContext(_loginRegistry!);
      await _web!.loadRequest(Uri.parse(target));
    } catch (error) {
      if (mounted) setState(() => _error = error);
    }
  }

  Future<void> _saveWebBook() async {
    final page = _bookPage;
    final web = _web;
    final registry = _loginRegistry;
    if (page == null || web == null || registry == null || _savingBook) return;
    setState(() => _savingBook = true);
    final zh = HostStrings.locale.languageCode == 'zh';
    Future<void> check() async {
      _checkLoginContext(registry);
      final location = await web.currentUrl();
      _checkLoginContext(registry);
      if (!mounted ||
          location != page.toString() ||
          page != _bookPage ||
          ModalRoute.of(context)?.isCurrent != true) {
        throw const PluginExecutionException('页面已变化，请重试');
      }
    }

    try {
      await check();
      final instance = registry.store.find(widget.instanceId);
      final description = await registry.descriptionFor(instance.id);
      await check();
      if (webMangaLink(
            description,
            page.toString(),
            origin: Uri.parse('${widget.flow['url']}'),
          ) ==
          null) {
        return;
      }
      registry.bridge.checkUri(_loginManifest!, instance, page);
      final result = await registry.search(instance, {
        'target': 'works',
        'query': page.toString(),
      });
      await check();
      final item = result.works.singleOrNull;
      if (item == null ||
          item.instanceId != instance.id ||
          item.pageUrl != page.toString() ||
          !isWebManga(description, item) ||
          registry.hidden(item)) {
        throw const PluginExecutionException('没有找到可入库的漫画');
      }
      final library = await registry.localFavorites;
      final old = library.find(item.ref);
      // Never pass page text to the source. The OS title is just an editable
      // suggestion. Only the name explicitly confirmed is stored locally.
      final suggestion = old?.title ?? (await web.getTitle())?.trim();
      await check();
      if (!mounted) return;
      final title = await showWowNameSheet(
        context: context,
        title: ht('hAddWorkToLibrary691'),
        label: zh ? '书名' : 'Book title',
        initial:
            suggestion == null ||
                suggestion.isEmpty ||
                suggestion.length > 160 ||
                suggestion.contains('://')
            ? item.title
            : suggestion,
        helper: zh
            ? '只保存书目，阅读进度由网页管理。'
            : 'Saves the book locally. The website manages reading progress.',
        maxLength: 160,
        confirmLabel: ht('hAddWorkToLibrary691'),
        validator: (value) =>
            value.trim().isEmpty ? (zh ? '请输入书名' : 'Enter a title') : null,
      );
      if (title == null || title.isEmpty || !mounted) return;
      await check();
      if (!mounted || registry.hidden(item)) return;
      await importLibraryWorkInteractive(
        context,
        ref,
        registry,
        SourceWork.fromJson(instance.id, {...item.data, 'title': title}),
        library: library,
      );
      if (mounted && library.find(item.ref) != null) {
        showWowToast(context, ht('hInLibrary584'), tone: WowToastTone.success);
      }
    } catch (error) {
      if (mounted) {
        showWowToast(context, sourceError(error), tone: WowToastTone.error);
      }
    } finally {
      if (mounted) setState(() => _savingBook = false);
    }
  }

  Future<void> _external() async {
    try {
      final registry = await ref.read(sourceRegistryProvider.future);
      _checkLoginContext(registry);
      final instance = registry.store.find(widget.instanceId);
      final source = await registry.package(instance.pluginId);
      _checkLoginContext(registry);
      final uri = Uri.parse('${widget.flow['url']}');
      registry.bridge.checkUri(source.manifest, instance, uri);
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (error) {
      if (mounted) {
        setState(() => _error = error);
      }
    }
  }

  void _checkLoginContext(SourceRegistry registry) {
    _captureCancellation.check();
    _lease.check();
    if (!mounted ||
        _loginContext != registry.browseSessionContext(widget.instanceId) ||
        _loginCredentialRevision !=
            registry.store.secrets.revision(widget.instanceId)) {
      throw const PluginExecutionException('账号已变化，请重新加载', code: 'auth_changed');
    }
  }

  Future<Map<String, dynamic>> _captureCandidate(
    SourceRegistry registry,
  ) async {
    _checkLoginContext(registry);
    final source = await registry.package(
      registry.store.find(widget.instanceId).pluginId,
    );
    _checkLoginContext(registry);
    return _lease.withJar(
      () => captureSourceLoginSession(
        manifest: source.manifest,
        flow: widget.flow,
        checkUri: (uri) => registry.bridge.checkUri(
          source.manifest,
          registry.store.find(widget.instanceId),
          uri,
        ),
        checkContext: () => _checkLoginContext(registry),
        readCookies: (uri) => const MethodChannel(
          'io.wowgallery.wowgallery/source_platform',
        ).invokeMethod<String>('readLoginCookies', {'url': uri.toString()}),
        readJavaScript: (script) => _web!.runJavaScriptReturningResult(script),
      ),
    );
  }

  Future<void> _tryAutoComplete() async {
    if (_web == null || _loginPolicy?.automatic != true) return;
    await _capture(automatic: true);
  }

  Future<void> _capture({bool automatic = false}) async {
    if (_captureBusy || _finishing || !mounted) return;
    _captureBusy = true;
    if (!automatic) setState(() => _finishing = true);
    var verifying = false;
    try {
      final registry = await ref.read(sourceRegistryProvider.future);
      Future<void> verify(Map<String, dynamic> parameters) async {
        _checkLoginContext(registry);
        verifying = true;
        setState(() {
          _finishing = true;
          _error = null;
        });
        await registry.call(
          widget.instanceId,
          'completeAuth',
          parameters,
          cancellation: _captureCancellation,
        );
      }

      if (automatic || _loginPolicy?.acceptsSessionCookies == true) {
        // Explicit retries use the same fingerprint, so a rejected cookie
        // cannot immediately trigger another request on the next timer tick.
        if (!automatic) _automation!.retry();
        final saved = await _automation!.attempt(
          capture: () => _captureCandidate(registry),
          verifyAndSave: verify,
          checkContext: () => _checkLoginContext(registry),
        );
        if (!saved) {
          if (!automatic && mounted && _lease.isCurrent) {
            throw PluginExecutionException(
              ht('hSignInToVerify558'),
              code: 'auth',
            );
          }
          return;
        }
      } else {
        if (_automation?.policy.automatic == true) _automation!.retry();
        await verify(await _captureCandidate(registry));
      }
      _autoTimer?.cancel();
      // Authentication has committed. Browser cleanup must not turn that
      // success into a request to save the same candidate again.
      try {
        await _clearBrowserSession();
      } catch (_) {
        /* cleanup on disposal retries */
      }
      if (mounted && _lease.isCurrent) {
        Navigator.pop(context);
      }
    } catch (error) {
      if (!_lease.isCurrent) {
        _autoTimer?.cancel();
        _automation?.dispose();
        return;
      }
      if (automatic && !verifying && error is FormatException) return;
      if (error is PluginExecutionException && error.code == 'auth_changed') {
        _autoTimer?.cancel();
      }
      if (mounted) {
        setState(() => _error = error);
      }
    } finally {
      _captureBusy = false;
      if (mounted) setState(() => _finishing = false);
    }
  }

  @override
  void dispose() {
    _autoTimer?.cancel();
    _automation?.dispose();
    _captureCancellation.cancel();
    if (_lease.isCurrent) {
      unawaited(
        _clearBrowserSession()
            .whenComplete(_lease.release)
            .catchError((Object _) {}),
      );
    }
    super.dispose();
  }

  Future<void> _clearBrowserSession() => _lease.withJar(() async {
    if (widget.flow['localStorage'] != null && _web != null) {
      await clearSourceLoginStorage(
        manifest: _loginManifest!,
        flow: widget.flow,
        checkContext: _lease.check,
        checkUri: (uri) => _loginRegistry!.bridge.checkUri(
          _loginManifest!,
          _loginRegistry!.store.find(widget.instanceId),
          uri,
        ),
        readJavaScript: _web!.runJavaScriptReturningResult,
      );
    }
    await WebViewCookieManager().clearCookies();
  });

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(
          '${ref.watch(sourceRegistryProvider).asData?.value.presentUi(widget.instanceId, widget.flow)['label'] ?? ht('hSignIn170')}',
        ),
        actions: [
          if (_bookPage != null)
            IconButton(
              key: const ValueKey('web-save-book'),
              tooltip: ht('hAddWorkToLibrary691'),
              onPressed: _savingBook ? null : _saveWebBook,
              icon: const Icon(Icons.inventory_2_outlined),
            )
          else if (widget.workPage != null && _webBooks != null)
            IconButton(
              key: const ValueKey('web-return-book'),
              tooltip: HostStrings.locale.languageCode == 'zh'
                  ? '登录后返回作品'
                  : 'Return to book after sign-in',
              onPressed: _returnToBook,
              icon: const Icon(Icons.menu_book_outlined),
            ),
          if (widget.flow['callbackScheme'] != null)
            IconButton(
              tooltip: ht('hSignInUsingExternalBrowser507'),
              icon: const Icon(Icons.open_in_browser),
              onPressed: _external,
            ),
        ],
      ),
      body: Column(
        children: [
          if (_error != null)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text(sourceError(_error!)),
            ),
          Expanded(
            child: _web == null
                ? const Center(child: CircularProgressIndicator())
                : WebViewWidget(controller: _web!),
          ),
          if (_loginPolicy?.automatic == true)
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  children: [
                    if (_finishing) const LinearProgressIndicator(),
                    Text(
                      ht(
                        _finishing
                            ? 'hVerifyingLogin'
                            : 'hLoginAutomaticallySaved',
                      ),
                    ),
                    if (_loginPolicy!.acceptsSessionCookies)
                      TextButton(
                        onPressed: _finishing ? null : () => _capture(),
                        child: Text(
                          ht(
                            _error == null
                                ? 'hIHaveSignedInSaveThisSession518'
                                : 'hRetryLoginVerification',
                          ),
                        ),
                      )
                    else if (_error != null)
                      TextButton(
                        onPressed: _finishing
                            ? null
                            : () {
                                _automation?.retry();
                                unawaited(_tryAutoComplete());
                              },
                        child: Text(ht('hRetryLoginVerification')),
                      ),
                  ],
                ),
              ),
            )
          else if (widget.flow['captureCookies'] == true)
            SafeArea(
              child: FilledButton(
                onPressed: _finishing ? null : _capture,
                child: Text(ht('hIHaveSignedInSaveThisSession518')),
              ),
            ),
        ],
      ),
    );
  }
}
