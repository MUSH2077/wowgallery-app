import 'dart:async';
import 'dart:convert';

import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../core/host_strings.dart';
import '../../core/network/system_proxy.dart';
import '../../plugins/plugin_runtime.dart';
import '../../plugins/source_registry.dart';
import '../../plugins/video_playback.dart';

@immutable
class DanmakuPreferences {
  const DanmakuPreferences({
    this.maxPerSecond = 12,
    this.offsetMs = 0,
    this.mergeDuplicates = true,
    this.avoidSubtitles = true,
    this.opacity = 0.85,
    this.fontSize = 16.0,
    this.area = 0.65,
    this.speedMultiplier = 1.0,
    this.hideScroll = false,
    this.hideTop = false,
    this.hideBottom = false,
    this.blockedKeywords = const [],
  });

  static const _storageKey = 'wowgallery_danmaku_preferences_v1';

  final int maxPerSecond, offsetMs;
  final bool mergeDuplicates, avoidSubtitles;
  final double opacity;
  final double fontSize;
  final double area;
  final double speedMultiplier;
  final bool hideScroll;
  final bool hideTop;
  final bool hideBottom;
  final List<String> blockedKeywords;

  bool isBlocked(String text) {
    if (blockedKeywords.isEmpty) return false;
    final lower = text.toLowerCase();
    for (final keyword in blockedKeywords) {
      final trimmed = keyword.trim().toLowerCase();
      if (trimmed.isNotEmpty && lower.contains(trimmed)) return true;
    }
    return false;
  }

  static List<String> _parseKeywords(dynamic raw) {
    if (raw is! List) return const [];
    final out = <String>[];
    final seen = <String>{};
    for (final item in raw) {
      final trimmed = '$item'.trim();
      if (trimmed.isEmpty) continue;
      final normalized = trimmed.toLowerCase();
      if (seen.add(normalized)) out.add(trimmed);
    }
    return List.unmodifiable(out);
  }

  static Map<String, dynamic> _read(SharedPreferences? preferences) {
    try {
      return jsonMap(jsonDecode(preferences?.getString(_storageKey) ?? '{}'));
    } on FormatException {
      return {};
    }
  }

  static DanmakuPreferences load(
    SharedPreferences? preferences, [
    String? instance,
  ]) {
    final raw = _read(preferences);
    try {
      final map = {
        ...raw,
        if (instance != null) ...jsonMap(jsonMap(raw['instances'])[instance]),
      };
      return DanmakuPreferences(
        maxPerSecond: ((map['maxPerSecond'] as num?)?.round() ?? 12).clamp(
          1,
          30,
        ),
        offsetMs: ((map['offsetMs'] as num?)?.round() ?? 0).clamp(-5000, 5000),
        mergeDuplicates: map['mergeDuplicates'] != false,
        avoidSubtitles: map['avoidSubtitles'] != false,
        opacity: ((map['opacity'] as num?)?.toDouble() ?? 0.85).clamp(0.2, 1.0),
        fontSize: ((map['fontSize'] as num?)?.toDouble() ?? 16.0).clamp(
          12.0,
          24.0,
        ),
        area: ((map['area'] as num?)?.toDouble() ?? 0.65).clamp(0.25, 1.0),
        speedMultiplier: ((map['speedMultiplier'] as num?)?.toDouble() ?? 1.0)
            .clamp(0.6, 1.6),
        hideScroll: map['hideScroll'] == true,
        hideTop: map['hideTop'] == true,
        hideBottom: map['hideBottom'] == true,
        blockedKeywords: _parseKeywords(map['blockedKeywords']),
      );
    } catch (_) {
      return const DanmakuPreferences();
    }
  }

  Map<String, dynamic> get _values => {
    'offsetMs': offsetMs,
    'maxPerSecond': maxPerSecond,
    'mergeDuplicates': mergeDuplicates,
    'avoidSubtitles': avoidSubtitles,
    'opacity': opacity,
    'fontSize': fontSize,
    'area': area,
    'speedMultiplier': speedMultiplier,
    'hideScroll': hideScroll,
    'hideTop': hideTop,
    'hideBottom': hideBottom,
    'blockedKeywords': blockedKeywords,
  };

