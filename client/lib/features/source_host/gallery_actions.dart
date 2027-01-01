import '../../shared/widgets/wow_containers.dart';
import 'gallery_interactions.dart' show finishGalleryBookmark;
import 'package:collection/collection.dart' show DeepCollectionEquality;
import 'package:wowgallery/plugins/source_operation_policy.dart';
import '../../core/host_strings.dart';
import 'package:flutter/material.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import '../../plugins/source_registry.dart';
import '../../core/network/system_proxy.dart';
import 'gallery_controls.dart';
import 'source_widgets.dart';

Iterable<SourceInteraction> galleryTargetInteractions(
  SourceDescription? description,
  String target, {
  String scope = 'work',
}) =>
    description?.interactions.where(
      (v) =>
          v.scope == scope &&
          (target == 'follow' && scope == 'creator'
              ? v.isFollow
              : (v.id == target || v.operation == target)),
    ) ??
    const <SourceInteraction>[];

bool galleryActionAppliesTo(
  SourceDescription? description,
  String target,
  Map<String, dynamic>? entity, {
  String scope = 'work',
}) => galleryTargetInteractions(
  description,
  target,
  scope: scope,
).every((v) => v.enabled && v.appliesTo(entity));

Map<String, dynamic>? galleryLongPressAction(
  SourceDescription? description,
  String target,
) => description?.actions
    .where(
      (action) =>
          action['trigger'] == 'longPress' &&
          action['target'] == target &&
          SourceActionBinding(action).declaredBy(description),
    )
    .firstOrNull;

// Read-backed settings edit existing remote values. Commands such as create
// and delete can legitimately have no editable differences.
bool _editsSettings(Map<String, dynamic> action) =>
    action['settingsPage'] == true &&
    action['read'] is String &&
    !(action['parameters'] is Map && action['parameters']['delete'] == true);

Future<bool> showGalleryAction(
  BuildContext context,
  SourceRegistry registry,
  WorkRef ref,
  Map<String, dynamic> action, {
  Map<String, dynamic> initialValues = const {},
  Map<String, dynamic>? entity,
  ValueChanged<Map<String, dynamic>>? onReceipt,
}) async {
  final session = registry.browseSessionContext(ref.instanceId);
  final description = registry.cachedDescription(ref.instanceId);
  final target = action['target'];
  final scope =
      '${action['scope'] ?? (ref is CreatorRef ? 'creator' : 'work')}';
  final originalTargets = target is String
      ? galleryTargetInteractions(description, target, scope: scope).toList()
      : <SourceInteraction>[];
  bool isCurrent({required bool checkApplicability}) {
    if (checkApplicability && !context.mounted) return false;
    if (session != registry.browseSessionContext(ref.instanceId)) return false;
    if (action['enabled'] == false ||
        SourceActionBinding(action).operation == null) {
      return false;
    }
    if (!checkApplicability) return true;
    final currentDescription = registry.cachedDescription(ref.instanceId);
    if (originalTargets.any(
      (original) =>
          currentDescription?.interactions.any(
            (v) =>
                v.id == original.id &&
                v.scope == original.scope &&
                v.operation == original.operation,
          ) !=
          true,
    )) {
      return false;
    }
    final current = entity == null || '${entity['id']}' != ref.id
        ? null
        : scope == 'creator'
        ? registry.gallery.entity(ref.instanceId, 'creator', entity)
        : registry.gallery
              .present(SourceWork.fromJson(ref.instanceId, entity))
              .data;
    if (currentDescription != null &&
        !sourceActionAvailable(
          currentDescription,
          action,
          scope: scope,
          entity: current,
          workId: ref.id,
        )) {
      return false;
    }
    if (target is! String) return true;
    return galleryActionAppliesTo(description, target, current, scope: scope) &&
        galleryActionAppliesTo(
          currentDescription,
          target,
          current,
          scope: scope,
        );
  }

  if (!isCurrent(checkApplicability: true)) return false;
  final bookmark =
      scope == 'work' &&
          target == 'favorite' &&
          entity != null &&
          '${entity['id']}' == ref.id &&
          description != null &&
          SourceMutation.resolve(
                description,
                SourceActionBinding(action).operation!,
              ) ==
              SourceMutation.favorite
      ? registry.gallery.present(SourceWork.fromJson(ref.instanceId, entity))
      : null;
  Map<String, dynamic>? receipt;
  final saved =
      await showWowActionSheet<bool>(
        context: context,
        showDragHandle: !_editsSettings(action),
        bottomOnly: true,
        maxWidth: 640,
        builder: (_) => _ActionForm(
          registry,
          ref,
          action,
          initialValues,
          isCurrent,
          (value) => receipt = value,
        ),
      ) ??
      false;
  bool current() => context.mounted && isCurrent(checkApplicability: false);
  if (saved &&
      bookmark != null &&
      receipt != null &&
      context.mounted &&
      current()) {
    await finishGalleryBookmark(
      context,
      registry,
      bookmark,
      receipt!,
      current,
      wasFavorite: bookmark.isFavorite,
      journaled: action['confirmedWrite'] == true,
    );
  }
  if (saved && receipt != null) {
    onReceipt?.call(receipt!);
  }
  return saved;
}

