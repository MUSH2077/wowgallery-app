import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'host_release.dart';
import 'preference_store.dart';

final hostUpdatesProvider = ChangeNotifierProvider<HostUpdates>(
  (ref) =>
      HostUpdates(ref.watch(sharedPreferencesProvider), HostUpdateClient()),
);

class HostUpdates extends ChangeNotifier {
  HostUpdates(this._prefs, this.client, {DateTime Function()? clock})
    : _now = clock ?? DateTime.now;
  final SharedPreferences _prefs;
  final HostUpdateClient client;
  final DateTime Function() _now;
  static const _prefix = 'host.updates.';
  T? _get<T>(String key) => readLocalPreference<T>(_prefs, '$_prefix$key');
  Future<void> _put(String key, Object? value) =>
      commitLocalPreference(_prefs, '$_prefix$key', value);
  bool get autoCheck => _get<bool>('automatic') ?? false;
  bool get autoDownload => _get<bool>('download') ?? false;
  bool get previews => _get<bool>('previews') ?? false;
  int get interval =>
      const [6, 24, 72].contains(_get<int>('hours')) ? _get<int>('hours')! : 24;
  String get _channel => previews ? 'preview' : 'stable';
  DateTime? get checked =>
      DateTime.tryParse(_get<String>('last.$_channel') ?? '');
  bool get skipped => release != null && release!.tag == _get<String>('skip');
  bool get snoozed => release != null && _snoozed(release!.tag);
  bool _snoozed(String tag) =>
      _get<String>('laterTag') == tag &&
      (DateTime.tryParse(_get<String>('laterUntil') ?? '')?.isAfter(_now()) ??
          false);
  bool get available =>
      release != null && build != null && release!.newerThan(build!);
  bool get showBadge => available && !skipped && !snoozed;
  // Persist a badge only. A cached version string must never authorize
  // a download or replace a fresh release manifest.
  String? get badge {
    if (release != null) return showBadge ? release!.tag : null;
    final fields = _get<String>('notice.$_channel')?.split('/');
    if (fields == null ||
        fields.length != 2 ||
        fields.first != build?.version) {
      return null;
    }
    final tag = fields.last;
    if (tag == _get<String>('skip') || _snoozed(tag)) return null;
    return tag;
  }

  bool get shouldPrompt =>
      problem == null &&
      release != null &&
      !busy &&
      !skipped &&
      !snoozed &&
      (available ||
          release!.version.toString() == build?.version &&
              _get<String>('shown') != release!.tag);

  HostBuild? build;
  HostRelease? release;
  UpdateProblem? problem;
  bool ready = false;
  bool checking = false;
  bool saving = false;
  bool exporting = false;
  double? progress;
  bool get busy => checking || progress != null || saving || exporting;
  CancelToken? _token;
  DateTime? _attempted;
  bool _closed = false;
  bool _automaticTransfer = false;
  bool _foreground = true;

  void _notify() {
    if (!_closed) notifyListeners();
  }

  @override
  void dispose() {
    _closed = true;
    _token?.cancel();
    client.close();
    super.dispose();
  }

  Future<void> _save(Map<String, Object?> values) async {
    if (busy) return;
    saving = true;
    _notify();
    try {
      for (final entry in values.entries) {
        await _put(entry.key, entry.value);
      }
      if (problem == UpdateProblem.settings) problem = null;
    } catch (_) {
      problem = UpdateProblem.settings;
    } finally {
      saving = false;
      _notify();
    }
  }

  Future<void> setAutomatic(bool value) =>
      _save({'automatic': value, if (!value) 'download': false});
  Future<void> setDownload(bool value) =>
      _save({'download': value && autoCheck});
  Future<void> setHours(int hours) => _save({'hours': hours});
  Future<void> setPreviews(bool value) async {
    if (busy || value == previews) return;
    await _save({'previews': value});
    if (_closed || previews != value) return;
    release = null;
    ready = false;
    await check(force: true);
  }

  Future<void> markShown() => _save({'shown': release?.tag});
  Future<void> skip() => _save({'skip': release?.tag});
  Future<void> later() => _save({
    'laterUntil': _now().add(const Duration(days: 1)).toIso8601String(),
    'laterTag': release?.tag,
  });
  Future<void> remind() =>
      _save({'skip': null, 'laterTag': null, 'laterUntil': null});

