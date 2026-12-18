import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'creator_library.dart';
import 'source_browse_policy.dart';
import 'plugin_runtime.dart';
import 'source_registry.dart';
import 'source_instance_directory.dart';

enum MixedParticipationStatus {
  ready,
  unbound,
  signIn,
  disabled,
  conflict,
  unknown,
  unsupported,
}

class MixedParticipationAccount {
  const MixedParticipationAccount(
    this.account,
    this.sourceName,
    this.streams,
    this.status,
  );
  final CreatorAccount account;
  final String sourceName;
  final List<CreatorWorkStream> streams;
  final MixedParticipationStatus status;
  bool get supported => streams.isNotEmpty;
  bool get selectable => account.bound && supported;
  bool get visible =>
      supported ||
      account.bound &&
          {
            MixedParticipationStatus.unknown,
            MixedParticipationStatus.signIn,
            MixedParticipationStatus.disabled,
          }.contains(status);
}

/// Presentation eligibility is independent from participation preferences.
/// In particular hiding a link must never turn it into an explicit exclusion.
class MixedParticipationCatalog {
  const MixedParticipationCatalog({
    this.instances = const {},
    this.plugins = const {},
    this.instanceNames = const {},
    this.disabledInstances = const {},
    this.signInInstances = const {},
  });
  final Map<String, SourceDescription?> instances, plugins;
  final Map<String, String> instanceNames;
  final Set<String> disabledInstances, signInInstances;

  MixedParticipationAccount describe(CreatorAccount account) {
    final host = Uri.tryParse(account.url)?.host ?? '';
    final name =
        instanceNames[account.instanceId] ??
        (host.isEmpty ? account.instanceId : host);
    if (!account.bound) {
      final declaration = plugins.values
          .whereType<SourceDescription>()
          .where(
            (d) =>
                d.creatorStreams.isNotEmpty &&
                d.creatorIntegration.accepts(account.url),
          )
          .firstOrNull;
      return MixedParticipationAccount(
        account,
        name,
        declaration?.creatorStreams ?? const [],
        declaration != null
            ? MixedParticipationStatus.unbound
            : plugins.values.contains(null)
            ? MixedParticipationStatus.unknown
            : MixedParticipationStatus.unsupported,
      );
    }
    final declaration = instances[account.instanceId];
    final streams = declaration?.creatorStreams ?? <CreatorWorkStream>[];
    final status = disabledInstances.contains(account.instanceId)
        ? MixedParticipationStatus.disabled
        : signInInstances.contains(account.instanceId) ||
              account.status == 'auth'
        ? MixedParticipationStatus.signIn
        : declaration == null
        ? MixedParticipationStatus.unknown
        : streams.isEmpty
        ? MixedParticipationStatus.unsupported
        : ['conflict', 'identity_changed'].contains(account.status)
        ? MixedParticipationStatus.conflict
        : MixedParticipationStatus.ready;
    return MixedParticipationAccount(account, name, streams, status);
  }

  static Future<MixedParticipationCatalog> load(
    SourceRegistry registry, {
    PluginCancellation? cancellation,
  }) async {
    final revision = registry.packages.activationRevision;
    final allSources = registry.store.instances.toList();
    final directory = await SourceInstanceDirectory.resolve(
      allSources,
      registry.packages.inspect,
    );
    cancellation?.check();
    final sources = directory.content;
    final contexts = {
      for (final s in sources) s.id: registry.browseSessionContext(s.id),
    };
    final instances = <String, SourceDescription?>{},
        plugins = <String, SourceDescription?>{};
    for (final source in sources) {
      cancellation?.check();
      try {
        instances[source.id] =
            registry.cachedDescription(source.id) ??
            await registry.localSpecification(
              source.id,
              cancellation: cancellation,
            );
        plugins['instance/${source.id}'] = instances[source.id];
      } catch (_) {
        cancellation?.check();
        instances[source.id] = null;
      }
    }
    for (final id in registry.packages.pluginIds) {
      cancellation?.check();
      try {
        final package = await registry.packages.inspect(id);
        cancellation?.check();
        if (package?.manifest.role != SourcePluginRole.content) continue;
        plugins[id] = await registry.localPluginSpecification(
          id,
          cancellation: cancellation,
        );
      } catch (_) {
        cancellation?.check();
        plugins[id] = null;
      }
    }
    cancellation?.check();
    if (revision != registry.packages.activationRevision ||
        contexts.entries.any(
          (e) =>
              registry.store.metadata(e.key) == null ||
              registry.browseSessionContext(e.key) != e.value,
        ) ||
        allSources.length != registry.store.instances.length) {
      throw const PluginExecutionException(
        'Source changed during local declaration',
        code: 'auth_changed',
      );
    }
    return MixedParticipationCatalog(
      instances: instances,
      plugins: plugins,
      instanceNames: {for (final s in sources) s.id: s.name},
      disabledInstances: {
        for (final s in sources)
          if (!s.enabled || !registry.packages.isEnabled(s.pluginId)) s.id,
      },
      signInInstances: {
        for (final s in sources)
          if (registry.accountNeedsLogin(s.id) ||
              registry.accountAccessFailure(s.id) != null)
            s.id,
      },
    );
  }
}
