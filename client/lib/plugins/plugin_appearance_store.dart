import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../core/preference_store.dart';
import '../shared/images/source_icon_tint.dart';
import 'plugin_packages.dart';

const int kPersistedAvatarPixelSize = 256;

/// Per-instance persisted plugin appearance settings (theme color + avatar).
///
/// - `themeColorMode`:
///   - `'manifest'`: inherit the plugin manifest's `branding` (or no color if absent)
///   - `'custom'`: use user-selected `themeColor`
///   - `'none'`: explicitly clear theme color (uses neutral grey default avatar)
/// - `avatarMode`:
///   - `'auto'`: automatically uses persisted tinted avatar matching effective
///     theme color, or persisted neutral grey default avatar (`#9CA3AF`) when no
///     theme color is set
///   - `'custom'`: uses user-picked custom avatar PNG saved in plugin storage
@immutable
class SourceAppearanceConfig {
  const SourceAppearanceConfig({
    this.themeColorMode = 'manifest',
    this.themeColor,
    this.avatarMode = 'auto',
    this.avatarFile,
    this.avatarRenderedColor,
    this.revision = 0,
  });

  factory SourceAppearanceConfig.fromJson(Map<String, dynamic> json) {
    final mode = json['themeColorMode'];
    final avatarMode = json['avatarMode'];
    return SourceAppearanceConfig(
      themeColorMode:
          mode is String && const {'manifest', 'custom', 'none'}.contains(mode)
          ? mode
          : 'manifest',
      themeColor: json['themeColor'] is int ? json['themeColor'] as int : null,
      avatarMode: avatarMode == 'custom' ? 'custom' : 'auto',
      avatarFile: json['avatarFile'] is String
          ? json['avatarFile'] as String
          : null,
      avatarRenderedColor: json['avatarRenderedColor'] is int
          ? json['avatarRenderedColor'] as int
          : null,
      revision: json['revision'] is int ? json['revision'] as int : 0,
    );
  }

  final String themeColorMode;
  final int? themeColor;
  final String avatarMode;
  final String? avatarFile;
  final int? avatarRenderedColor;
  final int revision;

  bool get hasCustomAvatar => avatarMode == 'custom' && avatarFile != null;
  bool get hasCustomThemeColor =>
      themeColorMode == 'custom' && themeColor != null;

  SourceAppearanceConfig copyWith({
    String? themeColorMode,
    int? themeColor,
    bool clearThemeColor = false,
    String? avatarMode,
    String? avatarFile,
    bool clearAvatarFile = false,
    int? avatarRenderedColor,
    bool clearAvatarRenderedColor = false,
    int? revision,
  }) => SourceAppearanceConfig(
    themeColorMode: themeColorMode ?? this.themeColorMode,
    themeColor: clearThemeColor ? null : (themeColor ?? this.themeColor),
    avatarMode: avatarMode ?? this.avatarMode,
    avatarFile: clearAvatarFile ? null : (avatarFile ?? this.avatarFile),
    avatarRenderedColor: clearAvatarRenderedColor
        ? null
        : (avatarRenderedColor ?? this.avatarRenderedColor),
    revision: revision ?? this.revision,
  );

  Map<String, dynamic> toJson() => {
    'themeColorMode': themeColorMode,
    if (themeColor != null) 'themeColor': themeColor,
    'avatarMode': avatarMode,
    if (avatarFile != null) 'avatarFile': avatarFile,
    if (avatarRenderedColor != null) 'avatarRenderedColor': avatarRenderedColor,
    'revision': revision,
  };
}

String _formatHexColor(int argb) =>
    '#${(argb & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

String _safeAvatarPrefix(String instanceId) =>
    instanceId.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');

