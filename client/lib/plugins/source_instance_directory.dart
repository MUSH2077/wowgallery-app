import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import 'plugin_packages.dart';
import 'plugin_runtime.dart';

enum SourceDirectoryFailure { missingPackage, verification, roleMismatch }

/// Role classification comes from verified packages, never from editable config.
class SourceInstanceDirectory {
  SourceInstanceDirectory._(
    this.content,
    this.imageSearch,
    this.unavailable,
    this.failures,
  );
  final List<SourceInstance> content, imageSearch, unavailable;
  final Map<String, SourceDirectoryFailure> failures;

  static const _serviceOperations = {
    'describe',
    'imageSearch',
    'imageSearchPage',
    'beginAuth',
    'completeAuth',
    'refreshAuth',
    'identityAuth',
    'pollAuth',
    'cancelAuth',
    'logout',
  };

  static bool allows(SourcePluginRole role, String operation) =>
      role == SourcePluginRole.content
      ? !const {'imageSearch', 'imageSearchPage'}.contains(operation)
      : _serviceOperations.contains(operation);

  static void requireOperation(SourcePluginRole role, String operation) {
    if (!allows(role, operation)) {
      throw const PluginExecutionException(
        'This instance role does not support the operation',
        code: 'role_operation',
      );
    }
  }

  static void requireBinding(PluginManifest manifest, SourceInstance instance) {
    if (manifest.role != instance.role) {
      throw const PluginExecutionException(
        'Plugin and instance roles do not match',
        code: 'role_mismatch',
      );
    }
    if (manifest.id != instance.pluginId) {
      throw const PluginExecutionException(
        'Plugin does not own this instance',
        code: 'plugin_mismatch',
      );
    }
  }

  static void validateDescription(
    SourcePluginRole role,
    SourceDescription description, {
    PluginManifest? manifest,
  }) {
    requireAuthDelegates(role, description.auth.data);
    if (description.imageSearch?.paginationMode == 'resubmit' &&
        manifest != null &&
        !manifest.requiredHostCapabilities.contains('imageSearch.resubmit')) {
      throw const FormatException('Image resend requires a signed capability');
    }
    if (role == SourcePluginRole.imageSearch) {
      if (description.capabilities.supports('imageSearch') &&
              description.imageSearch == null ||
          description.capabilities.supports('imageSearchPage') &&
              (!description.capabilities.supports('imageSearch') ||
                  manifest != null &&
                      !manifest.requiredHostCapabilities.contains(
                        'imageSearch.pagination',
                      )) ||
          description.capabilities.operations.any(
            (operation) => !allows(role, operation),
          )) {
        throw const FormatException('Invalid image search service operations');
      }
    } else if (description.imageSearch != null ||
        description.capabilities.supports('imageSearch') ||
        description.capabilities.supports('imageSearchPage')) {
      throw const FormatException('Image search requires a service role');
    }
  }

  /// Renewal delegates cannot turn an allowed request into a different role's
  /// operation. New services use auth-only delegates, never another upload.
  static void requireAuthDelegates(
    SourcePluginRole role,
    Map<String, dynamic> auth,
  ) {
    for (final entry in const {
      'refreshOperation': 'refreshAuth',
      'identityOperation': 'identityAuth',
    }.entries) {
      final operation = auth[entry.key];
      if (operation == null) continue;
      if (operation is! String) {
        throw const FormatException('Invalid auth delegate');
      }
      requireOperation(role, operation);
      if (role == SourcePluginRole.imageSearch && operation != entry.value) {
        throw const FormatException('Services require auth-only delegates');
      }
    }
  }

  /// Inspect performs local signature/digest checks; classification has no
  /// describe, network, credential or health-check side effects. The caller
  /// owns publication/cancellation when its store or activation epoch changes.
  static Future<SourceInstanceDirectory> resolve(
    Iterable<SourceInstance> instances,
    Future<SourcePackage?> Function(String) inspect,
  ) async {
    final packages = <String, Future<SourcePackage?>>{};
    final content = <SourceInstance>[],
        services = <SourceInstance>[],
        unavailable = <SourceInstance>[];
    final failures = <String, SourceDirectoryFailure>{};
    for (final instance in List<SourceInstance>.of(instances)) {
      if (instance.role == SourcePluginRole.imageSearch &&
          PluginPackages.retiredImageSearchIds.contains(instance.pluginId)) {
        continue;
      }
      SourcePackage? source;
      try {
        source = await packages.putIfAbsent(
          instance.pluginId,
          () => inspect(instance.pluginId),
        );
        if (source != null && source.manifest.id != instance.pluginId) {
          source = null;
          failures[instance.id] = SourceDirectoryFailure.verification;
        }
      } on Exception catch (error) {
        if (error is PluginExecutionException &&
            const {'cancelled', 'auth_changed'}.contains(error.code)) {
          rethrow;
        }
        failures[instance.id] = SourceDirectoryFailure.verification;
      }
      if (source == null || source.manifest.role != instance.role) {
        unavailable.add(instance);
        failures.putIfAbsent(
          instance.id,
          () => source == null
              ? SourceDirectoryFailure.missingPackage
              : SourceDirectoryFailure.roleMismatch,
        );
      } else if (source.manifest.role == SourcePluginRole.imageSearch) {
        services.add(instance);
      } else {
        content.add(instance);
      }
    }
    return SourceInstanceDirectory._(
      List.unmodifiable(content),
      List.unmodifiable(services),
      List.unmodifiable(unavailable),
      Map.unmodifiable(failures),
    );
  }
}