class _ActionForm extends StatefulWidget {
  const _ActionForm(
    this.registry,
    this.ref,
    this.action,
    this.initialValues,
    this.isCurrent,
    this.onReceipt,
  );
  final ValueChanged<Map<String, dynamic>> onReceipt;
  final SourceRegistry registry;
  final WorkRef ref;
  final Map<String, dynamic> action;
  final Map<String, dynamic> initialValues;
  final bool Function({required bool checkApplicability}) isCurrent;
  @override
  State<_ActionForm> createState() => _ActionFormState();
}

class _ActionFormState extends State<_ActionForm> {
  Map<String, dynamic> _values = {};
  Map<String, dynamic> _loaded = const {};
  bool _busy = false, _ready = false;

  // Compare the values shown by GalleryFields. If an edit is reverted,
  // restore the original wire value (including absence) so saving a different
  // field cannot change the payload type, order, or default of this one.
  void _change(String key, dynamic value) {
    if (!_editsSettings(widget.action)) {
      _values[key] = value;
      return;
    }
    final field = BrowseControls.leafFields(
      _rawFields,
    ).where((field) => field['key'] == key).firstOrNull;
    Object? comparable(dynamic raw) {
      final v = raw ?? field?['default'];
      return switch (field?['type']) {
        'multiselect' => v is List ? v.toSet() : const <Object?>{},
        'orderedIds' =>
          v is List ? v.map((id) => '$id').toList() : const <String>[],
        'select' => v?.toString(),
        'boolean' => v == true,
        'tristate' => v,
        _ => v == null ? '' : '$v',
      };
    }

    if (!const DeepCollectionEquality().equals(
      comparable(_loaded[key]),
      comparable(value),
    )) {
      _values[key] = value;
    } else if (_loaded.containsKey(key)) {
      _values[key] = _loaded[key];
    } else {
      _values.remove(key);
    }
  }

  bool get _hasChanges =>
      !const DeepCollectionEquality().equals(_loaded, _values);

  bool get _canSave =>
      !_busy &&
      _ready &&
      _pending == null &&
      _current &&
      (!_editsSettings(widget.action) || _hasChanges);

  Object? _error;
  late final int _account;
  late final String _context, _proxy;
  ModalRoute<dynamic>? _route;
  List<Map<String, dynamic>> _rawFields = [];
  List<Map<String, dynamic>> get _fields => _rawFields
      .map((v) => widget.registry.presentUi(widget.ref.instanceId, v))
      .toList();
  Map<String, dynamic>? _pending;

  bool get _contextCurrent =>
      mounted &&
      _account == widget.registry.accountVersion(widget.ref.instanceId) &&
      _context == widget.registry.browseSessionContext(widget.ref.instanceId) &&
      _proxy == SystemProxyManager.instance.contextKey;

  bool get _current => _contextCurrent && (_route?.isCurrent ?? true);

  void _checkCurrent({bool checkApplicability = true}) {
    if (!_current) throw StateError(ht('hAccountChangedOpenAgain639'));
    if (!widget.isCurrent(checkApplicability: checkApplicability)) {
      _ready = false;
      throw StateError(ht('hNoActionsAvailable'));
    }
  }