/// Manages persisted plugin avatars & theme colors inside the host's local
/// plugin storage directory (`<pluginRoot>/avatars/`), with synchronous RAM
/// caching so the source switcher and UI never recompute or flash icons.
class PluginAppearanceStore extends ChangeNotifier {
  PluginAppearanceStore(
    this.pluginRoot,
    this.preferences, {
    SourceIconCache? iconCache,
    Future<Uint8List> Function(Uint8List raw)? prepareAvatar,
  }) : _iconCache = iconCache ?? SourceIconCache.shared,
       _prepareAvatar = prepareAvatar ?? _defaultPrepareAvatar {
    _loadConfigsFromPrefs();
    _warmSavedFilesSync();
  }

  static const storageKey = 'wowgallery_source_appearance_v1';
  static const _defaultGreyFileName = 'default-grey.png';

  final Directory pluginRoot;
  final SharedPreferences preferences;
  final SourceIconCache _iconCache;
  final Future<Uint8List> Function(Uint8List raw) _prepareAvatar;

  final Map<String, SourceAppearanceConfig> _configs = {};
  final Map<String, Uint8List> _avatarBytes = {};
  final Map<String, SourceBranding?> _resolvedBrandings = {};
  final Map<String, Future<void>> _inFlight = {};
  Uint8List? _defaultGreyBytes;
  Future<Uint8List?>? _defaultGreyFuture;
  int _version = 0;

  int get version => _version;

  Directory get _avatarsDir => Directory(p.join(pluginRoot.path, 'avatars'));

  static Future<Uint8List> _defaultPrepareAvatar(Uint8List raw) =>
      compute(prepareCustomSourceAvatar, raw, debugLabel: 'source-avatar-crop');

