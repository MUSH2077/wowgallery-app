import '../../core/haptics.dart';
import 'package:wowgallery/plugins/source_operation_policy.dart';
import '../../core/host_strings.dart';
import '../../core/design_tokens.dart';
import '../../shared/widgets/gallery_panels.dart';
import '../../shared/widgets/wow_components.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';
import 'gallery_rich_text.dart';
import 'gallery_catalog.dart';
import 'gallery_viewer.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import '../../plugins/source_registry.dart';
import '../../plugins/plugin_runtime.dart';
import 'source_widgets.dart';

/// Comment controls in a work detail select its tab instead of opening a route.
class GalleryCommentTabScope extends InheritedWidget {
  const GalleryCommentTabScope({
    required this.work,
    required this.showComments,
    required super.child,
    super.key,
  });

  final WorkRef work;
  final VoidCallback showComments;

  @override
  bool updateShouldNotify(GalleryCommentTabScope oldWidget) =>
      work != oldWidget.work || showComments != oldWidget.showComments;
}

Future<void> openGalleryComments(
  BuildContext context,
  SourceRegistry registry,
  WorkRef work,
) async {
  final tab = context.getInheritedWidgetOfExactType<GalleryCommentTabScope>();
  if (tab != null &&
      tab.work.instanceId == work.instanceId &&
      tab.work.id == work.id) {
    tab.showComments();
    return;
  }
  await Navigator.of(context).push(
    MaterialPageRoute<void>(builder: (_) => GalleryComments(registry, work)),
  );
}

class GalleryComments extends StatefulWidget {
  const GalleryComments(
    this.registry,
    this.work, {
    this.parentId,
    this.parent,
    this.readOnly = false,
    this.embedded = false,
    this.shareScroll = false,
    this.creatorId,
    this.videoDuration,
    this.onVideoTimestamp,
    super.key,
  });
  final SourceRegistry registry;
  final WorkRef work;
  final String? parentId;
  final Map<String, dynamic>? parent;
  final bool readOnly;
  final bool embedded;
  final bool shareScroll;
  final String? creatorId;
  final Duration? videoDuration;
  final ValueChanged<Duration>? onVideoTimestamp;
  @override
  State<GalleryComments> createState() => _GalleryCommentsState();
}