  Future<void> save(SharedPreferences? preferences, [String? instance]) async {
    if (preferences == null) return;
    final data = _read(preferences);
    if (instance == null) {
      data.addAll(_values);
    } else {
      // Preserve inheritance for controls the user did not touch.
      final before = load(preferences, instance)._values;
      final defaults = load(preferences)._values;
      final instances = jsonMap(data['instances']);
      final overrides = jsonMap(instances[instance]);
      for (final entry in _values.entries) {
        final key = entry.key;
        if (jsonEncode(entry.value) == jsonEncode(before[key])) continue;
        if (jsonEncode(entry.value) == jsonEncode(defaults[key])) {
          overrides.remove(key);
        } else {
          overrides[key] = entry.value;
        }
      }
      instances[instance] = overrides;
      data['instances'] = instances;
    }
    if (!await preferences.setString(_storageKey, jsonEncode(data))) {
      throw StateError('弹幕设置保存失败');
    }
  }

  static Future<void> inherit(SharedPreferences prefs, String instance) async {
    final data = _read(prefs);
    final instances = jsonMap(data['instances'])..remove(instance);
    data['instances'] = instances;
    await prefs.setString(_storageKey, jsonEncode(data));
  }

  DanmakuPreferences copyWith({
    int? maxPerSecond,
    int? offsetMs,
    bool? mergeDuplicates,
    bool? avoidSubtitles,
    double? opacity,
    double? fontSize,
    double? area,
    double? speedMultiplier,
    bool? hideScroll,
    bool? hideTop,
    bool? hideBottom,
    List<String>? blockedKeywords,
  }) => DanmakuPreferences(
    offsetMs: offsetMs ?? this.offsetMs,
    maxPerSecond: maxPerSecond ?? this.maxPerSecond,
    mergeDuplicates: mergeDuplicates ?? this.mergeDuplicates,
    avoidSubtitles: avoidSubtitles ?? this.avoidSubtitles,
    opacity: opacity ?? this.opacity,
    fontSize: fontSize ?? this.fontSize,
    area: area ?? this.area,
    speedMultiplier: speedMultiplier ?? this.speedMultiplier,
    hideScroll: hideScroll ?? this.hideScroll,
    hideTop: hideTop ?? this.hideTop,
    hideBottom: hideBottom ?? this.hideBottom,
    blockedKeywords: blockedKeywords == null
        ? this.blockedKeywords
        : _parseKeywords(blockedKeywords),
  );