  void _loadConfigsFromPrefs() {
    final raw = readLocalPreference<String>(preferences, storageKey);
    if (raw == null || raw.isEmpty) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      for (final entry in decoded.entries) {
        if (entry.key is String && entry.value is Map) {
          _configs[entry.key as String] = SourceAppearanceConfig.fromJson(
            jsonMap(entry.value),
          );
        }
      }
    } catch (_) {
      // Ignore corrupt preference payloads and rebuild lazily.
    }
  }

  void _warmSavedFilesSync() {
    try {
      final dir = _avatarsDir;
      if (!dir.existsSync()) return;
      final greyFile = File(p.join(dir.path, _defaultGreyFileName));
      if (greyFile.existsSync()) {
        final bytes = greyFile.readAsBytesSync();
        if (bytes.isNotEmpty) {
          _defaultGreyBytes = bytes;
          _iconCache.put(
            kDefaultSourceAvatarColor,
            kPersistedAvatarPixelSize,
            bytes,
          );
        }
      }
      for (final entry in _configs.entries) {
        final name = entry.value.avatarFile;
        if (name == null || name.isEmpty) continue;
        final file = File(p.join(dir.path, p.basename(name)));
        if (!file.existsSync()) continue;
        final bytes = file.readAsBytesSync();
        if (bytes.isNotEmpty) {
          _avatarBytes[entry.key] = bytes;
          if (!entry.value.hasCustomAvatar &&
              entry.value.avatarRenderedColor != null) {
            _iconCache.put(
              entry.value.avatarRenderedColor!,
              kPersistedAvatarPixelSize,
              bytes,
            );
          }
        }
      }
    } catch (_) {
      // Non-fatal: async prepare will regenerate if disk read fails.
    }
  }

  SourceAppearanceConfig configFor(String instanceId) =>
      _configs[instanceId] ?? const SourceAppearanceConfig();

  /// Resolves the effective [SourceBranding] for [instanceId], combining any
  /// user theme-color override with the plugin manifest's declared branding.
  SourceBranding? effectiveBranding(
    String instanceId,
    SourceBranding? manifestBranding,
  ) {
    final cfg = configFor(instanceId);
    final SourceBranding? resolved;
    if (cfg.themeColorMode == 'custom' && cfg.themeColor != null) {
      resolved = SourceBranding.fromJson({
        'color': _formatHexColor(cfg.themeColor!),
      });
    } else if (cfg.themeColorMode == 'none') {
      resolved = null;
    } else {
      resolved = manifestBranding;
    }
    _resolvedBrandings[instanceId] = resolved;
    return resolved;
  }

  /// Synchronous branding lookup for widgets that have already resolved once.
  SourceBranding? peekBranding(String instanceId) =>
      _resolvedBrandings[instanceId];

  /// Synchronous avatar lookup (zero waiting-frame flash in source switcher).
  Uint8List? peekAvatarBytes(String instanceId) => _avatarBytes[instanceId];

  /// Synchronous default grey avatar lookup (`#9CA3AF`, same as device gallery).
  Uint8List? peekDefaultGreyBytes() => _defaultGreyBytes;

  Future<void> _persistConfigs() async {
    final encoded = jsonEncode({
      for (final entry in _configs.entries) entry.key: entry.value.toJson(),
    });
    await commitLocalPreference(preferences, storageKey, encoded);
  }

  Future<void> _writeAtomic(File target, Uint8List bytes) async {
    await target.parent.create(recursive: true);
    final tmp = File(
      '${target.path}.tmp.${DateTime.now().microsecondsSinceEpoch}',
    );
    await tmp.writeAsBytes(bytes, flush: true);
    if (await target.exists()) {
      await target.delete();
    }
    await tmp.rename(target.path);
  }

  Future<void> _deleteIfExists(String? fileName) async {
    if (fileName == null || fileName.isEmpty) return;
    if (fileName == _defaultGreyFileName) return;
    final file = File(p.join(_avatarsDir.path, p.basename(fileName)));
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  Future<Uint8List?> ensureDefaultGreyAvatar() {
    if (_defaultGreyBytes != null) {
      return Future<Uint8List?>.value(_defaultGreyBytes);
    }
    return _defaultGreyFuture ??= _buildDefaultGreyAvatar().whenComplete(() {
      _defaultGreyFuture = null;
    });
  }

  Future<Uint8List?> _buildDefaultGreyAvatar() async {
    final file = File(p.join(_avatarsDir.path, _defaultGreyFileName));
    if (await file.exists()) {
      final bytes = await file.readAsBytes();
      if (bytes.isNotEmpty) {
        _defaultGreyBytes = bytes;
        _iconCache.put(
          kDefaultSourceAvatarColor,
          kPersistedAvatarPixelSize,
          bytes,
        );
        return bytes;
      }
    }
    final bytes = await _iconCache.image(
      kDefaultSourceAvatarColor,
      kPersistedAvatarPixelSize,
    );
    if (bytes == null) return null;
    try {
      await _writeAtomic(file, bytes);
    } catch (_) {}
    _defaultGreyBytes = bytes;
    _version++;
    notifyListeners();
    return bytes;
  }

  /// Ensures [instanceId] has its persisted PNG avatar ready on disk & in RAM.
  ///
  /// - No custom avatar & no theme color -> uses persisted default grey avatar.
  /// - No custom avatar & has theme color -> computes once via existing
  ///   [recolorSourceIcon], persists into plugin storage, and reuses thereafter.
  /// - Custom avatar -> loads persisted custom PNG into RAM.
  Future<void> ensurePrepared(
    String instanceId,
    SourceBranding? manifestBranding,
  ) {
    final running = _inFlight[instanceId];
    if (running != null) return running;
    final future = _ensurePreparedInternal(instanceId, manifestBranding)
        .whenComplete(() {
          _inFlight.remove(instanceId);
        });
    _inFlight[instanceId] = future;
    return future;
  }

  Future<void> _ensurePreparedInternal(
    String instanceId,
    SourceBranding? manifestBranding,
  ) async {
    final cfg = configFor(instanceId);
    final branding = effectiveBranding(instanceId, manifestBranding);

    if (cfg.hasCustomAvatar) {
      if (!_avatarBytes.containsKey(instanceId)) {
        final file = File(
          p.join(_avatarsDir.path, p.basename(cfg.avatarFile!)),
        );
        if (await file.exists()) {
          final bytes = await file.readAsBytes();
          if (bytes.isNotEmpty) {
            _avatarBytes[instanceId] = bytes;
            _version++;
            notifyListeners();
            return;
          }
        }
      } else {
        return;
      }
    }

    final effectiveColor = branding?.color;
    if (effectiveColor == null) {
      // Neither avatar nor theme color set -> default grey avatar (#9CA3AF).
      final grey = await ensureDefaultGreyAvatar();
      if (grey != null && !identical(_avatarBytes[instanceId], grey)) {
        _avatarBytes[instanceId] = grey;
        _version++;
        notifyListeners();
      }
      return;
    }

    final rgb = effectiveColor & 0xFFFFFF;
    final existingFile = cfg.avatarFile == null
        ? null
        : File(p.join(_avatarsDir.path, p.basename(cfg.avatarFile!)));
    if (cfg.avatarMode == 'auto' &&
        cfg.avatarRenderedColor == rgb &&
        existingFile != null &&
        await existingFile.exists()) {
      if (!_avatarBytes.containsKey(instanceId)) {
        final bytes = await existingFile.readAsBytes();
        if (bytes.isNotEmpty) {
          _avatarBytes[instanceId] = bytes;
          _iconCache.put(rgb, kPersistedAvatarPixelSize, bytes);
          _version++;
          notifyListeners();
        }
      }
      return;
    }

    // Compute once with existing recolorSourceIcon and save inside plugin dir.
    final tinted = await _iconCache.image(rgb, kPersistedAvatarPixelSize);
    if (tinted == null) return;
    final nextRev = cfg.revision + 1;
    final fileName = '${_safeAvatarPrefix(instanceId)}-tinted-v$nextRev.png';
    final file = File(p.join(_avatarsDir.path, fileName));
    await _writeAtomic(file, tinted);
    final oldFile = cfg.avatarFile;
    _configs[instanceId] = cfg.copyWith(
      avatarMode: 'auto',
      avatarFile: fileName,
      avatarRenderedColor: rgb,
      revision: nextRev,
    );
    _avatarBytes[instanceId] = tinted;
    await _persistConfigs();
    if (oldFile != null && oldFile != fileName) {
      await _deleteIfExists(oldFile);
    }
    _version++;
    notifyListeners();
  }

  /// Pre-warms every installed source instance so the source switcher opens
  /// with zero recomputation and zero icon flash.
  Future<void> prepareAll(
    Iterable<SourceInstance> instances,
    PluginPackages packages,
  ) async {
    await ensureDefaultGreyAvatar();
    for (final instance in List<SourceInstance>.of(instances)) {
      try {
        final pkg = await packages.active(instance.pluginId);
        await ensurePrepared(instance.id, pkg?.manifest.branding);
      } catch (_) {}
    }
  }

  /// Sets or clears the custom theme color for [instanceId].
  ///
  /// When no custom avatar is set, immediately runs [recolorSourceIcon] and
  /// saves the resulting themed PNG into plugin storage (or switches to the
  /// default grey avatar if theme color is cleared).
  Future<void> setThemeColor(
    String instanceId,
    int? color,
    SourceBranding? manifestBranding, {
    bool inheritManifest = false,
  }) async {
    final cfg = configFor(instanceId);
    final nextMode = inheritManifest
        ? 'manifest'
        : (color != null ? 'custom' : 'none');
    final next = cfg.copyWith(
      themeColorMode: nextMode,
      themeColor: color != null ? (0xFF000000 | (color & 0xFFFFFF)) : null,
      clearThemeColor: inheritManifest || color == null,
    );
    _configs[instanceId] = next;
    await _persistConfigs();

    final effective = effectiveBranding(instanceId, manifestBranding);
    if (!next.hasCustomAvatar) {
      if (effective?.color == null) {
        final oldFile = next.avatarFile;
        _configs[instanceId] = next.copyWith(
          avatarMode: 'auto',
          clearAvatarFile: true,
          clearAvatarRenderedColor: true,
        );
        await _persistConfigs();
        await _deleteIfExists(oldFile);
        final grey = await ensureDefaultGreyAvatar();
        if (grey != null) {
          _avatarBytes[instanceId] = grey;
        } else {
          _avatarBytes.remove(instanceId);
        }
      } else {
        await _ensurePreparedInternal(instanceId, manifestBranding);
        return;
      }
    }
    _version++;
    notifyListeners();
  }

  /// Crops, resizes to 256×256 PNG, and persists a custom avatar for [instanceId].
  Future<void> setCustomAvatar(
    String instanceId,
    Uint8List rawImageBytes,
    SourceBranding? manifestBranding,
  ) async {
    final prepared = await _prepareAvatar(rawImageBytes);
    final cfg = configFor(instanceId);
    final nextRev = cfg.revision + 1;
    final fileName = '${_safeAvatarPrefix(instanceId)}-custom-v$nextRev.png';
    final file = File(p.join(_avatarsDir.path, fileName));
    await _writeAtomic(file, prepared);
    final oldFile = cfg.avatarFile;
    _configs[instanceId] = cfg.copyWith(
      avatarMode: 'custom',
      avatarFile: fileName,
      clearAvatarRenderedColor: true,
      revision: nextRev,
    );
    _avatarBytes[instanceId] = prepared;
    effectiveBranding(instanceId, manifestBranding);
    await _persistConfigs();
    if (oldFile != null && oldFile != fileName) {
      await _deleteIfExists(oldFile);
    }
    _version++;
    notifyListeners();
  }

  /// Clears a custom avatar and reverts to auto-tinted theme avatar (or default grey).
  Future<void> resetAvatarToAuto(
    String instanceId,
    SourceBranding? manifestBranding,
  ) async {
    final cfg = configFor(instanceId);
    final oldFile = cfg.avatarFile;
    _configs[instanceId] = cfg.copyWith(
      avatarMode: 'auto',
      clearAvatarFile: true,
      clearAvatarRenderedColor: true,
    );
    _avatarBytes.remove(instanceId);
    await _persistConfigs();
    await _deleteIfExists(oldFile);
    await _ensurePreparedInternal(instanceId, manifestBranding);
    _version++;
    notifyListeners();
  }

  /// Forget an uninstalled source without generating a replacement avatar.
  Future<void> removeInstance(String instanceId) async {
    await _inFlight[instanceId];
    final config = _configs.remove(instanceId);
    if (config != null) {
      // Commit first. A rejected preference write must leave the retained
      // source pointing at a usable avatar, including after a restart.
      try {
        await _persistConfigs();
      } catch (_) {
        _configs[instanceId] = config;
        rethrow;
      }
      final file = config.avatarFile;
      final prefix = _safeAvatarPrefix(instanceId);
      if (file != null &&
          (file.startsWith('$prefix-tinted-v') ||
              file.startsWith('$prefix-custom-v')) &&
          p.basename(file) == file &&
          !_configs.values.any((other) => other.avatarFile == file)) {
        final saved = File(p.join(_avatarsDir.path, file));
        try {
          if (await saved.exists()) await saved.delete();
        } on FileSystemException {
          // Preserve ownership of the file so removal can be retried.
          _configs[instanceId] = config;
          await _persistConfigs();
          rethrow;
        }
      }
    }
    _resolvedBrandings.remove(instanceId);
    _avatarBytes.remove(instanceId);
    _version++;
    notifyListeners();
  }

  /// Resets both avatar and theme color back to the plugin manifest defaults.
  Future<void> resetAllToDefault(
    String instanceId,
    SourceBranding? manifestBranding,
  ) async {
    final cfg = configFor(instanceId);
    final oldFile = cfg.avatarFile;
    _configs.remove(instanceId);
    _avatarBytes.remove(instanceId);
    await _persistConfigs();
    await _deleteIfExists(oldFile);
    await _ensurePreparedInternal(instanceId, manifestBranding);
    _version++;
    notifyListeners();
  }
}