class _GalleryCommentsState extends State<GalleryComments>
    with SingleTickerProviderStateMixin {
  final _text = TextEditingController();
  final _composerFocus = FocusNode();
  final _scroll = ScrollController();
  final _images = <SelectedCommentImage>[];
  final _mentions = <String, String>{};
  final _commentWrites = <String>{};
  final _commentPatches = <String, Map<String, dynamic>>{};
  final _optimisticLikes = <String, Map<String, dynamic>>{};
  final _expandedComments = <String>{};
  Map<String, dynamic>? _reply;
  Map<String, dynamic>? _activeThread;
  late final AnimationController _threadController;
  List<Map<String, dynamic>> _items = [], _emojis = [];
  List<Map<String, dynamic>> _emojiPackages = [];
  int _selectedEmojiPackage = 0;
  bool _emojiPanelOpen = false;
  bool _emojiLoading = false;
  bool _emojiLoaded = false;
  double _keyboardHeight = 260;
  List<Map<String, dynamic>> _continuations = [];
  SourceDescription? _description;
  SourceComments? get _comments => _description == null
      ? null
      : SourceComments(_description!, widget.work.id);
  Map<String, dynamic> get _feed => _comments?.feed ?? {};
  Map<String, dynamic> get _editor => _comments?.editor ?? {};
  bool get _hasThread => _comments?.replies != null;

  String _sort = 'hot';
  PluginCancellation? _readCancellation;
  Map<String, dynamic> _threadParent = {};
  String _draftNamespace = '';
  int _account = 0, _generation = 0;
  Map<String, dynamic>? _pending;
  Object? _cursor, _error;
  bool _loading = false,
      _draftReady = false,
      _sending = false,
      _switchingReply = false,
      _canSend = false,
      _sentSuccessfully = false;
  Timer? _draftTimer;
  bool get _composerBusy => _sending || _switchingReply;
  String? get _replyId => _reply?['id']?.toString() ?? widget.parentId;
  String get _draftKey => '$_draftNamespace${widget.work.id}:${_replyId ?? ''}';
  @override
  void initState() {
    super.initState();
    _threadController = AnimationController(
      vsync: this,
      duration: WowDesignTokens.standardMotion,
    );
    _composerFocus.addListener(_onComposerFocusChanged);
    _account = widget.registry.accountVersion(widget.work.instanceId);
    _text.text =
        '${jsonMap(widget.registry.gallery.local(widget.work.instanceId)['drafts'])[_draftKey] ?? ''}';
    widget.registry.gallery.addListener(_refresh);
    _scroll.addListener(() => _loadMoreIfNearEnd(_scroll.position));
    _load();
  }

  void _onComposerFocusChanged() {
    if (_composerFocus.hasFocus && _emojiPanelOpen && mounted) {
      setState(() => _emojiPanelOpen = false);
    }
  }

  void _loadMoreIfNearEnd(ScrollMetrics metrics) {
    if (!widget.registry.dataSaver() &&
        _error == null &&
        metrics.extentAfter < 300 &&
        _cursor != null &&
        !_loading) {
      unawaited(_load(more: true));
    }
  }

  void _refresh() {
    if (_account != widget.registry.accountVersion(widget.work.instanceId)) {
      _draftTimer?.cancel();
      unawaited(
        _saveDraft().catchError((Object error) {
          FlutterError.reportError(
            FlutterErrorDetails(
              exception: error,
              library: 'gallery comment drafts',
            ),
          );
        }),
      );
      ++_generation;
      _readCancellation?.cancel(
        reason: PluginCancellationReason.accountChanged,
      );
      _account = widget.registry.accountVersion(widget.work.instanceId);
      _text.clear();
      _items = [];
      _emojis = [];
      _emojiPackages = [];
      _selectedEmojiPackage = 0;
      _emojiPanelOpen = false;
      _emojiLoading = false;
      _emojiLoaded = false;
      _activeThread = null;
      _threadController.value = 0;
      _releaseImages();
      _mentions.clear();
      _commentWrites.clear();
      _commentPatches.clear();
      _optimisticLikes.clear();
      _expandedComments.clear();
      _description = null;
      _reply = null;
      _threadParent = {};
      _continuations = [];
      _cursor = null;
      _pending = null;
      _sending = false;
      _switchingReply = false;
      _canSend = false;
      _draftNamespace = '';
      _draftReady = false;
      _loading = false;
      if (widget.registry.accountNeedsLogin(widget.work.instanceId)) {
        _error = PluginExecutionException(
          ht('hSessionExpiredSignInAgainInSource172'),
          code: 'auth',
        );
      } else {
        unawaited(_load());
      }
    }
    if (mounted) setState(() {});
  }

  Future<void> _saveDraft([String? text]) {
    if (!_draftReady) return Future.value();
    final value = text ?? _text.text;
    final key = _draftKey;
    return widget.registry.gallery.updateLocal(
      widget.work.instanceId,
      (state) => {
        ...state,
        'drafts': {...jsonMap(state['drafts']), key: value},
      },
    );
  }

  Future<void> _load({bool more = false, Object? continuation}) async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    final generation = ++_generation, account = _account;
    final cancellation = _readCancellation = PluginCancellation();
    try {
      final description = await widget.registry.describe(
        widget.registry.store.find(widget.work.instanceId),
      );
      final comments = SourceComments(description, widget.work.id);
      final editor = comments.editor;
      final feed = comments.feed;
      final operation = widget.parentId == null
          ? comments.read
          : comments.replies;
      if (operation == null) {
        throw const PluginExecutionException('评论不可用', code: 'unsupported');
      }
      final canSend =
          !widget.readOnly &&
          comments.send != null &&
          (widget.parentId == null || comments.canReply);
      if (canSend && editor['identityOperation'] != null) {
        await widget.registry.call(
          widget.work.instanceId,
          '${editor['identityOperation']}',
          {},
          cancellation: cancellation,
        );
      }
      final namespace = editor['draftScope'] == 'account'
          ? canSend
                ? '${await widget.registry.interactionAccount(widget.work.instanceId, '${editor['accountCredential'] ?? 'userId'}')}/'
                : 'anonymous/'
          : '';
      if (!mounted || generation != _generation || account != _account) return;
      if (_draftNamespace != namespace) {
        _draftNamespace = namespace;
        _text.text =
            '${jsonMap(widget.registry.gallery.local(widget.work.instanceId)['drafts'])[_draftKey] ?? ''}';
      }
      _description = description;
      _draftReady = true;
      _canSend = canSend;
      await _readPending();
      cancellation.check();
      final result = await widget.registry
          .call(widget.work.instanceId, operation, {
            'id': widget.parentId ?? widget.work.id,
            if (feed['threads'] == true && widget.parentId != null)
              'workId': widget.work.id,
            if (feed['sorts'] is List && widget.parentId == null) 'sort': _sort,
            if (more) 'cursor': continuation ?? _cursor,
          }, cancellation: cancellation);
      if (mounted && generation == _generation && account == _account) {
        setState(() {
          _emojis = description.commentEmojis;
          if (!more) {
            _commentPatches.clear();
            _optimisticLikes.clear();
          }
          final parent = jsonMap(result['parent']);
          if (parent.isNotEmpty || !more) _threadParent = parent;
          final continuationKey = jsonEncode(continuation);
          final continuations = <String, Map<String, dynamic>>{
            if (more)
              for (final item in _continuations)
                if (jsonEncode(item) != continuationKey) jsonEncode(item): item,
            for (final item in jsonMaps(result['continuations']))
              jsonEncode(item): item,
          };
          _continuations = continuations.values.toList();
          final known = more ? _items.map((v) => v['id']).toSet() : <dynamic>{};
          _items = [
            if (more) ..._items,
            ...jsonMaps(result['comments']).where((v) => known.add(v['id'])),
          ];
          if (continuation == null) _cursor = result['cursor'];
        });
      }
    } catch (error) {
      if (mounted && generation == _generation && account == _account) {
        setState(() => _error = error);
      }
    } finally {
      if (mounted && generation == _generation && account == _account) {
        setState(() => _loading = false);
      }
    }
  }

  int get _imageLimit =>
      _replyId == null && _canSend ? _comments?.imageLimit ?? 0 : 0;

  void _releaseImages() {
    final images = _images.toList();
    _images.clear();
    for (final image in images) {
      unawaited(
        image.close().catchError((Object error) {
          FlutterError.reportError(FlutterErrorDetails(exception: error));
        }),
      );
    }
  }

  Future<void> _pickImage() async {
    if (_composerBusy || _images.length >= _imageLimit) return;
    final account = _account;
    try {
      final image = await widget.registry.pickCommentImage(widget.work);
      if (image == null) return;
      if (!mounted ||
          account != _account ||
          _composerBusy ||
          _images.length >= _imageLimit) {
        await image.close();
        return;
      }
      setState(() => _images.add(image));
    } catch (error) {
      if (mounted && account == _account) setState(() => _error = error);
    }
  }

  void _changeSort(String sort) {
    if (sort == _sort) return;
    _readCancellation?.cancel(
      reason: PluginCancellationReason.selectionChanged,
    );
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() {
      _sort = sort;
      _items = [];
      _continuations = [];
      _cursor = null;
      _loading = false;
    });
    unawaited(_load());
  }

  Future<void> _readPending() async {
    if (_editor.isEmpty) return;
    final account = _account;
    final draft = _draftKey;
    final pending = await widget.registry.pendingInteraction(
      widget.work.instanceId,
      '${_editor['accountCredential'] ?? 'userId'}',
      '${_editor['operation'] ?? 'sendComment'}',
      '${widget.work.id}:${_replyId ?? ''}',
    );
    if (mounted && account == _account && draft == _draftKey) {
      setState(() => _pending = pending);
    }
  }

  Future<void> _checkPending() async {
    if (_pending == null ||
        _editor['confirmOperation'] == null ||
        _pending!['createdId'] == null) {
      return;
    }
    final account = _account;
    setState(() => _sending = true);
    try {
      final result = await widget.registry.confirmPendingReply(
        widget.work.instanceId,
        widget.work.id,
        _replyId,
        '${_pending!['createdId']}',
      );
      if (account != _account || !mounted) return;
      if (result['confirmed'] == true) {
        if (result['draftHash'] ==
            sha256.convert(utf8.encode(_text.text.trim())).toString()) {
          final draftKey = _draftKey;
          final hash = result['draftHash'];
          _sentSuccessfully = true;
          _text.clear();
          _mentions.clear();
          if (_replyId == null) _releaseImages();
          await widget.registry.gallery.updateLocal(widget.work.instanceId, (
            state,
          ) {
            final drafts = jsonMap(state['drafts']);
            if (drafts[draftKey] is String &&
                hash ==
                    sha256
                        .convert(utf8.encode('${drafts[draftKey]}'.trim()))
                        .toString()) {
              drafts.remove(draftKey);
            }
            return {...state, 'drafts': drafts};
          });
        }
        await _readPending();
        await _load();
      } else {
        setState(
          () => _error = PluginExecutionException(
            ht('hReplyResultNeedsVerificationCheckTheOriginal252'),
            code: 'pending_write',
          ),
        );
      }
    } catch (error) {
      if (mounted && account == _account) setState(() => _error = error);
    } finally {
      if (mounted && account == _account) setState(() => _sending = false);
    }
  }

  Future<void> _send() async {
    if (!_canSend || (_replyId != null && _comments?.canReply != true)) return;
    if ((_text.text.trim().isEmpty && (_images.isEmpty || _replyId != null)) ||
        _composerBusy) {
      return;
    }
    final sentText = _text.text;
    final sentKey = _draftKey;
    final parentId = _replyId;
    final rootId = _reply?['rootId'] ?? widget.parentId ?? parentId;
    final threadPage = _reply?['threadPage'];
    final images = parentId == null
        ? _images.toList()
        : <SelectedCommentImage>[];
    final mentions = Map<String, String>.of(_mentions);
    final account = _account;
    _draftTimer?.cancel();
    setState(() {
      _sending = true;
      _sentSuccessfully = false;
      _error = null;
    });
    try {
      await _saveDraft();
      final validate = _editor['validateOperation'];
      if (validate != null) {
        final result = await widget.registry.call(
          widget.work.instanceId,
          '$validate',
          {'text': sentText.trim()},
        );
        if (result['valid'] != true) {
          throw widget.registry.responseError(
            widget.work.instanceId,
            result,
            ht('rExtraInvalidReplyContent19'),
            code: 'query',
          );
        }
      }
      if (account != _account || !mounted) return;
      final parameters = <String, dynamic>{
        'id': widget.work.id,
        'text': sentText.trim(),
        if (parentId != null) 'parentId': parentId,
        if (_feed['threads'] == true && rootId is String) 'rootId': rootId,
        if (_feed['threads'] == true && threadPage is int)
          'threadPage': threadPage,
        if (mentions.isNotEmpty) 'mentions': mentions,
      };
      final result = images.isEmpty
          ? await widget.registry.call(
              widget.work.instanceId,
              '${_editor['operation'] ?? 'sendComment'}',
              parameters,
            )
          : await widget.registry.sendCommentWithImages(
              widget.work,
              parameters,
              images,
            );
      if (account != _account) return;
      if (_editor.isNotEmpty && result['confirmed'] != true) {
        throw widget.registry.responseError(
          widget.work.instanceId,
          result,
          ht('rExtraReplyResultNeedsVerificationDoNotSend18'),
          code: 'pending_write',
        );
      }
      _sentSuccessfully = true;
      if (mounted) _text.clear();
      await widget.registry.gallery.updateLocal(widget.work.instanceId, (
        state,
      ) {
        final drafts = jsonMap(state['drafts']);
        if (drafts[sentKey] == sentText) drafts.remove(sentKey);
        return {...state, 'drafts': drafts};
      });
      if (!mounted || account != _account) return;
      _text.clear();
      _mentions.clear();
      if (parentId == null) _releaseImages();
      setState(() => _reply = null);
      _text.text =
          '${jsonMap(widget.registry.gallery.local(widget.work.instanceId)['drafts'])[_draftKey] ?? ''}';
      await _load();
    } catch (error) {
      if (mounted && account == _account) {
        await _readPending();
        if (mounted && account == _account) setState(() => _error = error);
      }
    } finally {
      if (mounted && account == _account) setState(() => _sending = false);
    }
  }

  @override
  void dispose() {
    _readCancellation?.cancel(reason: PluginCancellationReason.disposed);
    widget.registry.gallery.removeListener(_refresh);
    _draftTimer?.cancel();
    final text = _text.text;
    if (!_sentSuccessfully || text.isNotEmpty) {
      unawaited(
        _saveDraft(text).catchError((Object error) {
          FlutterError.reportError(
            FlutterErrorDetails(
              exception: error,
              library: 'gallery comment drafts',
            ),
          );
        }),
      );
    }
    _text.dispose();
    _composerFocus.removeListener(_onComposerFocusChanged);
    _composerFocus.dispose();
    _threadController.dispose();
    _releaseImages();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _replyTo(Map<String, dynamic>? item) async {
    if (_composerBusy) return;
    final account = _account;
    setState(() => _switchingReply = true);
    _draftTimer?.cancel();
    try {
      await _saveDraft();
      if (!mounted || account != _account) return;
      if (_feed.isNotEmpty) {
        _mentions.clear();
      }
      setState(() => _reply = item);
      _text.text =
          '${jsonMap(widget.registry.gallery.local(widget.work.instanceId)['drafts'])[_draftKey] ?? ''}';
      await _readPending();
      if (mounted && item != null && _feed.isNotEmpty) {
        _composerFocus.requestFocus();
      }
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _switchingReply = false);
    }
  }

  bool _hidden(Map<String, dynamic> item) =>
      widget.registry.gallery.commentHidden(
        widget.work.instanceId,
        '${item['id']}',
        authorId: '${jsonMap(item['author'])['id']}',
      );
  Future<void> _menu(Map<String, dynamic> item, String action) async {
    try {
      if (action == 'delete') {
        final account = _account;
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(hostLabel('删除这条评论？')),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(hostLabel('取消')),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(hostLabel('删除')),
              ),
            ],
          ),
        );
        if (confirmed == true && mounted && account == _account) {
          await _actOnComment(item, deleting: true);
        }
      } else if (action == 'copy') {
        await Clipboard.setData(ClipboardData(text: '${item['text'] ?? ''}'));
      } else {
        await widget.registry.gallery.block(
          widget.work.instanceId,
          action == 'author' ? 'creator' : 'comment',
          action == 'author'
              ? '${jsonMap(item['author'])['id']}'
              : '${item['id']}',
        );
      }
    } catch (error) {
      if (mounted) setState(() => _error = error);
    }
  }

  SourceInteraction? _commentAction(String field) => _description?.interactions
      .where(
        (action) =>
            action.id == _feed[field] &&
            action.enabled &&
            _comments?.readOnly != true &&
            _description!.capabilities.supports(action.operation),
      )
      .firstOrNull;

  Future<void> _actOnComment(
    Map<String, dynamic> item, {
    bool deleting = false,
  }) async {
    final action = _commentAction(
      deleting ? 'deleteInteraction' : 'likeInteraction',
    );
    if (action == null || widget.readOnly) return;
    final id = '${item['id']}';
    if (!_commentWrites.add(id)) return;
    final instanceId = widget.work.instanceId, account = _account;
    final parameters = <String, dynamic>{
      'id': 'comment:$id',
      'workId': widget.work.id,
      if (item['rootId'] is String) 'rootId': item['rootId'],
      if (item['threadPage'] is int) 'threadPage': item['threadPage'],
    };
    final currentLiked = item['isLiked'] == true;
    final desired = !deleting && !currentLiked;
    if (!deleting) {
      unawaited(WowHaptics.lightImpact());
      final currentLikes = item['likes'] is int ? item['likes'] as int : 0;
      final optimisticLikes = math.max(0, currentLikes + (desired ? 1 : -1));
      setState(() {
        _error = null;
        _optimisticLikes[id] = {
          action.stateKey: desired,
          if (item['likes'] is int) 'likes': optimisticLikes,
        };
      });
    } else {
      setState(() => _error = null);
    }
    try {
      final before = await widget.registry.call(
        instanceId,
        action.read,
        parameters,
      );
      if (!mounted || account != _account) return;
      if (!action.accepts(before[action.stateKey])) {
        throw const PluginExecutionException('评论状态暂时无法核对', code: 'content');
      }
      final result = before[action.stateKey] == desired
          ? before
          : await widget.registry.call(instanceId, action.operation, {
              ...parameters,
              'value': desired,
            });
      if (!mounted || account != _account) return;
      if (result[action.stateKey] != desired ||
          (before[action.stateKey] != desired && result['confirmed'] != true)) {
        throw widget.registry.responseError(
          instanceId,
          result,
          hostLabel('评论操作待核对'),
          code: 'unconfirmed',
        );
      }
      setState(() {
        _optimisticLikes.remove(id);
        _commentPatches[id] = result;
      });
    } catch (error) {
      if (mounted && account == _account) {
        setState(() {
          _optimisticLikes.remove(id);
          _error = error;
        });
      }
    } finally {
      if (mounted && account == _account) {
        setState(() => _commentWrites.remove(id));
      }
    }
  }

  Future<void> _toggleEmojiPanel() async {
    if (_composerBusy) return;
    if (_emojiPanelOpen) {
      setState(() => _emojiPanelOpen = false);
      _composerFocus.requestFocus();
      return;
    }
    _composerFocus.unfocus();
    setState(() => _emojiPanelOpen = true);
    await _ensureEmojiPackages();
  }

  Future<void> _ensureEmojiPackages() async {
    if (_emojiLoaded || _emojiLoading) return;
    final account = _account;
    final operation = _editor['emojiOperation'];
    if (operation is! String) {
      if (_emojis.isNotEmpty) {
        setState(() {
          _emojiPackages = [
            {
              'id': 'default',
              'name': ht('hChooseEmoji561'),
              'size': 1,
              'emojis': _emojis,
            },
          ];
          _emojiLoaded = true;
        });
      }
      return;
    }
    setState(() => _emojiLoading = true);
    try {
      final result = await widget.registry.call(
        widget.work.instanceId,
        operation,
        {},
      );
      if (!mounted || account != _account) return;
      final rawPackages = jsonMaps(result['packages']);
      final packages = <Map<String, dynamic>>[];
      for (final pkg in rawPackages) {
        final items = jsonMaps(pkg['emojis']);
        if (items.isNotEmpty) {
          packages.add({
            'id': '${pkg['id'] ?? packages.length}',
            'name': '${pkg['name'] ?? ''}',
            if (pkg['resource'] is Map) 'resource': pkg['resource'],
            'size': pkg['size'] is int ? pkg['size'] : 1,
            'emojis': items,
          });
        }
      }
      if (packages.isEmpty) {
        final flat = jsonMaps(result['emojis']);
        if (flat.isNotEmpty) {
          packages.add({
            'id': 'default',
            'name': ht('hChooseEmoji561'),
            'size': 1,
            'emojis': flat,
          });
        }
      }
      setState(() {
        _emojiPackages = packages;
        _selectedEmojiPackage = 0;
        _emojiLoaded = true;
      });
    } catch (error) {
      if (mounted && account == _account) {
        setState(() {
          _emojiPanelOpen = false;
          _error = error;
        });
      }
    } finally {
      if (mounted && account == _account) {
        setState(() => _emojiLoading = false);
      }
    }
  }

  Widget _buildEmojiPanel(double maxHeight) {
    final tokens = WowDesignTokens.of(context);
    final panelHeight = math
        .min(_keyboardHeight, maxHeight)
        .clamp(140.0, 340.0);
    if (_emojiLoading) {
      return SizedBox(
        height: panelHeight,
        child: const Center(child: CircularProgressIndicator()),
      );
    }
    if (_emojiPackages.isEmpty) {
      return SizedBox(
        height: 88,
        child: Center(
          child: Text(
            hostLabel('暂无可用表情'),
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: tokens.muted),
          ),
        ),
      );
    }
    final activeIndex = _selectedEmojiPackage.clamp(
      0,
      _emojiPackages.length - 1,
    );
    final activePackage = _emojiPackages[activeIndex];
    final items = jsonMaps(activePackage['emojis']);
    final isLarge = (activePackage['size'] as int? ?? 1) >= 2;
    return SizedBox(
      height: panelHeight,
      child: Column(
        children: [
          Divider(height: 1, color: tokens.border.withValues(alpha: 0.5)),
          Expanded(
            child: GridView.builder(
              key: ValueKey(('emoji-grid', activePackage['id'])),
              padding: const EdgeInsets.all(WowDesignTokens.space8),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: isLarge ? 4 : 7,
                mainAxisSpacing: 6,
                crossAxisSpacing: 6,
                childAspectRatio: isLarge ? 0.92 : 1,
              ),
              itemCount: items.length,
              itemBuilder: (context, index) {
                final emoji = items[index];
                final token = '${emoji['token']}';
                final label = '${emoji['label'] ?? ''}'.trim();
                return InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: _composerBusy
                      ? null
                      : () => unawaited(_insertText(token)),
                  child: Tooltip(
                    message: token,
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: emoji['resource'] is! Map
                          ? Center(
                              child: Text(
                                token,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            )
                          : Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Expanded(
                                  child: SourceImage(
                                    registry: widget.registry,
                                    ref: AssetRef(
                                      widget.work,
                                      'emoji-$token',
                                      quality: 'thumbnail',
                                    ),
                                    asset: {
                                      'thumbnailResource': emoji['resource'],
                                      'thumbnailUrl': jsonMap(
                                        emoji['resource'],
                                      )['locator'],
                                    },
                                    failure: Center(
                                      child: Text(
                                        token,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: Theme.of(
                                          context,
                                        ).textTheme.labelSmall,
                                      ),
                                    ),
                                  ),
                                ),
                                if (isLarge && label.isNotEmpty) ...[
                                  const SizedBox(height: 2),
                                  Text(
                                    label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelSmall
                                        ?.copyWith(
                                          fontSize: 10,
                                          color: tokens.muted,
                                        ),
                                  ),
                                ],
                              ],
                            ),
                    ),
                  ),
                );
              },
            ),
          ),
          if (_emojiPackages.length > 1)
            Container(
              height: 44,
              decoration: BoxDecoration(
                color: tokens.subtle,
                border: Border(
                  top: BorderSide(color: tokens.border.withValues(alpha: 0.45)),
                ),
              ),
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                itemCount: _emojiPackages.length,
                itemBuilder: (context, index) {
                  final pkg = _emojiPackages[index];
                  final selected = index == activeIndex;
                  final resource = pkg['resource'];
                  return Padding(
                    padding: const EdgeInsets.only(right: 4),
                    child: Material(
                      color: selected
                          ? Theme.of(context).colorScheme.primaryContainer
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(10),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: () =>
                            setState(() => _selectedEmojiPackage = index),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          child: Center(
                            child: resource is Map
                                ? SizedBox.square(
                                    dimension: 24,
                                    child: SourceImage(
                                      registry: widget.registry,
                                      ref: AssetRef(
                                        widget.work,
                                        'emoji-pkg-${pkg['id']}',
                                        quality: 'thumbnail',
                                      ),
                                      asset: {
                                        'thumbnailResource': resource,
                                        'thumbnailUrl': resource['locator'],
                                      },
                                      failure: Text(
                                        '${pkg['name']}',
                                        maxLines: 1,
                                        style: Theme.of(
                                          context,
                                        ).textTheme.labelSmall,
                                      ),
                                    ),
                                  )
                                : Text(
                                    '${pkg['name']}',
                                    maxLines: 1,
                                    style: Theme.of(
                                      context,
                                    ).textTheme.labelSmall,
                                  ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _insertText(String token) async {
    final selection = _text.selection;
    final start = selection.isValid ? selection.start : _text.text.length;
    final end = selection.isValid ? selection.end : _text.text.length;
    final text = _text.text.replaceRange(start, end, token);
    if (text.length > ((_editor['maxLength'] as num?)?.toInt() ?? 1000)) return;
    _text.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: start + token.length),
    );
    try {
      await _saveDraft();
    } catch (error) {
      if (mounted) setState(() => _error = error);
    }
  }

  Future<void> _mentionPicker() async {
    final operation = _editor['mentionOperation'];
    if (operation is! String || _composerBusy) return;
    final account = _account, replyId = _replyId;
    final selected = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      builder: (context) => _CommentMentionPicker(
        search: (query, cancellation) => widget.registry.call(
          widget.work.instanceId,
          operation,
          {'query': query},
          cancellation: cancellation,
        ),
      ),
    );
    if (selected == null ||
        !mounted ||
        account != _account ||
        _replyId != replyId ||
        _composerBusy) {
      return;
    }
    final name = selected['name'], id = selected['id'];
    if (name is! String || id is! String || _mentions.length >= 20) return;
    _mentions[name] = id;
    await _insertText('@$name ');
  }

  void _openThread(Map<String, dynamic> item) {
    if (widget.embedded && widget.parentId == null) {
      _composerFocus.unfocus();
      setState(() {
        _emojiPanelOpen = false;
        _activeThread = item;
      });
      if (MediaQuery.disableAnimationsOf(context)) {
        _threadController.value = 1;
      } else {
        unawaited(_threadController.forward(from: 0));
      }
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => GalleryComments(
          widget.registry,
          widget.work,
          parentId: '${item['id']}',
          parent: item,
          readOnly: widget.readOnly,
          creatorId: widget.creatorId,
          videoDuration: widget.videoDuration,
          onVideoTimestamp: widget.onVideoTimestamp == null
              ? null
              : (position) {
                  Navigator.of(context).pop();
                  widget.onVideoTimestamp!(position);
                },
        ),
      ),
    );
  }

  Future<void> _closeThread() async {
    if (_activeThread == null) return;
    if (!MediaQuery.disableAnimationsOf(context)) {
      await _threadController.reverse();
    } else {
      _threadController.value = 0;
    }
    if (mounted) {
      setState(() => _activeThread = null);
    }
  }

  Widget _commentImage(
    String commentId,
    List<Map<String, dynamic>> assets,
    int index, {
    double? width,
    double? height,
    BoxFit fit = BoxFit.cover,
  }) {
    final asset = assets[index];
    final richMedia = _feed['richMedia'] == true;
    final image = SourceImage(
      registry: widget.registry,
      ref: AssetRef(
        WorkRef(widget.work.instanceId, commentId),
        '${asset['id']}',
        quality: 'thumbnail',
      ),
      asset: asset,
      fit: fit,
      firstFrameOnly: richMedia,
      cacheWidth: richMedia ? 240 : null,
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: SizedBox(
        width: width,
        height: height,
        child: Material(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          child: InkWell(
            onTap: () => openCommentImageViewer(
              context,
              widget.registry,
              WorkRef(widget.work.instanceId, commentId),
              assets,
              index,
            ),
            child: image,
          ),
        ),
      ),
    );
  }

  Widget _commentImageGrid(
    String commentId,
    List<Map<String, dynamic>> assets,
  ) {
    if (assets.isEmpty) return const SizedBox.shrink();
    final richMedia = _feed['richMedia'] == true;
    if (assets.length == 1) {
      return Padding(
        padding: const EdgeInsets.only(top: 6),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: richMedia ? 210 : 240,
            maxHeight: richMedia ? 190 : 200,
          ),
          child: _commentImage(
            commentId,
            assets,
            0,
            width: richMedia ? 156 : null,
            height: richMedia ? 140 : 160,
            fit: BoxFit.cover,
          ),
        ),
      );
    }
    final columns = assets.length == 4 ? 2 : 3;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final maxGridWidth = math.min(constraints.maxWidth, columns * 96.0);
          final spacing = 6.0;
          final tile = ((maxGridWidth - spacing * (columns - 1)) / columns)
              .clamp(60.0, 96.0);
          return SizedBox(
            width: tile * columns + spacing * (columns - 1),
            child: Wrap(
              spacing: spacing,
              runSpacing: spacing,
              children: [
                for (var index = 0; index < assets.length; index++)
                  _commentImage(
                    commentId,
                    assets,
                    index,
                    width: tile,
                    height: tile,
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _levelBadge(int level) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final color = switch (level) {
      >= 6 => dark ? const Color(0xFFFF7A6B) : const Color(0xFFD93829),
      5 => dark ? const Color(0xFFFF9B5E) : const Color(0xFFD95B16),
      4 => dark ? const Color(0xFFFFB86B) : const Color(0xFFC96F0A),
      3 => dark ? const Color(0xFF66C9FF) : const Color(0xFF1A7DC4),
      2 => dark ? const Color(0xFF5CE1B8) : const Color(0xFF148A69),
      _ => Theme.of(context).colorScheme.onSurfaceVariant,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: color.withValues(alpha: dark ? 0.18 : 0.12),
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        'Lv.$level',
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          height: 1.25,
          color: color,
        ),
      ),
    );
  }

  Widget _metaPill(String label, {required Color color, IconData? icon}) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: dark ? 0.2 : 0.12),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 11, color: color),
            const SizedBox(width: 3),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              height: 1.2,
              color: color,
            ),
          ),
        ],
      ),
    );
  }

  Widget _comment(Map<String, dynamic> item, {bool contextOnly = false}) {
    final id = '${item['id']}';
    item = {...item, ...?_commentPatches[id], ...?_optimisticLikes[id]};
    if (item['present'] == false) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final tokens = WowDesignTokens.of(context);
    final scheme = theme.colorScheme;
    final author = jsonMap(item['author']);
    final attachments = jsonMaps(item['assets']);
    final original = galleryLink('${item['pageUrl'] ?? ''}');
    final authorId = '${author['id'] ?? ''}';
    final isWorkCreator =
        widget.creatorId != null &&
        widget.creatorId!.isNotEmpty &&
        authorId == widget.creatorId;
    final rawText = '${item['text'] ?? ''}';
    final isLong =
        !contextOnly &&
        (rawText.length > 220 || '\n'.allMatches(rawText).length >= 6);
    final expanded = _expandedComments.contains(id);
    final replies = !contextOnly && widget.parentId == null
        ? jsonMaps(item['replies']).where((v) => !_hidden(v)).toList()
        : const <Map<String, dynamic>>[];

    void openAuthor() {
      if (author['externalProfile'] == true && author['profileUrl'] is String) {
        final url = galleryLink(author['profileUrl']);
        if (url != null) launchUrl(url, mode: LaunchMode.externalApplication);
        return;
      }
      if (authorId.isNotEmpty) {
        context.push(creatorPath(widget.work.instanceId, authorId));
      }
    }

    final metaText = [
      if (item['postedAt'] != null && item['postedAt'] != '')
        galleryDate(item['postedAt']),
      if (item['location'] is String && (item['location'] as String).isNotEmpty)
        item['location'],
    ].join(' · ');

    return GalleryCommentCard(
      showDivider: !contextOnly,
      avatar: InkWell(
        customBorder: const CircleBorder(),
        onTap: authorId.isEmpty ? null : openAuthor,
        child: ClipOval(
          child:
              _image(
                author['avatarUrl'],
                '${item['id']}-avatar',
                36,
                resource: author['avatarResource'],
              ) ??
              Container(
                width: 36,
                height: 36,
                color: scheme.surfaceContainerHighest,
                child: Icon(
                  Icons.person_outline,
                  size: 18,
                  color: tokens.muted,
                ),
              ),
        ),
      ),
      author: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: authorId.isEmpty ? null : openAuthor,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 6,
              runSpacing: 2,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  '${author['name'] ?? ht('rUser608')}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: isWorkCreator ? scheme.primary : scheme.onSurface,
                  ),
                ),
                if (author['level'] is int) _levelBadge(author['level'] as int),
                if (isWorkCreator) _metaPill('UP', color: scheme.primary),
              ],
            ),
            if (metaText.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Text(
                  metaText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: tokens.muted,
                  ),
                ),
              ),
          ],
        ),
      ),
      actions: contextOnly
          ? null
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (original != null)
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: ht('hOpenOriginalWebpage144'),
                    icon: Icon(
                      Icons.open_in_new,
                      size: 18,
                      color: tokens.muted,
                    ),
                    onPressed: () => launchUrl(
                      original,
                      mode: LaunchMode.externalApplication,
                    ),
                  ),
                if (_canSend &&
                    _comments?.canReply == true &&
                    (widget.parentId == null || _editor.isNotEmpty))
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip:
                        '${_editor['replyLabel'] ?? ht('rExtraReplyToComment20')}',
                    icon: Icon(
                      Icons.reply_rounded,
                      size: 18,
                      color: tokens.muted,
                    ),
                    onPressed: _composerBusy ? null : () => _replyTo(item),
                  ),
                PopupMenuButton<String>(
                  padding: EdgeInsets.zero,
                  iconSize: 18,
                  icon: Icon(Icons.more_horiz, color: tokens.muted),
                  tooltip: ht('hCommentActions364'),
                  onSelected: (action) => _menu(item, action),
                  itemBuilder: (_) => [
                    if (_commentAction('deleteInteraction') != null &&
                        item['canDelete'] == true &&
                        !_commentWrites.contains(id))
                      PopupMenuItem(
                        value: 'delete',
                        child: Text(hostLabel('删除评论')),
                      ),
                    PopupMenuItem(
                      value: 'copy',
                      child: Text(ht('hCopyComment210')),
                    ),
                    PopupMenuItem(
                      value: 'comment',
                      child: Text(ht('hBlockComment368')),
                    ),
                    if (authorId.isNotEmpty)
                      PopupMenuItem(
                        value: 'author',
                        child: Text(ht('hBlockCreatorAndTheirComments371')),
                      ),
                  ],
                ),
              ],
            ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (item['pinned'] == true || item['likedByCreator'] == true)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  if (item['pinned'] == true)
                    _metaPill(
                      hostLabel('置顶'),
                      color: scheme.primary,
                      icon: Icons.push_pin_rounded,
                    ),
                  if (item['likedByCreator'] == true)
                    _metaPill(
                      hostLabel('UP 主点赞'),
                      color: scheme.tertiary,
                      icon: Icons.favorite_rounded,
                    ),
                ],
              ),
            ),
          if (!contextOnly &&
              jsonMap(item['parent']).isNotEmpty &&
              !_hidden(jsonMap(item['parent'])))
            Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: Text(
                ht('hReplyToAuthor', [
                  jsonMap(jsonMap(item['parent'])['author'])['name'] ??
                      ht('rUser608'),
                ]),
                style: theme.textTheme.labelSmall?.copyWith(
                  color: scheme.primary,
                ),
              ),
            ),
          AnimatedSize(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : WowDesignTokens.fastMotion,
            curve: WowDesignTokens.emphasizedDecelerate,
            alignment: Alignment.topLeft,
            child: GalleryRichText(
              rawText,
              htmlContent: false,
              maxLines: isLong && !expanded ? 6 : null,
              overflow: isLong && !expanded ? TextOverflow.ellipsis : null,
              videoDuration: widget.videoDuration,
              onVideoTimestamp: widget.onVideoTimestamp,
              emojis: [..._emojis, ...jsonMaps(item['emojis'])],
              inlineLinks: jsonMaps(item['links']),
              registry: widget.registry,
              reference: widget.work,
            ),
          ),
          if (isLong)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: InkWell(
                borderRadius: BorderRadius.circular(6),
                onTap: () => setState(() {
                  if (expanded) {
                    _expandedComments.remove(id);
                  } else {
                    _expandedComments.add(id);
                  }
                }),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Text(
                    hostLabel(expanded ? '收起' : '展开'),
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: scheme.primary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
          if (attachments.isNotEmpty) _commentImageGrid(id, attachments),
          if (item['stampUrl'] != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: _image(
                item['stampUrl'],
                '${item['id']}-stamp',
                80,
                resource: item['stampResource'],
              )!,
            ),
          if (!contextOnly &&
              (item['likes'] is int ||
                  (_hasThread &&
                      item['hasReplies'] == true &&
                      replies.isEmpty)))
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Wrap(
                spacing: 12,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (item['likes'] is int)
                    _CommentLikeButton(
                      likes: item['likes'] as int,
                      liked: item['isLiked'] == true,
                      pending: _commentWrites.contains(id),
                      onTap:
                          !widget.readOnly &&
                              _commentAction('likeInteraction') != null &&
                              !_commentWrites.contains(id)
                          ? () => _actOnComment(item)
                          : null,
                    ),
                  if (_hasThread &&
                      item['hasReplies'] == true &&
                      replies.isEmpty)
                    InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: _hasThread ? () => _openThread(item) : null,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 4,
                        ),
                        child: Text(
                          item['replyCount'] is int
                              ? '${ht('hViewReplies109')} · ${item['replyCount']}'
                              : ht('hViewReplies109'),
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: scheme.primary,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          if (replies.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Material(
                color: scheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(10),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: _hasThread ? () => _openThread(item) : null,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var i = 0; i < replies.length; i++)
                          Padding(
                            padding: EdgeInsets.only(top: i == 0 ? 0 : 4),
                            child: Text.rich(
                              TextSpan(
                                children: [
                                  TextSpan(
                                    text:
                                        '${jsonMap(replies[i]['author'])['name'] ?? ''}: ',
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      fontWeight: FontWeight.w600,
                                      color: scheme.primary,
                                    ),
                                  ),
                                  TextSpan(
                                    text: '${replies[i]['text'] ?? ''}',
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        if (item['hasReplies'] == true)
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  item['replyCount'] is int
                                      ? '${ht('hViewReplies109')} · ${item['replyCount']}'
                                      : ht('hViewReplies109'),
                                  style: theme.textTheme.labelMedium?.copyWith(
                                    color: scheme.primary,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                Icon(
                                  Icons.chevron_right_rounded,
                                  size: 16,
                                  color: scheme.primary,
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildStickySortBar() {
    final sorts = (_feed['sorts'] as List)
        .whereType<String>()
        .where((v) => const {'hot', 'latest'}.contains(v))
        .toList();
    if (sorts.isEmpty) return const SizedBox.shrink();
    final tokens = WowDesignTokens.of(context);
    final scheme = Theme.of(context).colorScheme;
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: WowDesignTokens.space12,
        vertical: 6,
      ),
      decoration: BoxDecoration(
        color: tokens.surface,
        border: Border(
          bottom: BorderSide(
            color: tokens.border.withValues(alpha: 0.45),
            width: 0.5,
          ),
        ),
      ),
      child: Row(
        children: [
          Text(
            _sort == 'hot' ? hostLabel('热门评论') : hostLabel('最新评论'),
            style: theme.textTheme.labelLarge?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const Spacer(),
          Container(
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(WowDesignTokens.pillRadius),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final sort in sorts)
                  GestureDetector(
                    onTap: () => _changeSort(sort),
                    child: AnimatedContainer(
                      duration: MediaQuery.disableAnimationsOf(context)
                          ? Duration.zero
                          : WowDesignTokens.fastMotion,
                      curve: WowDesignTokens.standardEasing,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: _sort == sort
                            ? scheme.surface
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(
                          WowDesignTokens.pillRadius,
                        ),
                      ),
                      child: Text(
                        hostLabel(sort == 'hot' ? '最热' : '最新'),
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontWeight: _sort == sort
                              ? FontWeight.w700
                              : FontWeight.w500,
                          color: _sort == sort ? scheme.primary : tokens.muted,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSkeletonList() {
    final scheme = Theme.of(context).colorScheme;
    final boxColor = scheme.surfaceContainerHighest.withValues(alpha: 0.7);
    return Column(
      children: [
        for (var i = 0; i < 4; i++)
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: WowDesignTokens.space12,
              vertical: WowDesignTokens.space12,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: boxColor,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 110,
                        height: 12,
                        decoration: BoxDecoration(
                          color: boxColor,
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Container(
                        width: double.infinity,
                        height: 12,
                        decoration: BoxDecoration(
                          color: boxColor,
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Container(
                        width: 180,
                        height: 12,
                        decoration: BoxDecoration(
                          color: boxColor,
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildEmbeddedThread(Map<String, dynamic> threadItem) {
    final tokens = WowDesignTokens.of(context);
    final curve = CurvedAnimation(
      parent: _threadController,
      curve: WowDesignTokens.emphasizedDecelerate,
      reverseCurve: WowDesignTokens.standardEasing,
    );
    return SlideTransition(
      position: Tween<Offset>(
        begin: const Offset(0, 0.14),
        end: Offset.zero,
      ).animate(curve),
      child: FadeTransition(
        opacity: curve,
        child: Material(
          key: ValueKey(('embedded-comment-thread', '${threadItem['id']}')),
          color: tokens.surface,
          child: Column(
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onVerticalDragEnd: (details) {
                  if ((details.primaryVelocity ?? 0) > 260) {
                    unawaited(_closeThread());
                  }
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: WowDesignTokens.space12,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: tokens.surface,
                    border: Border(
                      bottom: BorderSide(
                        color: tokens.border.withValues(alpha: 0.5),
                        width: 0.5,
                      ),
                    ),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 32,
                        height: 4,
                        margin: const EdgeInsets.only(bottom: 6),
                        decoration: BoxDecoration(
                          color: tokens.border,
                          borderRadius: BorderRadius.circular(99),
                        ),
                      ),
                      Row(
                        children: [
                          Text(
                            hostLabel('评论详情'),
                            style: Theme.of(context).textTheme.titleSmall
                                ?.copyWith(fontWeight: FontWeight.w600),
                          ),
                          if (threadItem['replyCount'] is int) ...[
                            const SizedBox(width: 6),
                            Text(
                              '${threadItem['replyCount']}',
                              style: Theme.of(context).textTheme.labelSmall
                                  ?.copyWith(color: tokens.muted),
                            ),
                          ],
                          const Spacer(),
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            tooltip: hostLabel('关闭'),
                            icon: const Icon(Icons.close_rounded, size: 20),
                            onPressed: () => unawaited(_closeThread()),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              Expanded(
                child: GalleryComments(
                  widget.registry,
                  widget.work,
                  key: ValueKey(('thread-panel', '${threadItem['id']}')),
                  parentId: '${threadItem['id']}',
                  parent: threadItem,
                  readOnly: widget.readOnly,
                  embedded: true,
                  shareScroll: false,
                  creatorId: widget.creatorId,
                  videoDuration: widget.videoDuration,
                  onVideoTimestamp: widget.onVideoTimestamp,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final viewInsets = MediaQuery.viewInsetsOf(context).bottom;
    if (viewInsets > 120) {
      _keyboardHeight = viewInsets.clamp(220.0, 340.0);
    }
    final tokens = WowDesignTokens.of(context);
    final scheme = Theme.of(context).colorScheme;
    return _frame(
      body: SafeArea(
        top: !widget.embedded,
        child: LayoutBuilder(
          builder: (context, constraints) => Stack(
            children: [
              Column(
                children: [
                  if (widget.parentId == null && _feed['sorts'] is List)
                    _buildStickySortBar(),
                  Expanded(
                    child: NotificationListener<ScrollUpdateNotification>(
                      onNotification: (notification) {
                        if (widget.shareScroll && notification.depth == 0) {
                          _loadMoreIfNearEnd(notification.metrics);
                        }
                        return false;
                      },
                      child: RefreshIndicator(
                        onRefresh: _load,
                        child: ListView(
                          controller: widget.shareScroll ? null : _scroll,
                          primary: widget.shareScroll ? true : null,
                          padding: const EdgeInsets.only(
                            bottom: WowDesignTokens.space16,
                          ),
                          children: [
                            if (_error != null)
                              Padding(
                                padding: const EdgeInsets.all(
                                  WowDesignTokens.space12,
                                ),
                                child: WowAsyncSection(
                                  error: sourceError(_error!),
                                  onRetry: _items.isNotEmpty && _cursor != null
                                      ? () => _load(more: true)
                                      : _load,
                                  child: const SizedBox.shrink(),
                                ),
                              ),
                            if (_threadParent.isNotEmpty &&
                                widget.parent == null)
                              Container(
                                color: scheme.surfaceContainerLowest,
                                child: _comment({
                                  'id': _threadParent['id'],
                                  'text': _threadParent['description'],
                                  'author': _threadParent['creator'],
                                  'assets': _threadParent['assets'],
                                  'postedAt': _threadParent['postedAt'],
                                }, contextOnly: true),
                              ),
                            if (widget.parent != null &&
                                !_hidden(widget.parent!))
                              Container(
                                decoration: BoxDecoration(
                                  color: scheme.surfaceContainerLow.withValues(
                                    alpha: 0.6,
                                  ),
                                  border: Border(
                                    bottom: BorderSide(
                                      color: tokens.border.withValues(
                                        alpha: 0.6,
                                      ),
                                      width: 4,
                                    ),
                                  ),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Padding(
                                      padding: const EdgeInsets.fromLTRB(
                                        12,
                                        10,
                                        12,
                                        0,
                                      ),
                                      child: Text(
                                        ht('hParentComment251'),
                                        style: Theme.of(context)
                                            .textTheme
                                            .labelSmall
                                            ?.copyWith(color: tokens.muted),
                                      ),
                                    ),
                                    _comment({
                                      ...widget.parent!,
                                      ..._threadParent,
                                    }, contextOnly: true),
                                  ],
                                ),
                              ),
                            if (_loading && _items.isEmpty && _error == null)
                              _buildSkeletonList(),
                            for (final item in _items.where((c) => !_hidden(c)))
                              _comment(item),
                            if (_loading && _items.isNotEmpty)
                              const Padding(
                                padding: EdgeInsets.all(
                                  WowDesignTokens.space12,
                                ),
                                child: GalleryProgress(),
                              ),
                            if (!_loading &&
                                _cursor != null &&
                                _error == null &&
                                (widget.registry.dataSaver() ||
                                    widget.shareScroll ||
                                    !_scroll.hasClients ||
                                    !_scroll.position.hasContentDimensions ||
                                    _scroll.position.maxScrollExtent <= 0))
                              Center(
                                child: TextButton(
                                  onPressed: () => _load(more: true),
                                  child: Text(ht('hLoadMoreComments267')),
                                ),
                              ),
                            if (!_loading)
                              for (final next in _continuations)
                                Center(
                                  child: TextButton(
                                    onPressed: () =>
                                        _load(more: true, continuation: next),
                                    child: Text(
                                      ht('hShowMoreThreadReplies623'),
                                    ),
                                  ),
                                ),
                            if (!_loading && _items.isEmpty && _error == null)
                              WowAsyncSection(
                                empty: true,
                                emptyMessage: ht('hNoCommentsYet237'),
                                child: const SizedBox.shrink(),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (!widget.readOnly &&
                      _editor['enabled'] == false &&
                      _feed.isNotEmpty)
                    Container(
                      width: double.infinity,
                      decoration: BoxDecoration(
                        color: tokens.surface,
                        border: Border(
                          top: BorderSide(
                            color: tokens.border.withValues(alpha: 0.45),
                            width: 0.5,
                          ),
                        ),
                      ),
                      child: TextButton.icon(
                        onPressed: () => context.push(
                          '${sourcePath(widget.work.instanceId)}/settings/account',
                        ),
                        icon: const Icon(Icons.login, size: 18),
                        label: Text(hostLabel('登录后可点赞和评论')),
                      ),
                    ),
                  if (_pending != null || _canSend)
                    Container(
                      decoration: BoxDecoration(
                        color: tokens.surface,
                        border: Border(
                          top: BorderSide(
                            color: tokens.border.withValues(alpha: 0.5),
                            width: 0.5,
                          ),
                        ),
                      ),
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxHeight: constraints.maxHeight * .65,
                        ),
                        child: SingleChildScrollView(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (_pending != null)
                                Container(
                                  width: double.infinity,
                                  color: scheme.secondaryContainer.withValues(
                                    alpha: 0.45,
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 4,
                                  ),
                                  child: Wrap(
                                    alignment: WrapAlignment.center,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    spacing: 4,
                                    children: [
                                      Text(
                                        ht(
                                          'hPreviousReplyNeedsVerificationSendingIsPaused426',
                                        ),
                                        style: Theme.of(
                                          context,
                                        ).textTheme.bodySmall,
                                      ),
                                      if (_feed.isNotEmpty &&
                                          widget.work.id.startsWith(
                                            '${_feed['workIdPrefix']}',
                                          ))
                                        TextButton(
                                          onPressed: () => _openCommentSource(),
                                          child: Text(
                                            ht('hVerifyOnOriginalSite609'),
                                          ),
                                        )
                                      else if (_editor['verifyUrlTemplate'] !=
                                          null)
                                        TextButton(
                                          onPressed: _composerBusy
                                              ? null
                                              : () => launchUrl(
                                                  Uri.parse(
                                                    '${_editor['verifyUrlTemplate']}'
                                                        .replaceAll(
                                                          '{id}',
                                                          Uri.encodeComponent(
                                                            _replyId ??
                                                                widget.work.id,
                                                          ),
                                                        ),
                                                  ),
                                                  mode: LaunchMode
                                                      .externalApplication,
                                                ),
                                          child: Text(
                                            ht('hVerifyOnOriginalSite609'),
                                          ),
                                        ),
                                      if (_pending!['createdId'] != null)
                                        TextButton(
                                          onPressed: _composerBusy
                                              ? null
                                              : _checkPending,
                                          child: Text(
                                            ht('hVerifyReplyAgain666'),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              if (_canSend &&
                                  (_reply != null ||
                                      widget.parent != null ||
                                      _editor.isNotEmpty && _feed.isEmpty))
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    12,
                                    6,
                                    4,
                                    0,
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          '${_editor['replyMode'] == 'quote' && _replyId != null ? hostLabel('引用回复') : ht('hReply250')} ${jsonMap((_reply ?? widget.parent ?? {'author': _threadParent['creator']})['author'])['name'] ?? hostLabel('帖子')}${_editor.isEmpty ? '' : ' · ${_replyId ?? widget.work.id}'}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: Theme.of(context)
                                              .textTheme
                                              .labelMedium
                                              ?.copyWith(color: tokens.muted),
                                        ),
                                      ),
                                      if (_reply != null)
                                        IconButton(
                                          visualDensity: VisualDensity.compact,
                                          tooltip: ht('hCancelReply396'),
                                          icon: const Icon(
                                            Icons.close,
                                            size: 18,
                                          ),
                                          onPressed: _composerBusy
                                              ? null
                                              : () => _replyTo(null),
                                        ),
                                    ],
                                  ),
                                ),
                              if (_canSend)
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    8,
                                    6,
                                    8,
                                    6,
                                  ),
                                  child: Row(
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      Expanded(
                                        child: TextField(
                                          controller: _text,
                                          focusNode: _composerFocus,
                                          enabled: !_composerBusy,
                                          minLines: 1,
                                          maxLines: 4,
                                          maxLength: _editor.isEmpty
                                              ? 1000
                                              : (_editor['maxLength'] as num?)
                                                        ?.toInt() ??
                                                    10000,
                                          decoration: InputDecoration(
                                            isDense: true,
                                            filled: true,
                                            fillColor:
                                                scheme.surfaceContainerHighest,
                                            border: OutlineInputBorder(
                                              borderRadius:
                                                  BorderRadius.circular(22),
                                              borderSide: BorderSide.none,
                                            ),
                                            contentPadding:
                                                const EdgeInsets.symmetric(
                                                  horizontal: 14,
                                                  vertical: 10,
                                                ),
                                            counterText: _editor.isEmpty
                                                ? null
                                                : '',
                                            helperText:
                                                _editor['validationHint']
                                                    as String?,
                                            helperMaxLines: 2,
                                            hintText:
                                                '${_editor['hint'] ?? ht('rExtraWriteAComment26')}',
                                          ),
                                          onChanged: (_) {
                                            _draftTimer?.cancel();
                                            _draftTimer = Timer(
                                              const Duration(milliseconds: 300),
                                              () async {
                                                try {
                                                  await _saveDraft();
                                                } catch (error) {
                                                  if (mounted) {
                                                    setState(
                                                      () => _error = error,
                                                    );
                                                  }
                                                }
                                              },
                                            );
                                          },
                                        ),
                                      ),
                                      if (_emojis.isNotEmpty ||
                                          _editor['emojiOperation'] is String)
                                        IconButton(
                                          visualDensity: VisualDensity.compact,
                                          tooltip: ht('hChooseEmoji561'),
                                          onPressed: _composerBusy
                                              ? null
                                              : _toggleEmojiPanel,
                                          icon: Icon(
                                            _emojiPanelOpen
                                                ? Icons.keyboard_alt_outlined
                                                : Icons.emoji_emotions_outlined,
                                            color: _emojiPanelOpen
                                                ? scheme.primary
                                                : null,
                                          ),
                                        ),
                                      if (_editor['mentionOperation'] is String)
                                        IconButton(
                                          visualDensity: VisualDensity.compact,
                                          tooltip: hostLabel('提及用户'),
                                          onPressed: _composerBusy
                                              ? null
                                              : _mentionPicker,
                                          icon: const Icon(
                                            Icons.alternate_email,
                                          ),
                                        ),
                                      if (_imageLimit > 0)
                                        IconButton(
                                          visualDensity: VisualDensity.compact,
                                          tooltip: hostLabel('添加图片'),
                                          onPressed:
                                              _composerBusy ||
                                                  _images.length >= _imageLimit
                                              ? null
                                              : _pickImage,
                                          icon: const Icon(
                                            Icons.add_photo_alternate_outlined,
                                          ),
                                        ),
                                      IconButton(
                                        visualDensity: VisualDensity.compact,
                                        tooltip:
                                            '${_editor['sendLabel'] ?? ht('rExtraSendComment15')}',
                                        onPressed:
                                            _composerBusy || _pending != null
                                            ? null
                                            : _send,
                                        icon: Icon(
                                          Icons.send_rounded,
                                          color:
                                              _composerBusy || _pending != null
                                              ? null
                                              : scheme.primary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              if (_canSend &&
                                  _replyId == null &&
                                  _images.isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    12,
                                    0,
                                    12,
                                    8,
                                  ),
                                  child: Align(
                                    alignment: AlignmentDirectional.centerStart,
                                    child: Wrap(
                                      spacing: 6,
                                      runSpacing: 6,
                                      children: [
                                        for (final image in _images)
                                          ClipRRect(
                                            borderRadius: BorderRadius.circular(
                                              10,
                                            ),
                                            child: SizedBox.square(
                                              dimension: 68,
                                              child: Stack(
                                                fit: StackFit.expand,
                                                children: [
                                                  Image(
                                                    image: image.preview,
                                                    fit: BoxFit.cover,
                                                  ),
                                                  Align(
                                                    alignment:
                                                        AlignmentDirectional
                                                            .topEnd,
                                                    child: IconButton.filled(
                                                      visualDensity:
                                                          VisualDensity.compact,
                                                      tooltip: hostLabel(
                                                        '移除图片',
                                                      ),
                                                      iconSize: 14,
                                                      icon: const Icon(
                                                        Icons.close,
                                                      ),
                                                      onPressed: _composerBusy
                                                          ? null
                                                          : () {
                                                              setState(
                                                                () => _images
                                                                    .remove(
                                                                      image,
                                                                    ),
                                                              );
                                                              unawaited(
                                                                image.close(),
                                                              );
                                                            },
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                              if (_canSend && _emojiPanelOpen)
                                _buildEmojiPanel(constraints.maxHeight * 0.45),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              if (_activeThread case final threadItem?)
                Positioned.fill(child: _buildEmbeddedThread(threadItem)),
            ],
          ),
        ),
      ),
    );
  }

  void _openCommentSource() {
    final template = _feed['sourceUrlTemplate'];
    final prefix = _feed['workIdPrefix'];
    if (template is! String ||
        prefix is! String ||
        !widget.work.id.startsWith(prefix)) {
      return;
    }
    final uri = galleryLink(
      template.replaceAll(
        '{id}',
        Uri.encodeComponent(widget.work.id.substring(prefix.length)),
      ),
    );
    if (uri != null) {
      unawaited(launchUrl(uri, mode: LaunchMode.externalApplication));
    }
  }

  Widget _frame({required Widget body}) {
    if (widget.embedded) return body;
    return SourceScaffold(
      instanceId: widget.work.instanceId,
      title:
          '${_editor['title'] ?? (widget.parentId == null ? hostLabel('评论') : ht('hReply250'))}',
      showNavigation: false,
      showBack: true,
      resolveDescription: false,
      body: body,
    );
  }

  Widget? _image(dynamic url, String id, double size, {dynamic resource}) =>
      url == null
      ? null
      : SizedBox.square(
          dimension: size,
          child: SourceImage(
            registry: widget.registry,
            ref: AssetRef(widget.work, id, quality: 'thumbnail'),
            asset: {'thumbnailUrl': url, 'thumbnailResource': resource},
          ),
        );
}

class _CommentLikeButton extends StatefulWidget {
  const _CommentLikeButton({
    required this.likes,
    required this.liked,
    required this.pending,
    this.onTap,
  });

  final int likes;
  final bool liked;
  final bool pending;
  final VoidCallback? onTap;

  @override
  State<_CommentLikeButton> createState() => _CommentLikeButtonState();
}

class _CommentLikeButtonState extends State<_CommentLikeButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _bounce;

  @override
  void initState() {
    super.initState();
    _bounce = AnimationController(
      vsync: this,
      duration: WowDesignTokens.standardReverseMotion,
    );
  }

  @override
  void didUpdateWidget(_CommentLikeButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.liked && widget.liked) {
      if (!MediaQuery.disableAnimationsOf(context)) {
        unawaited(_bounce.forward(from: 0));
      }
    }
  }

  @override
  void dispose() {
    _bounce.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tokens = WowDesignTokens.of(context);
    final color = widget.liked ? scheme.primary : tokens.muted;
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: widget.onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: AnimatedOpacity(
          duration: disableAnim ? Duration.zero : WowDesignTokens.fastMotion,
          opacity: widget.pending ? 0.65 : 1.0,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedBuilder(
                animation: _bounce,
                builder: (context, child) {
                  final t = _bounce.value;
                  final scale = t == 0
                      ? 1.0
                      : t < 0.5
                      ? 1.0 + 0.28 * (t / 0.5)
                      : 1.28 - 0.28 * ((t - 0.5) / 0.5);
                  return Transform.scale(scale: scale, child: child);
                },
                child: Icon(
                  widget.liked
                      ? Icons.thumb_up_rounded
                      : Icons.thumb_up_outlined,
                  size: 16,
                  color: color,
                ),
              ),
              const SizedBox(width: 4),
              AnimatedSwitcher(
                duration: disableAnim
                    ? Duration.zero
                    : WowDesignTokens.fastMotion,
                transitionBuilder: (child, animation) => FadeTransition(
                  opacity: animation,
                  child: SlideTransition(
                    position: Tween<Offset>(
                      begin: const Offset(0, 0.35),
                      end: Offset.zero,
                    ).animate(animation),
                    child: child,
                  ),
                ),
                child: Text(
                  '${widget.likes}',
                  key: ValueKey(widget.likes),
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: color,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    fontWeight: widget.liked
                        ? FontWeight.w600
                        : FontWeight.w400,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CommentMentionPicker extends StatefulWidget {
  const _CommentMentionPicker({required this.search});
  final Future<Map<String, dynamic>> Function(String, PluginCancellation)
  search;

  @override
  State<_CommentMentionPicker> createState() => _CommentMentionPickerState();
}

class _CommentMentionPickerState extends State<_CommentMentionPicker> {
  PluginCancellation? _request;
  List<Map<String, dynamic>> _results = [];
  Object? _error;
  bool _loading = false;

  Future<void> _search(String query) async {
    _request?.cancel(reason: PluginCancellationReason.selectionChanged);
    final cancellation = _request = PluginCancellation();
    setState(() {
      _loading = true;
      _error = null;
      _results = [];
    });
    try {
      final result = await widget.search(query, cancellation);
      if (mounted && !cancellation.isCancelled) {
        setState(() => _results = jsonMaps(result['items']));
      }
    } catch (error) {
      if (mounted && !cancellation.isCancelled) setState(() => _error = error);
    } finally {
      if (mounted && !cancellation.isCancelled) {
        setState(() => _loading = false);
      }
    }
  }

  @override
  void dispose() {
    _request?.cancel(reason: PluginCancellationReason.disposed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
    child: SafeArea(
      child: SizedBox(
        height: 280,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: TextField(
                autofocus: true,
                maxLength: 50,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  labelText: hostLabel('搜索要提及的用户'),
                  counterText: '',
                  prefixIcon: const Icon(Icons.search),
                ),
                onSubmitted: _search,
              ),
            ),
            if (_loading) const LinearProgressIndicator(),
            if (_error != null) Text(sourceError(_error!)),
            Expanded(
              child: ListView(
                children: [
                  for (final item in _results)
                    ListTile(
                      title: Text('${item['name']}'),
                      subtitle: Text('UID ${item['id']}'),
                      onTap: () => Navigator.pop(context, item),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
