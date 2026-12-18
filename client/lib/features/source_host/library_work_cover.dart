import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../core/host_strings.dart';
import '../../plugins/local_favorites.dart';
import '../../plugins/source_registry.dart';
import 'primary_navigation.dart';
import 'source_widgets.dart';

/// A saved cover is reusable only while its source still permits reading it.
/// Missing covers resolve only for the selected page, through SourceRegistry.
class LibraryWorkCover extends StatefulWidget {
  const LibraryWorkCover({
    required this.registry,
    required this.store,
    required this.item,
    required this.fit,
    super.key,
  });
  final SourceRegistry registry;
  final LocalFavoriteStore store;
  final LocalFavorite item;
  final BoxFit fit;
  @override
  State<LibraryWorkCover> createState() => _LibraryWorkCoverState();
}

class _LibraryWorkCoverState extends State<LibraryWorkCover>
    with WidgetsBindingObserver {
  static const _placeholder = ColoredBox(
    color: Color(0x11808080),
    child: Icon(Icons.image_outlined),
  );
  Future<bool>? _saved;
  CancelToken? _read, _saving;
  Object? _saveError;
  String? _identity, _coverIdentity;
  bool _selected = true, _painting = true, _routeCurrent = true;
  bool _ready = false, _retained = false;
  int _validation = 0;

  bool get _available {
    final source = widget.registry.store.metadata(widget.item.ref.instanceId);
    return source != null &&
        source.enabled &&
        widget.registry.packages.isEnabled(source.pluginId) &&
        !widget.registry.accountNeedsLogin(widget.item.ref.instanceId);
  }

  String get _context => _available
      ? '${widget.item.key}:${widget.registry.browseSessionContext(widget.item.ref.instanceId)}:${widget.registry.favoriteCoverEpoch(widget.item.ref.instanceId)}'
      : '${widget.item.key}:unavailable';
  bool get _canRead => _available && _selected && _painting && _routeCurrent;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _selected = PrimaryPageScope.maybeOf(context)?.selected ?? true;
    _painting = TickerMode.valuesOf(context).enabled;
    _routeCurrent = ModalRoute.isCurrentOf(context) != false;
    _sync();
  }

  @override
  void didUpdateWidget(LibraryWorkCover old) {
    super.didUpdateWidget(old);
    if (old.registry != widget.registry || old.store != widget.store) {
      _identity = null;
    }
    _sync();
  }

  void _cancelRead() {
    _read?.cancel('Library cover no longer active');
    _read = _saving = null;
    _ready = _retained = false;
    _saveError = null;
  }

  Future<bool> _validateCover(LocalFavorite item) async {
    final file = widget.store.coverFile(item);
    return file != null &&
        await file.exists() &&
        await widget.registry.canUseFavoriteCover(item);
  }

  void _sync() {
    final identity = _context;
    final cover =
        '${widget.item.cover}:${widget.item.coverEpoch}:${widget.item.coverKind}';
    if (_identity != identity) {
      _cancelRead();
      _identity = identity;
      _saved = null;
      _validation++;
    }
    if (!_painting) _cancelRead();
    if (_coverIdentity != cover) {
      _coverIdentity = cover;
      _saved = null;
    }
    if (_painting && _saved == null) {
      _saved = _available ? _validateCover(widget.item) : Future.value(false);
    }
    if (_canRead && _ready && !_retained) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_retainCover());
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed || !mounted) return;
    setState(() {
      _cancelRead();
      _saved = null;
      _validation++;
      _sync();
    });
  }

  Future<void> _retainCover() async {
    final token = _read;
    if (!_canRead ||
        !_ready ||
        token == null ||
        _saving == token ||
        _retained) {
      return;
    }
    final registry = widget.registry, store = widget.store;
    final identity = _identity;
    final ref = widget.item.ref;
    bool current() =>
        mounted &&
        widget.registry == registry &&
        widget.store == store &&
        _read == token &&
        !token.isCancelled &&
        _canRead &&
        _context == identity;
    final work = SourceWork.fromJson(ref.instanceId, {
      ...widget.item.snapshot,
      'id': ref.id,
    });
    final file = registry.cachedCover(work),
        kind = registry.cachedCoverKind(work);
    if (file == null || kind == null) return;
    final epoch = registry.favoriteCoverEpoch(ref.instanceId);
    final lease = registry.retainMedia(file);
    _saving = token;
    try {
      final saved = await store.cacheCover(
        ref,
        file,
        kind: kind,
        epoch: epoch,
        isCurrent: current,
      );
      if (current()) {
        _retained = saved;
        if (_saveError != null) setState(() => _saveError = null);
      }
    } catch (error) {
      if (current()) setState(() => _saveError = error);
    } finally {
      lease.release();
      if (_saving == token) _saving = null;
    }
  }

  Widget _freshCover() {
    if (_read == null && !_canRead) return _placeholder;
    if (widget.item.snapshot['assets'] is! List ||
        jsonMaps(widget.item.snapshot['assets']).isEmpty) {
      return _placeholder;
    }
    final token = _read ??= CancelToken();
    final asset = jsonMaps(widget.item.snapshot['assets']).first;
    return Stack(
      fit: StackFit.expand,
      children: [
        SourceImage(
          key: ValueKey((widget.item.key, _identity, _validation)),
          registry: widget.registry,
          ref: AssetRef(
            widget.item.ref,
            '${asset['id']}',
            quality: 'thumbnail',
          ),
          asset: asset,
          cancellation: token,
          fit: widget.fit,
          onImageResult: (error) {
            if (_read != token || token.isCancelled) return;
            _ready = error == null;
            if (_ready) unawaited(_retainCover());
          },
        ),
        if (_saveError != null)
          Positioned(
            right: 0,
            bottom: 0,
            child: IconButton(
              tooltip: ht('hCouldNotSaveLibraryDataCheckStorage492'),
              icon: const Icon(Icons.save_outlined),
              onPressed: () => unawaited(_retainCover()),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_available) return _placeholder;
    return FutureBuilder<bool>(
      key: ValueKey((_identity, _validation)),
      future: _saved,
      builder: (context, state) {
        // Keep the decoded live thumbnail through its persistence commit.
        if (_read != null) return _freshCover();
        // A replacement future retains its previous data while waiting. Never
        // apply that previous authorization to a different cover record.
        if (state.connectionState != ConnectionState.done) return _placeholder;
        if (state.data != true) return _freshCover();
        return Image.file(
          widget.store.coverFile(widget.item)!,
          cacheWidth: 600,
          fit: widget.fit,
          errorBuilder: (_, __, ___) => _freshCover(),
        );
      },
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _cancelRead();
    super.dispose();
  }
}