  DanmakuOption toOption({double playbackRate = 1.0}) {
    final effectiveRate = (playbackRate * speedMultiplier).clamp(0.3, 4.0);
    return DanmakuOption(
      area: area,
      opacity: opacity,
      fontSize: fontSize,
      duration: 8 / effectiveRate,
      staticDuration: 4 / effectiveRate,
      // _VideoOverlayLayout already subtracts the measured subtitle box.
      safeArea: false,
      hideScroll: hideScroll,
      hideTop: hideTop,
      hideBottom: hideBottom,
      hideSpecial: true,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is DanmakuPreferences &&
      offsetMs == other.offsetMs &&
      maxPerSecond == other.maxPerSecond &&
      mergeDuplicates == other.mergeDuplicates &&
      avoidSubtitles == other.avoidSubtitles &&
      opacity == other.opacity &&
      fontSize == other.fontSize &&
      area == other.area &&
      speedMultiplier == other.speedMultiplier &&
      hideScroll == other.hideScroll &&
      hideTop == other.hideTop &&
      hideBottom == other.hideBottom &&
      listEquals(blockedKeywords, other.blockedKeywords);

  @override
  int get hashCode => Object.hash(
    maxPerSecond,
    offsetMs,
    mergeDuplicates,
    avoidSubtitles,
    opacity,
    fontSize,
    area,
    speedMultiplier,
    hideScroll,
    hideTop,
    hideBottom,
    Object.hashAll(blockedKeywords),
  );
}

class DanmakuSettingsPanel extends StatelessWidget {
  const DanmakuSettingsPanel({
    required this.value,
    required this.onChanged,
    this.onClose,
    super.key,
  });

  final DanmakuPreferences value;
  final ValueChanged<DanmakuPreferences> onChanged;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    const defaults = DanmakuPreferences();

    Widget block(
      String label,
      IconData icon,
      bool hidden,
      ValueChanged<bool> set,
    ) => FilterChip(
      visualDensity: VisualDensity.compact,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      selected: hidden,
      showCheckmark: false,
      selectedColor: colors.errorContainer,
      labelStyle: theme.textTheme.labelMedium?.copyWith(
        color: hidden ? colors.onErrorContainer : colors.onSurface,
      ),
      avatar: Icon(
        hidden ? Icons.block_rounded : icon,
        size: 16,
        color: hidden ? colors.onErrorContainer : colors.onSurfaceVariant,
      ),
      label: Text(label),
      onSelected: set,
    );

    Widget slider({
      required String label,
      required String reading,
      required double current,
      required double reset,
      required double min,
      required double max,
      required int steps,
      required ValueChanged<double> set,
    }) => Column(
      children: [
        Row(
          children: [
            Expanded(child: Text(label, style: theme.textTheme.bodyMedium)),
            Text(
              reading,
              style: theme.textTheme.labelLarge?.copyWith(
                color: colors.primary,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            IconButton(
              tooltip: '${ht('hDanmakuReset')} · $label',
              icon: const Icon(Icons.refresh_rounded, size: 18),
              visualDensity: VisualDensity.compact,
              onPressed: () => set(reset),
            ),
          ],
        ),
        Slider(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
          value: current.clamp(min, max),
          min: min,
          max: max,
          divisions: steps,
          semanticFormatterCallback: (_) => '$label $reading',
          onChanged: set,
        ),
      ],
    );

    return SliderTheme(
      data: theme.sliderTheme.copyWith(
        trackHeight: 3,
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
        tickMarkShape: SliderTickMarkShape.noTickMark,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (onClose != null) const SizedBox(width: 48),
              Expanded(
                child: Text(
                  ht('hVideoDanmakuGroup'),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleSmall,
                ),
              ),
              if (onClose != null)
                IconButton(
                  tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                  icon: const Icon(Icons.close_rounded),
                  onPressed: onClose,
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(ht('hDanmakuBlockTypes'), style: theme.textTheme.bodyMedium),
          Wrap(
            spacing: 6,
            children: [
              block(
                ht('hDanmakuScrolling'),
                Icons.west_rounded,
                value.hideScroll,
                (hide) => onChanged(value.copyWith(hideScroll: hide)),
              ),
              block(
                ht('hDanmakuTop'),
                Icons.vertical_align_top_rounded,
                value.hideTop,
                (hide) => onChanged(value.copyWith(hideTop: hide)),
              ),
              block(
                ht('hDanmakuBottom'),
                Icons.vertical_align_bottom_rounded,
                value.hideBottom,
                (hide) => onChanged(value.copyWith(hideBottom: hide)),
              ),
            ],
          ),
          slider(
            label: ht('hDanmakuArea'),
            reading: '${(value.area * 100).round()}%',
            current: value.area,
            reset: defaults.area,
            min: .25,
            max: 1,
            steps: 15,
            set: (v) => onChanged(value.copyWith(area: v)),
          ),
          slider(
            label: ht('hDanmakuOpacity'),
            reading: '${(value.opacity * 100).round()}%',
            current: value.opacity,
            reset: defaults.opacity,
            min: .2,
            max: 1,
            steps: 16,
            set: (v) => onChanged(value.copyWith(opacity: v)),
          ),
          slider(
            label: ht('hDanmakuFontSize'),
            reading: '${value.fontSize.round()}',
            current: value.fontSize,
            reset: defaults.fontSize,
            min: 12,
            max: 24,
            steps: 12,
            set: (v) => onChanged(value.copyWith(fontSize: v)),
          ),
          slider(
            label: ht('hDanmakuSpeed'),
            reading: '${value.speedMultiplier.toStringAsFixed(1)}×',
            current: value.speedMultiplier,
            reset: defaults.speedMultiplier,
            min: .6,
            max: 1.6,
            steps: 10,
            set: (v) => onChanged(value.copyWith(speedMultiplier: v)),
          ),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: Text(
              ht('hDanmakuAdvanced'),
              style: theme.textTheme.titleSmall,
            ),
            children: [
              slider(
                label: ht('hDanmakuLimit'),
                reading: '${value.maxPerSecond}',
                current: value.maxPerSecond.toDouble(),
                reset: defaults.maxPerSecond.toDouble(),
                min: 1,
                max: 30,
                steps: 29,
                set: (v) => onChanged(value.copyWith(maxPerSecond: v.round())),
              ),
              slider(
                label: ht('hDanmakuDelay'),
                reading: '${(value.offsetMs / 1000).toStringAsFixed(1)} s',
                current: value.offsetMs.toDouble(),
                reset: defaults.offsetMs.toDouble(),
                min: -5000,
                max: 5000,
                steps: 100,
                set: (v) => onChanged(value.copyWith(offsetMs: v.round())),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  ht('hDanmakuMerge'),
                  style: theme.textTheme.bodyMedium,
                ),
                value: value.mergeDuplicates,
                onChanged: (v) => onChanged(value.copyWith(mergeDuplicates: v)),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  ht('hDanmakuAvoid'),
                  style: theme.textTheme.bodyMedium,
                ),
                value: value.avoidSubtitles,
                onChanged: (v) => onChanged(value.copyWith(avoidSubtitles: v)),
              ),
            ],
          ),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: Text(
              '${ht('hVideoDanmakuBlockedKeywords')} (${value.blockedKeywords.length})',
              style: theme.textTheme.titleSmall,
            ),
            children: [
              _DanmakuKeywordEditor(value: value, onChanged: onChanged),
            ],
          ),
        ],
      ),
    );
  }
}

