import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'source_media_policy.dart';
import 'source_registry.dart';

/// A successful legacy toggle returns ok. Journaled writes must also supply
/// the verified state. Never turn an ambiguous response into another write.
bool bookmarkConfirmed(
  Map<String, dynamic> receipt,
  bool desired, {
  bool journaled = false,
}) {
  if (receipt['confirmed'] == false ||
      receipt['ok'] == false ||
      receipt.containsKey('_error')) {
    return false;
  }
  if (journaled && receipt['confirmed'] != true) return false;
  if (receipt.containsKey('isFavorite')) {
    return receipt['isFavorite'] == desired;
  }
  return !journaled && receipt['ok'] == true;
}

final _active = Expando<Set<(String, String)>>();

/// Also cover the gap before an interaction acquires its journal lock,
/// including the identity read and any confirmation sheet.
Future<void> withBookmarkIntent(
  SourceRegistry registry,
  WorkRef ref,
  Future<void> Function() action,
) async {
  final pending = _active[registry] ??= {};
  final key = (ref.instanceId, ref.id);
  if (!pending.add(key)) return;
  try {
    await action();
  } finally {
    pending.remove(key);
  }
}

Future<void> afterBookmark(
  SourceRegistry registry,
  SourceWork work, {
  required bool wasFavorite,
  required Map<String, dynamic> receipt,
  required bool Function() current,
  bool journaled = false,
  Future<void> Function(SourceWork)? download,
  void Function(Object)? onFailure,
}) async {
  if (wasFavorite ||
      !bookmarkConfirmed(receipt, true, journaled: journaled) ||
      !current()) {
    return;
  }
  final instance = work.instanceId;
  final description = registry.cachedDescription(instance);
  final creator = registry.gallery.entity(instance, 'creator', work.creator);
  Map<String, dynamic> preferences() => registry.store.find(instance).config;
  Future<void> attempt(Future<void> Function() run) async {
    try {
      await run();
    } catch (error) {
      if (onFailure == null) rethrow;
      if (current()) onFailure(error);
    }
  }

  if (preferences()['followAfterBookmark'] == true &&
      registry.capabilityPolicies
          .policyFor(instance)
          .allowsOperation(registry.cachedRawDescription(instance), 'follow') &&
      creator['id'] != null &&
      creator['isFollowed'] != true &&
      creator['followState'] != 'pending' &&
      (description == null ||
          description.capabilities.supports('follow') &&
              description.interactions
                  .where((v) => v.scope == 'creator' && v.isFollow)
                  .every(
                    (v) =>
                        v.enabled &&
                        !v.confirmationRequired &&
                        v.appliesTo(creator),
                  ))) {
    await attempt(() async {
      final result = await registry.call(instance, 'follow', {
        'id': creator['id'],
        'value': true,
      });
      if (current() &&
          (result['confirmed'] == false ||
              result['ok'] == false ||
              result['isFollowed'] == false)) {
        throw registry.responseError(
          instance,
          result,
          '关注结果待核对',
          code: 'pending_write',
        );
      }
    });
  }
  if (!current() ||
      download == null ||
      !registry.capabilityPolicies.policyFor(instance).allowsMediaDownload ||
      preferences()['downloadAfterBookmark'] != true) {
    return;
  }
  await attempt(() async {
    final complete = work.mediaComplete
        ? work
        : await registry.completeMedia(work);
    if (current() &&
        preferences()['downloadAfterBookmark'] == true &&
        SourceMediaPolicy(
          registry.cachedDescription(instance),
        ).canSaveImages(complete)) {
      await download(complete);
    }
  });
}