  /// No polling while the application is closed. A manual check ignores
  /// the interval but does not undo an explicit skip or start a download.
  Future<void> onForeground() async {
    _foreground = true;
    if (_closed || busy || !autoCheck) return;
    final now = _now();
    final last = checked;
    if (last != null &&
        !last.isAfter(now) &&
        now.difference(last) < Duration(hours: interval)) {
      if (build == null && _get<String>('notice.$_channel') != null) {
        try {
          build ??= await client.installed();
          _notify();
        } catch (_) {
          // The badge is optional. Manual checks report device errors.
        }
      }
      return;
    }
    if (_attempted != null &&
        !now.isBefore(_attempted!) &&
        now.difference(_attempted!) < const Duration(minutes: 15)) {
      return;
    }
    _attempted = now;
    await check(automatic: true, force: true);
  }

  void onBackground() {
    _foreground = false;
    if (_automaticTransfer) cancel();
  }

  Future<void> check({bool automatic = false, bool force = false}) async {
    if (_closed || busy) return;
    if (!force &&
        release != null &&
        problem == null &&
        checked != null &&
        _now().difference(checked!).abs() < const Duration(minutes: 10)) {
      return;
    }
    checking = true;
    problem = null;
    _notify();
    final token = _token = CancelToken();
    try {
      final current = build ??= await client.installed();
      if (_closed) return;
      final latest = await client.fetch(current, previews, token);
      if (_closed || token.isCancelled) return;
      release = latest;
      ready = false;
      ready =
          latest.canDownload(current) && await client.validate(current, latest);
      if (_closed) return;
      try {
        await _put(
          'notice.$_channel',
          available ? '${current.version}/${latest.tag}' : null,
        );
        await _put('last.$_channel', _now().toIso8601String());
      } catch (_) {
        problem = UpdateProblem.settings;
      }
    } on UpdateProblem catch (e) {
      problem = e;
    } on DioException catch (e) {
      if (!token.isCancelled) {
        problem = switch (e.response?.statusCode) {
          403 || 429 => UpdateProblem.rateLimit,
          404 => UpdateProblem.unavailable,
          _ => UpdateProblem.network,
        };
      }
    } on FormatException {
      problem = UpdateProblem.unavailable;
    } catch (_) {
      if (!token.isCancelled) problem = UpdateProblem.network;
    } finally {
      checking = false;
      _token = null;
      _notify();
    }
    if (!_closed &&
        _foreground &&
        automatic &&
        autoDownload &&
        showBadge &&
        problem == null &&
        !ready) {
      await download(automatic: true);
    }
  }

  void cancel() => _token?.cancel();

  Future<void> download({bool automatic = false}) async {
    final current = build, latest = release;
    if (_closed ||
        busy ||
        current == null ||
        latest == null ||
        !latest.canDownload(current) ||
        ready) {
      return;
    }
    final token = _token = CancelToken();
    problem = null;
    progress = 0;
    _automaticTransfer = automatic;
    _notify();
    try {
      if (automatic && !await client.unmetered()) return;
      if (_closed || token.isCancelled) return;
      await client.download(current, latest, token, (fraction) {
        progress = fraction;
        _notify();
      }, automatic: automatic);
      if (token.isCancelled || _closed) return;
      if (!await client.validate(current, latest)) {
        throw UpdateProblem.integrity;
      }
      ready = !token.isCancelled;
    } on UpdateProblem catch (e) {
      problem = e;
    } on DioException catch (_) {
      if (!token.isCancelled) problem = UpdateProblem.network;
    } catch (_) {
      if (!token.isCancelled) problem = UpdateProblem.storage;
    } finally {
      if (!ready) {
        try {
          await client.discard(current);
        } catch (_) {
          problem = UpdateProblem.storage;
        }
      }
      progress = null;
      _automaticTransfer = false;
      _token = null;
      _notify();
    }
  }

  Future<bool> export() async {
    if (!ready || busy || _closed) return false;
    exporting = true;
    problem = null;
    _notify();
    try {
      if (await client.validate(build!, release!, export: true)) return true;
      problem = UpdateProblem.integrity;
      ready = false;
      return false;
    } catch (_) {
      problem = UpdateProblem.storage;
      return false;
    } finally {
      exporting = false;
      _notify();
    }
  }
}
