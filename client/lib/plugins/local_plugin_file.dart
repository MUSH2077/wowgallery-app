part of 'plugin_packages.dart';

/// A portable set of independently signed WGPs from one personal publisher.
/// The envelope is transport only. Do not trust names, scopes or versions
/// outside the signed bytes. Official catalogs retain their generation checks.
final class LocalPluginFile {
  LocalPluginFile._(this.publisher, this._key, this._items);

  final String publisher;
  final List<int> _key;
  final Map<String, _LocalEntry> _items;
  String get fingerprint => PluginPackages.fingerprint(_key);
  Iterable<PluginManifest> get manifests =>
      _items.values.map((e) => e.manifest);

  static Future<LocalPluginFile> parse(String raw) async {
    const invalid = FormatException('Invalid local plugin file');
    if (raw.length > 8 * 1024 * 1024) throw invalid;
    try {
      final file = jsonDecode(raw) as Map<String, dynamic>;
      final entries = file['packages'] as List;
      final key = base64Decode(file['publicKey'] as String);
      if (file['format'] != 'wowgallery-local-plugins' ||
          file['version'] != 1 ||
          key.length != 32 ||
          entries.isEmpty ||
          entries.length > 32 ||
          DistributionPolicy.fingerprints.containsValue(
            PluginPackages.fingerprint(key),
          )) {
        throw invalid;
      }
      final items = <String, _LocalEntry>{};
      String? publisher;
      var total = 0;
      for (final row in entries) {
        final bytes = base64Decode(row['package'] as String);
        final signature = base64Decode(row['signature'] as String);
        final signed = SignedPluginPackage(bytes, signature, key);
        if (signature.length != 64 || bytes.length > 4 * 1024 * 1024) {
          throw invalid;
        }
        final package = await PluginPackages._verifySignature(signed);
        final m = package.manifest;
        total += package.source.length + jsonEncode(m.toJson()).length;
        publisher ??= m.publisher;
        if (total > 16 * 1024 * 1024 ||
            items.containsKey(m.id) ||
            m.publisher != publisher ||
            !RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9._-]{0,95}$').hasMatch(publisher) ||
            DistributionPolicy.fingerprints.containsKey(publisher) ||
            DistributionPolicy.baseIds.contains(m.id) ||
            PluginPackages.retiredImageSearchIds.contains(m.id) ||
            m.domains.any(
              (d) =>
                  d != '@configured' &&
                  (d.length > 255 ||
                      !RegExp(r'^[a-zA-Z0-9*._:-]+$').hasMatch(d)),
            )) {
          throw invalid;
        }
        items[m.id] = _LocalEntry(m, signed);
      }
      return LocalPluginFile._(publisher!, key, items);
    } on Object {
      // Never echo the contents of the selected file in an error banner.
      throw invalid;
    }
  }

  /// Bind the review to this installation, publisher and activation epochs.
  /// Reopening a file after a partial install skips already installed versions.
  LocalPluginReview review(PluginPackages packages) {
    final prior = packages._trusted[publisher];
    final key = base64Encode(_key);
    if (prior != null && prior != key) {
      throw const FormatException('Publisher key mismatch');
    }
    final blocked = <String>{};
    final current = <String>{};
    final epochs = <String, int>{};
    for (final entry in _items.values) {
      final m = entry.manifest;
      final id = m.id;
      final info = jsonMap(packages._activePackages[id]);
      final previous = packages.installedVersion(id);
      if (packages.bundled.containsKey(id) ||
          packages.isRemoving(id) ||
          packages.isRetired(id) ||
          info.isNotEmpty &&
              (packages.installedPublisher(id) != publisher ||
                  info['publisherKey'] != key ||
                  info['role'] != null && info['role'] != m.role.name)) {
        blocked.add(id);
        continue;
      }
      if (previous != null) {
        final comparison = Version.parse(
          m.version,
        ).compareTo(Version.parse(previous));
        if (comparison < 0 ||
            comparison == 0 &&
                info['packageSha256'] !=
                    sha256.convert(entry.signed.bytes).toString()) {
          blocked.add(id);
          continue;
        }
        if (comparison == 0 && !packages.wasDeleted(id)) {
          current.add(id);
          continue;
        }
      }
      epochs[id] = packages.activationEpoch(id);
    }
    return LocalPluginReview._(
      this,
      packages,
      epochs,
      prior != null,
      Set.unmodifiable(blocked),
      Set.unmodifiable(current),
    );
  }
}

final class _LocalEntry {
  const _LocalEntry(this.manifest, this.signed);
  final PluginManifest manifest;
  final SignedPluginPackage signed;
}

final class LocalPluginReview {
  LocalPluginReview._(
    this.file,
    this._packages,
    this._epochs,
    this.trusted,
    this.blocked,
    this.current,
  );
  final LocalPluginFile file;
  final PluginPackages _packages;
  final Map<String, int> _epochs;
  final bool trusted;
  final Set<String> blocked, current;
  Iterable<PluginManifest> get available =>
      file.manifests.where((m) => _epochs.containsKey(m.id));

  /// Re-trusting an identical local file never switches a disabled plugin on.
  Future<void> restoreTrust() async {
    if (trusted ||
        current.isEmpty ||
        !current.every(file.review(_packages).current.contains)) {
      throw StateError('Review changed');
    }
    await _packages.trust(file.publisher, file._key);
  }

  /// Invoke only after explicit fingerprint, access and source-reuse review.
  /// A committed plugin remains installed if a later package fails.
  Future<void> install(
    Set<String> selected, {
    required void Function(String id) checkSources,
    required Future<void> Function(PluginManifest manifest) onInstalled,
  }) async {
    final ids = Set<String>.of(selected);
    if (ids.isEmpty || !_epochs.keys.toSet().containsAll(ids)) {
      throw StateError('Invalid selection');
    }
    void check(String id) {
      if (_packages.activationEpoch(id) != _epochs[id]) {
        throw StateError('Plugin changed during review');
      }
      checkSources(id);
    }

    for (final id in ids) {
      check(id);
    }
    if (!trusted) {
      await _packages.trust(file.publisher, file._key);
    }
    for (final id in ids) {
      check(id);
      final item = file._items[id]!;
      final installed = await _packages.install(
        item.signed,
        fromRepository: true,
        allowNewPermissions: true,
        checkCurrent: () => check(id),
      );
      await onInstalled(installed.manifest);
    }
  }
}
