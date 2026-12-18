import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import '../core/preferences.dart';

/// Video keys never overwrite gallery quality, density, or reading direction.
class VideoState {
  factory VideoState(SharedPreferences preferences) =>
      _instances[preferences] ??= VideoState._(preferences);
  VideoState._(this.storage);
  static final _instances = Expando<VideoState>();
  final SharedPreferences storage;
  static const autoPipKey = 'wowgallery_video_auto_picture_in_picture';
  static const preferencesKey = 'wowgallery_video_preferences_v1';
  static const progressKey = 'wowgallery_video_progress_v1';
  static const formatHeights = [360, 480, 720, 1080, 1440, 2160];
  static const formatHeightsCellular = [0, 360, 480, 720, 1080, 1440, 2160];
  static const formatAudios = ['aac', 'highest'];
  static const videoCodecs = ['auto', 'avc', 'hevc', 'av1'];
  static const communitySegmentModes = ['prompt', 'autoSkip', 'off'];
  static const seekSteps = [5, 10, 15, 30];
  static const speeds = [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0];
  static const longPressSpeeds = [1.5, 2.0, 2.5, 3.0];
  static const orders = ['forward', 'reverse', 'shuffle'];
  static const backgroundModes = ['audible', 'manual', 'off'];
  static const endActions = ['next', 'repeatAll', 'loop', 'pause'];
  static const defaults = <String, dynamic>{
    'subtitleScale': 1.0,
    'subtitleBackground': true,
    'verticalFeed': true,
    'backgroundAudio': 'audible',
    'playOrder': 'forward',
    'muted': true,
    'speed': 1.0,
    'version': 'highest',
    'formatHeight': 1080,
    'formatHeightCellular': 0,
    'formatAudio': 'aac',
    'videoCodec': 'auto',
    'preferHdr': false,
    'danmakuDefaultOn': false,
    'communitySegmentsMode': 'prompt',
    'seekStepSeconds': 10,
    'longPressSpeed': 2.0,
    'endAction': 'next',
    'rememberProgress': true,
  };
  Future<void> _writes = Future.value();
  static bool _valid(String key, dynamic value) => switch (key) {
    'backgroundAudio' => backgroundModes.contains(value),
    'playOrder' => orders.contains(value),
    'subtitleScale' => const [0.8, 1.0, 1.25, 1.5].contains(value),
    'verticalFeed' ||
    'subtitleBackground' ||
    'muted' ||
    'rememberProgress' ||
    'preferHdr' ||
    'danmakuDefaultOn' => value is bool,
    'speed' => speeds.contains(value),
    'formatHeight' => formatHeights.contains(value),
    'formatHeightCellular' => formatHeightsCellular.contains(value),
    'formatAudio' => formatAudios.contains(value),
    'videoCodec' => videoCodecs.contains(value),
    'communitySegmentsMode' => communitySegmentModes.contains(value),
    'seekStepSeconds' => seekSteps.contains(value),
    'longPressSpeed' => longPressSpeeds.contains(value),
    'endAction' => endActions.contains(value),
    'version' => const ['highest', 'lowest'].contains(value),
    _ => false,
  };
  Map<String, dynamic> _read(String key) {
    final raw = storage.get(key);
    if (raw is! String) return {};
    try {
      return jsonMap(jsonDecode(raw));
    } on FormatException {
      return {};
    }
  }

  Map<String, dynamic> _validated(dynamic values) =>
      jsonMap(values)..removeWhere((key, value) => !_valid(key, value));
  Map<String, dynamic> preferences([String? instance]) {
    final all = _read(preferencesKey);
    return {
      ...defaults,
      ..._validated(all['defaults']),
      if (instance != null) ..._validated(jsonMap(all['instances'])[instance]),
    };
  }

  Map<String, dynamic> overrides(String instance) =>
      _validated(jsonMap(_read(preferencesKey)['instances'])[instance]);
  Future<void> _serialize(Future<void> Function() action) {
    final next = _writes.then((_) => action());
    _writes = next.catchError((Object _) {});
    return next;
  }

  Future<void> _save(String key, Map<String, dynamic> data) async {
    if (!await storage.setString(key, jsonEncode(data))) {
      throw StateError('视频设置保存失败');
    }
  }

  Future<void> set(String? instance, String key, dynamic value) => _serialize(
    () async {
      if (!defaults.containsKey(key) || value != null && !_valid(key, value)) {
        throw const FormatException('视频设置值无效');
      }
      final data = _read(preferencesKey);
      final values = instance == null
          ? jsonMap(data['defaults'])
          : jsonMap(jsonMap(data['instances'])[instance]);
      if (value == null) {
        values.remove(key);
      } else {
        values[key] = value;
      }
      await _save(preferencesKey, {
        'version': 1,
        ...data,
        if (instance == null) 'defaults': values,
        if (instance != null)
          'instances': {...jsonMap(data['instances']), instance: values},
      });
    },
  );
  List<Map<String, dynamic>> get _progress {
    final cutoff = DateTime.now()
        .subtract(const Duration(days: 30))
        .microsecondsSinceEpoch;
    return jsonMaps(
      _read(progressKey)['items'],
    ).where((v) => (v['savedAt'] as num? ?? 0) > cutoff).take(500).toList();
  }

  int get progressCount => _progress.length;
  Duration? progress(
    String instance,
    String? account,
    String work,
    String asset,
  ) {
    if (account == null || preferences(instance)['rememberProgress'] != true) {
      return null;
    }
    final row = _progress
        .where(
          (v) =>
              v['instance'] == instance &&
              v['account'] == account &&
              v['work'] == work &&
              v['asset'] == asset,
        )
        .firstOrNull;
    return row?['positionMs'] is num
        ? Duration(milliseconds: (row!['positionMs'] as num).toInt())
        : null;
  }

  Future<void> saveProgress(
    String instance,
    String? account,
    String work,
    String asset,
    Duration position, {
    bool loop = false,
    bool recordHistory = true,
  }) => _serialize(() async {
    if (account == null ||
        loop ||
        !recordHistory ||
        isGlobalIncognitoEnabled(storage) ||
        preferences(instance)['rememberProgress'] != true ||
        position.isNegative) {
      return;
    }
    await _save(progressKey, {
      'version': 1,
      'items': [
        {
          'instance': instance,
          'account': account,
          'work': work,
          'asset': asset,
          'positionMs': position.inMilliseconds,
          'savedAt': DateTime.now().microsecondsSinceEpoch,
        },
        ..._progress.where(
          (v) =>
              !(v['instance'] == instance &&
                  v['account'] == account &&
                  v['work'] == work &&
                  v['asset'] == asset),
        ),
      ].take(500).toList(),
    });
  });
  Future<void> clearProgress([String? instance]) => _serialize(
    () => _save(progressKey, {
      'version': 1,
      'items': instance == null
          ? []
          : _progress.where((v) => v['instance'] != instance).toList(),
    }),
  );
}