/// Schedules a source's display-only cues against the current engine clock.
/// Mount only for a user's enabled overlay on an active, authorized video.
class GalleryDanmaku extends StatefulWidget {
  const GalleryDanmaku({
    required this.registry,
    required this.asset,
    required this.operation,
    required this.player,
    this.preferences = const DanmakuPreferences(),
    super.key,
  });

  final SourceRegistry registry;
  final AssetRef asset;
  final String operation;
  final VideoPlaybackController player;
  final DanmakuPreferences preferences;

  @override
  State<GalleryDanmaku> createState() => _GalleryDanmakuState();
}

typedef _Cue = ({int atMs, String text, DanmakuContentItem<void> item});

extension GalleryDanmakuTracks on DanmakuController<void> {
  /// The painter allocates scrolling, top and bottom tracks independently.
  /// Fit the newly measured item between the other tracks before it paints.
  void addWithoutOverlap(DanmakuContentItem<void> cue) {
    final scrolling = cue.type == DanmakuItemType.scroll;
    final fromBottom = cue.type == DanmakuItemType.bottom;
    final items = scrolling ? scrollDanmaku : staticDanmaku;
    final count = items.length;
    addDanmaku(cue);
    if (items.length == count) return;
    final added = items.last;
    final blocked = <(double, double)>[];
    for (final item in staticDanmaku.followedBy(scrollDanmaku)) {
      if (identical(item, added) || item.expired) continue;
      if (scrolling &&
          item.content.type == DanmakuItemType.scroll &&
          !item.suspend) {
        // Both cross the screen in the same time. A longer line is faster,
        // so also check the gap at the instant the earlier line exits.
        final end = item.xPosition + item.width;
        if (end + 2 <= viewWidth &&
            end * (viewWidth + added.width) <=
                (viewWidth - 2) * (viewWidth + item.width)) {
          continue;
        }
      }
      final sameEdge =
          (item.content.type == DanmakuItemType.bottom) == fromBottom;
      final start = sameEdge
          ? item.yPosition
          : viewHeight - item.yPosition - item.height;
      blocked.add((start, start + item.height));
    }
    final limit = viewHeight * option.area;
    const gap = 2.0;
    var y = added.yPosition;
    if (blocked.any(
      (span) => y < span.$2 + gap && y + added.height + gap > span.$1,
    )) {
      blocked.sort((a, b) => a.$1.compareTo(b.$1));
      y = 0;
      for (final (top, bottom) in blocked) {
        if (y + added.height + gap <= top) break;
        if (bottom + gap > y) y = bottom + gap;
      }
    }
    if (y + added.height <= limit) {
      added.yPosition = y;
    } else {
      // Never evict an existing cue or draw beyond the selected area.
      items.removeLast().dispose();
    }
  }
}

class _GalleryDanmakuState extends State<GalleryDanmaku> {
  final _read = PluginCancellation();
  late final String _context;
  late final String _proxy;
  final _cues = <_Cue>[];
  DanmakuController<void>? _canvas;
  VideoEngine? _engine;
  final _recentText = <String, int>{};
  int _second = -1, _count = 0;
  int _next = 0, _position = -1, _seekRevision = -1;
  double? _rate;
  bool _loaded = false, _failed = false;
  Timer? _notice;
  void _showStatus() {
    _notice?.cancel();
    _notice = Timer(
      const Duration(seconds: 2),
      () => setState(() => _notice = null),
    );
  }