  Future<void> _refreshPendingAfterFailure() async {
    if (!_current || widget.action['confirmedWrite'] != true) return;
    try {
      final pending = await widget.registry.pendingForm(
        widget.ref.instanceId,
        widget.ref.id,
        widget.action,
      );
      if (_current) _pending = pending;
    } catch (_) {
      // Reconciliation is best effort; keep the original operation error.
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route ??= ModalRoute.of(context);
  }

  @override
  void initState() {
    super.initState();
    _account = widget.registry.accountVersion(widget.ref.instanceId);
    _context = widget.registry.browseSessionContext(widget.ref.instanceId);
    _proxy = SystemProxyManager.instance.contextKey;
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _busy = true;
      _error = null;
      _ready = false;
    });
    try {
      _checkCurrent();
      final read = widget.action['read'];
      final values = read == null
          ? <String, dynamic>{}
          : await widget.registry.call(widget.ref.instanceId, '$read', {
              ...jsonMap(widget.action['parameters']),
              'id': widget.ref.id,
            });
      _checkCurrent();
      final pending = widget.action['confirmedWrite'] == true
          ? await widget.registry.pendingForm(
              widget.ref.instanceId,
              widget.ref.id,
              widget.action,
            )
          : null;
      _checkCurrent();
      if (mounted) {
        setState(() {
          _values = {
            ...jsonMap(widget.action['defaults']),
            ...values,
            ...widget.initialValues,
          };
          // GalleryFields replaces whole field values on each edit.
          _loaded = Map.of(_values);
          _ready = true;
          _pending = pending;
          _rawFields = values['fields'] is List
              ? jsonMaps(values['fields'])
              : jsonMaps(widget.action['fields']);
        });
      }
    } catch (error) {
      await _refreshPendingAfterFailure();
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirm() async {
    setState(() => _busy = true);
    try {
      _checkCurrent();
      final result = await widget.registry.confirmPendingForm(
        widget.ref.instanceId,
        widget.ref.id,
        widget.action,
        expectedFingerprint: _pending?['_hostFingerprint'] as String?,
      );
      _checkCurrent(checkApplicability: false);
      if (result['confirmed'] == true && mounted) {
        Navigator.pop(context, true);
        return;
      }
      if (mounted) {
        setState(
          () => _error = widget.registry.responseError(
            widget.ref.instanceId,
            result,
            ht('rExtraOriginalSiteStateDoesNotMatchThis29'),
            code: 'pending_write',
          ),
        );
      }
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    // A tap can arrive before the previous state change has rebuilt the button.
    if (!_canSave) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      _checkCurrent();
      final result = await widget.registry.call(
        widget.ref.instanceId,
        SourceActionBinding(widget.action).operation!,
        {
          ..._values,
          ...jsonMap(widget.action['parameters']),
          'id': widget.ref.id,
        },
      );
      _checkCurrent(checkApplicability: false);
      if (widget.action['confirmedWrite'] == true &&
          result['confirmed'] != true) {
        throw widget.registry.responseError(
          widget.ref.instanceId,
          result,
          ht('rExtraResultNeedsVerificationCheckTheOriginalSite21'),
          code: 'pending_write',
        );
      }
      widget.onReceipt(result);
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      await _refreshPendingAfterFailure();
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final title = Text(
      '${widget.registry.presentUi(widget.ref.instanceId, widget.action)['label']}',
      style: Theme.of(context).textTheme.titleLarge,
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        8,
        16,
        16 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_editsSettings(widget.action))
              Row(
                children: [
                  Expanded(child: title),
                  CloseButton(
                    onPressed: () {
                      if (_route?.isCurrent == true) {
                        Navigator.pop(context, false);
                      }
                    },
                  ),
                ],
              )
            else
              title,
            if (_busy) const LinearProgressIndicator(),
            if (_error != null) SourceFailure(_error!, retry: _load),
            if (_values['warning'] != null)
              Text(
                '${widget.registry.presentUi(widget.ref.instanceId, _values)['warning']}',
              ),
            if (_pending != null) ...[
              Text(ht('hPreviousSubmissionNeedsVerificationNoFurtherWrite427')),
              TextButton(
                onPressed: _busy || !_current ? null : _confirm,
                child: Text(ht('hReloadAndVerifyResult665')),
              ),
            ],
            if (!_busy && _ready && _contextCurrent)
              GalleryFields(
                fields: _fields,
                values: _values,
                onChanged: (key, value) => setState(() => _change(key, value)),
              ),
            FilledButton(
              onPressed: _canSave ? _save : null,
              child: Text(
                widget.action['parameters'] is Map &&
                        widget.action['parameters']['delete'] == true
                    ? ht('hConfirmDeletion416')
                    : ht('hSave44'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
