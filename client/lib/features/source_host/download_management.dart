import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../plugins/source_downloads.dart';
import '../../plugins/source_registry.dart';

class DownloadTargetException implements Exception {
  const DownloadTargetException(this.messageKey);
  final String messageKey;
}

enum DownloadFilter {
  all,
  active,
  paused,
  failed,
  completed;

  bool includes(SourceDownload task) => switch (this) {
    all => true,
    active => task.status == 'queued' || task.status == 'running',
    paused => task.status == 'paused',
    failed => task.status == 'failed',
    completed => task.status == 'completed',
  };
}

/// Resolves the persisted source reference, never a URL from download history.
Future<({SourceWork work, int index})> locateDownload(
  SourceRegistry registry,
  SourceDownload task, {
  required bool media,
  required bool Function() current,
}) async {
  final id = task.ref.work.instanceId;
  final source = registry.store.metadata(id);
  if (source == null || !source.enabled) {
    throw const DownloadTargetException('hDownloadSourceUnavailable');
  }
  final context = registry.browseSessionContext(id);
  void check() {
    if (!current() || registry.browseSessionContext(id) != context) {
      throw const DownloadTargetException('hDownloadTargetChanged');
    }
  }

  check();
  var work = await registry.getWork(task.ref.work);
  check();
  if (work.ref.instanceId != id || work.id != task.ref.work.id) {
    throw const DownloadTargetException('hDownloadSourceUnavailable');
  }
  if (!media) return (work: work, index: 0);
  work = await registry.completeMedia(work);
  check();
  final animation = jsonMap(work.data['animation']);
  final index =
      task.ref.quality == 'animation' &&
          animation.isNotEmpty &&
          '${animation['assetId'] ?? 'animation'}' == task.ref.id
      ? 0
      : work.assets.indexWhere((asset) => '${asset['id']}' == task.ref.id);
  if (index < 0 || work.assets.isEmpty) {
    throw const DownloadTargetException('hDownloadAssetUnavailable');
  }
  final variant = task.ref.variantId;
  if (variant != null &&
      !SourceMediaItem.fromJson(
        work.assets[index],
      ).playableVariants.any((v) => v.id == variant)) {
    throw const DownloadTargetException('hDownloadVariantUnavailable');
  }
  return (work: work, index: index);
}