  String get _instance => widget.asset.work.instanceId;
  bool get _current =>
      mounted &&
      !_read.isCancelled &&
      widget.registry.browseSessionContext(_instance) == _context &&
      SystemProxyManager.instance.contextKey == _proxy;

  @override
  void initState() {
    super.initState();
    _context = widget.registry.browseSessionContext(_instance);
    _proxy = SystemProxyManager.instance.contextKey;
    widget.player.addListener(_sync);
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final result = await widget.registry.call(_instance, widget.operation, {
        'workId': widget.asset.work.id,
        'assetId': widget.asset.id,
      }, cancellation: _read);
      if (!_current) return;
      final rows = result['cues'];
      if (result['assetId'] != widget.asset.id ||
          rows is! List ||
          rows.length > 4000) {
        throw const FormatException('Invalid danmaku timeline');
      }
      for (final row in jsonMaps(rows)) {
        final at = row['atMs'], label = row['text'], color = row['color'];
        final type = switch (row['mode']) {
          'scroll' => DanmakuItemType.scroll,
          'top' => DanmakuItemType.top,
          'bottom' => DanmakuItemType.bottom,
          _ => null,
        };
        if (at is! int ||
            at < 0 ||
            at > 86400000 ||
            label is! String ||
            label.isEmpty ||
            label.length > 200 ||
            color is! int ||
            color < 0 ||
            color > 0xffffff ||
            type == null) {
          continue;
        }
        _cues.add((
          atMs: at,
          text: label,
          item: DanmakuContentItem<void>(
            label,
            color: Color(0xff000000 | color),
            type: type,
          ),
        ));
      }
      _cues.sort((a, b) => a.atMs.compareTo(b.atMs));
      if (_cues.isEmpty) _showStatus();
      setState(() => _loaded = true);
    } catch (_) {
      if (_current) {
        _showStatus();
        setState(() => _failed = true);
      }
    }
  }

  int _firstAtOrAfter(int position) {
    var low = 0, high = _cues.length;
    while (low < high) {
      final middle = (low + high) ~/ 2;
      if (_cues[middle].atMs < position) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return low;
  }

  DanmakuPreferences? _appliedPrefs;

  @override
  void didUpdateWidget(GalleryDanmaku oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.preferences != widget.preferences) {
      if (oldWidget.preferences.fontSize != widget.preferences.fontSize ||
          oldWidget.preferences.area != widget.preferences.area) {
        _canvas?.clear();
      }
      _applyOption();
    }
  }

  void _applyOption() {
    final canvas = _canvas;
    if (canvas == null) return;
    _rate = widget.player.rate;
    _appliedPrefs = widget.preferences;
    canvas.updateOption(
      widget.preferences.toOption(playbackRate: widget.player.rate),
    );
  }

  void _sync() {
    final canvas = _canvas;
    if (canvas == null || !_loaded) return;
    final player = widget.player;
    final state = player.value;
    if (!_current ||
        state == null ||
        !player.firstFrameReady ||
        player.seeking) {
      canvas.clear();
      if (canvas.running) canvas.pause();
      _position = -1;
      return;
    }
    final position =
        state.position.inMilliseconds - widget.preferences.offsetMs;
    if (_position < 0 ||
        _engine != player.engine ||
        _seekRevision != player.seekRevision ||
        position < _position ||
        position - _position > 1500) {
      canvas.clear();
      _recentText.clear();
      _second = -1;
      _next = _firstAtOrAfter(position);
      _engine = player.engine;
      _seekRevision = player.seekRevision;
    }
    _position = position;
    if (!state.isPlaying || state.isBuffering) {
      if (canvas.running) canvas.pause();
      return;
    }
    if (_rate != player.rate || _appliedPrefs != widget.preferences) {
      _applyOption();
    }
    if (!canvas.running) canvas.resume();
    // Only a recent window is visible after delayed position callbacks.
    final recent = _firstAtOrAfter(position - 600);
    if (_next < recent) _next = recent;
    while (_next < _cues.length && _cues[_next].atMs <= position) {
      final cue = _cues[_next++];
      if (_second != cue.atMs ~/ 1000) {
        _second = cue.atMs ~/ 1000;
        _count = 0;
        _recentText.removeWhere((_, at) => cue.atMs - at > 4000);
      }
      if (_count >= widget.preferences.maxPerSecond ||
          widget.preferences.isBlocked(cue.text)) {
        continue;
      }
      final text = cue.text.trim().toLowerCase();
      if (widget.preferences.mergeDuplicates &&
          cue.atMs - (_recentText[text] ?? -5000) < 3000) {
        continue;
      }
      _recentText[text] = cue.atMs;
      _count++;
      canvas.addWithoutOverlap(cue.item);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_current) return const SizedBox.shrink();
    if (_failed || (_loaded && _cues.isEmpty)) {
      if (_notice == null) return const SizedBox.shrink();
      return Align(
        alignment: Alignment.topCenter,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Semantics(
            liveRegion: true,
            child: Text(ht(_failed ? 'hDanmakuUnavailable' : 'hDanmakuEmpty')),
          ),
        ),
      );
    }
    if (!_loaded) return const SizedBox.shrink();
    return DanmakuScreen<void>(
      option: widget.preferences.toOption(playbackRate: widget.player.rate),
      createdController: (controller) {
        _canvas = controller;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && identical(_canvas, controller)) _sync();
        });
      },
    );
  }

  @override
  void dispose() {
    _notice?.cancel();
    _read.cancel(reason: PluginCancellationReason.disposed);
    widget.player.removeListener(_sync);
    super.dispose();
  }
}

