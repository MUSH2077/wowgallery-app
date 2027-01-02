import 'package:flutter/foundation.dart';

import '../../../plugins/plugin_runtime.dart';
import 'surface_spec.dart';

typedef SurfaceRenderLoader =
    Future<Map<String, dynamic>> Function({
      required String surfaceId,
      required Map<String, dynamic> params,
      required Map<String, dynamic> state,
      required PluginCancellation cancellation,
    });

typedef SurfaceActionInvoker =
    Future<Map<String, dynamic>> Function({
      required String surfaceId,
      required String event,
      required Map<String, dynamic> payload,
      required Map<String, dynamic> state,
      required PluginCancellation cancellation,
    });

enum SurfaceLoadPhase { initial, loading, ready, error }

/// State machine for a declarative plugin surface.
/// Handles initial load, pull-to-refresh, cursor pagination, partial state
/// patches, and automatic cancellation when switching source or disposing.
class SurfaceController extends ChangeNotifier {
  SurfaceController({
    required this.surfaceId,
    required this.loader,
    required this.actionInvoker,
    this.initialParams = const {},
  });

  final String surfaceId;
  final SurfaceRenderLoader loader;
  final SurfaceActionInvoker actionInvoker;
  final Map<String, dynamic> initialParams;

  SurfaceLoadPhase _phase = SurfaceLoadPhase.initial;
  SurfaceViewSpec? _view;
  Map<String, dynamic> _state = <String, dynamic>{};
  List<String> _warnings = const [];
  String? _errorMessage;
  String? _paginationError;
  bool _loadingMore = false;
  bool _disposed = false;
  PluginCancellation? _activeCancellation;

  SurfaceLoadPhase get phase => _phase;
  SurfaceViewSpec? get view => _view;
  Map<String, dynamic> get state => Map.unmodifiable(_state);
  List<String> get warnings => _warnings;
  String? get errorMessage => _errorMessage;
  String? get paginationError => _paginationError;
  bool get isLoadingMore => _loadingMore;

  void _cancelActive(PluginCancellationReason reason) {
    _activeCancellation?.cancel(reason: reason);
    _activeCancellation = null;
  }

  void _notifySafe() {
    if (!_disposed) notifyListeners();
  }

  void setLocalStateValue(String key, Object? value) {
    _state = {..._state, key: value};
    _notifySafe();
  }

  Future<void> load({bool keepPrevious = false}) async {
    _cancelActive(PluginCancellationReason.selectionChanged);
    final cancellation = PluginCancellation();
    _activeCancellation = cancellation;

    if (!keepPrevious || _view == null) {
      _phase = SurfaceLoadPhase.loading;
      _errorMessage = null;
      _notifySafe();
    }

    try {
      final raw = await loader(
        surfaceId: surfaceId,
        params: initialParams,
        state: _state,
        cancellation: cancellation,
      );
      if (cancellation.isCancelled || _disposed) return;
      final parsed = SurfaceSpecValidator.parse(raw);
      _view = parsed.view;
      _state = {..._state, ...parsed.view.state};
      _warnings = parsed.warnings;
      _errorMessage = null;
      _paginationError = null;
      _phase = SurfaceLoadPhase.ready;
      _notifySafe();
    } catch (error) {
      if (cancellation.isCancelled || _disposed) return;
      _errorMessage = error.toString();
      // Preserve previously rendered content on refresh failure so users
      // never lose their current feed position to a transient error.
      _phase = keepPrevious && _view != null
          ? SurfaceLoadPhase.ready
          : SurfaceLoadPhase.error;
      _notifySafe();
    }
  }

  /// Dispatches a plugin event (`onAction`) and applies view replacement,
  /// state patch, or cursor pagination append. Returns an optional follow-up
  /// host action (e.g. `toast` or `navigate_surface`).
  Future<SurfaceActionSpec?> dispatchEvent(
    String event, {
    Map<String, dynamic> payload = const {},
    bool isPagination = false,
  }) async {
    if (isPagination && _loadingMore) return null;
    if (isPagination) {
      _loadingMore = true;
      _paginationError = null;
      _notifySafe();
    }
    final cancellation = PluginCancellation();
    _activeCancellation = cancellation;
    try {
      final result = await actionInvoker(
        surfaceId: surfaceId,
        event: event,
        payload: payload,
        state: _state,
        cancellation: cancellation,
      );
      if (cancellation.isCancelled || _disposed) return null;

      if (result['patchState'] is Map) {
        _state = {
          ..._state,
          ...Map<String, dynamic>.from(result['patchState'] as Map),
        };
      }
      if (result['view'] is Map) {
        final parsed = SurfaceSpecValidator.parse(
          Map<String, dynamic>.from(result['view'] as Map),
        );
        _view = parsed.view;
        _warnings = parsed.warnings;
        _phase = SurfaceLoadPhase.ready;
      } else if (result['appendItems'] is Map && _view != null) {
        final append = Map<String, dynamic>.from(result['appendItems'] as Map);
        final targetId = append['targetId']?.toString() ?? '';
        final appendWarnings = <String>[];
        final extraCards = <SurfaceMediaCardSpec>[
          for (final item in (append['items'] as List? ?? const []))
            if (SurfaceMediaCardSpec.tryParse(item, appendWarnings)
                case final card?)
              card,
        ];
        final nextPage = SurfacePagination.tryParse(append['pagination']);
        _view = _view!.appendItemsToTarget(targetId, extraCards, nextPage);
        if (appendWarnings.isNotEmpty) {
          _warnings = [..._warnings, ...appendWarnings];
        }
      }

      SurfaceActionSpec? followUp;
      if (result['action'] is Map) {
        final actionWarnings = <String>[];
        followUp = SurfaceActionSpec.tryParse(result['action'], actionWarnings);
      }
      _errorMessage = null;
      if (isPagination) _paginationError = null;
      _notifySafe();
      return followUp;
    } catch (error) {
      if (cancellation.isCancelled || _disposed) return null;
      _errorMessage = error.toString();
      if (isPagination) _paginationError = error.toString();
      if (_view == null) _phase = SurfaceLoadPhase.error;
      _notifySafe();
      return SurfaceActionSpec(
        type: 'toast',
        message: '插件操作失败：$error',
        tone: SurfaceSemanticTone.danger,
      );
    } finally {
      if (isPagination) {
        _loadingMore = false;
        _notifySafe();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _cancelActive(PluginCancellationReason.disposed);
    super.dispose();
  }
}