class _DanmakuKeywordEditor extends StatefulWidget {
  const _DanmakuKeywordEditor({required this.value, required this.onChanged});
  final DanmakuPreferences value;
  final ValueChanged<DanmakuPreferences> onChanged;

  @override
  State<_DanmakuKeywordEditor> createState() => _DanmakuKeywordEditorState();
}

class _DanmakuKeywordEditorState extends State<_DanmakuKeywordEditor> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _addKeyword() {
    final text = _controller.text.trim();
    if (text.isEmpty) return;
    _controller.clear();
    widget.onChanged(
      widget.value.copyWith(
        blockedKeywords: [...widget.value.blockedKeywords, text],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          ht('hVideoDanmakuBlockedKeywordsHint'),
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                key: const ValueKey('danmaku-keyword-input'),
                controller: _controller,
                decoration: InputDecoration(
                  isDense: true,
                  hintText: ht('hVideoDanmakuAddKeywordHint'),
                  border: const OutlineInputBorder(),
                ),
                onSubmitted: (_) => _addKeyword(),
              ),
            ),
            const SizedBox(width: 8),
            IconButton.filledTonal(
              key: const ValueKey('danmaku-keyword-add'),
              tooltip: ht('hVideoDanmakuAddKeyword'),
              icon: const Icon(Icons.add),
              onPressed: _addKeyword,
            ),
          ],
        ),
        if (widget.value.blockedKeywords.isNotEmpty) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final keyword in widget.value.blockedKeywords)
                InputChip(
                  label: Text(keyword),
                  onDeleted: () => widget.onChanged(
                    widget.value.copyWith(
                      blockedKeywords: widget.value.blockedKeywords
                          .where((item) => item != keyword)
                          .toList(),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

class DanmakuSettingsScreen extends StatefulWidget {
  const DanmakuSettingsScreen({
    required this.preferences,
    this.instanceId,
    super.key,
  });
  final String? instanceId;
  final SharedPreferences preferences;

  @override
  State<DanmakuSettingsScreen> createState() => _DanmakuSettingsScreenState();
}

class _DanmakuSettingsScreenState extends State<DanmakuSettingsScreen> {
  late DanmakuPreferences _value = DanmakuPreferences.load(
    widget.preferences,
    widget.instanceId,
  );

  void _update(DanmakuPreferences next) {
    setState(() => _value = next);
    unawaited(next.save(widget.preferences, widget.instanceId));
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    return Scaffold(
      appBar: AppBar(title: Text(ht('hVideoDanmakuSettings'))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          DanmakuSettingsPanel(value: _value, onChanged: _update),
          if (widget.instanceId != null)
            TextButton(
              onPressed: () async {
                await DanmakuPreferences.inherit(
                  widget.preferences,
                  widget.instanceId!,
                );
                if (mounted) {
                  setState(
                    () => _value = DanmakuPreferences.load(widget.preferences),
                  );
                }
              },
              child: Text(ht('hDanmakuInherit')),
            ),
        ],
      ),
    );
  }
}
