import 'dart:convert';
import 'dart:typed_data';

import 'package:image/image.dart' as image;

// Public, non-secret QA contract. Host tests validate evidence, never permission.
const nativeCompletedAuthSuite = 'device-completed-auth-native';

String nativeCompletedAuthSignerDigest(String output) {
  final matches = RegExp(
    r'^(?:Signer #[0-9]+|V[1-4] Signer:) certificate SHA-256 digest: ([a-fA-F0-9]{64})\s*$',
    multiLine: true,
  ).allMatches(output).map((match) => match.group(1)!.toLowerCase()).toList();
  if (matches.length != 1) {
    throw StateError('Exactly one APK signer is required');
  }
  return matches.single;
}

const nativeCompletedAuthTarget =
    'integration_test/device_completed_auth_device_test.dart';
const nativeCompletedAuthDriver =
    'test_driver/device_completed_auth_driver.dart';
const nativeCompletedAuthPublisher =
    'b5f281ffc07b9b5696b8031289ed817e9328caa29e78d91f27fb16c1d6fabd51';

Map<String, dynamic> _map(Object? value) {
  if (value is! Map || value.keys.any((key) => key is! String)) return {};
  return Map<String, dynamic>.from(value);
}

bool _digest(Object? value) =>
    value is String && RegExp(r'^[a-f0-9]{64}$').hasMatch(value);

bool _count(Object? value, int minimum) => value is int && value >= minimum;

Object? _ordered(Object? value) {
  if (value is Map) {
    final keys = value.keys.map((key) => '$key').toList()..sort();
    return {for (final key in keys) key: _ordered(value[key])};
  }
  if (value is List) return value.map(_ordered).toList();
  return value;
}

bool _same(Object? a, Object? b) =>
    jsonEncode(_ordered(a)) == jsonEncode(_ordered(b));

/// Immutable build input. Consent and external events belong to a later run.
List<String> nativeCompletedAuthDefinitionIssues(Object? fixture) {
  final value = _map(fixture), sample = _map(_map(fixture)['sample']);
  final issues = <String>[];
  void require(bool ok, String key) {
    if (!ok) issues.add(key);
  }

  require(value['schema'] == 1, 'fixture.schema');
  require(
    value.keys.every({'schema', 'sample', 'selection'}.contains),
    'definition.fields',
  );
  require(
    sample.keys.every({'name', 'nonce', 'sha256', 'bytes'}.contains),
    'definition.sampleFields',
  );
  final name = sample['name'], nonce = sample['nonce'];
  require(
    name is String &&
        RegExp(r'^QA_Completed_[A-Za-z0-9_-]{8,96}\.mp4$').hasMatch(name),
    'fixture.sample.name',
  );
  require(
    nonce is String &&
        RegExp(r'^[A-Za-z0-9_-]{12,96}$').hasMatch(nonce) &&
        name is String &&
        name.toLowerCase().contains(nonce.toLowerCase()),
    'fixture.sample.nonce',
  );
  require(_digest(sample['sha256']), 'fixture.sample.sha256');
  require(
    _count(sample['bytes'], 1) && (sample['bytes'] as int) <= 2 * 1024 * 1024,
    'fixture.sample.bytes',
  );
  require(!value.containsKey('witness'), 'definition.noFutureWitness');
  require(
    value['selection'] == 'explicit-presentLimited-video',
    'fixture.selection',
  );
  return issues;
}

List<String> nativeCompletedAuthFixtureIssues(Object? fixture) {
  final value = _map(fixture);
  final issues = nativeCompletedAuthDefinitionIssues(
    {...value}..remove('witness'),
  );
  final witness = _map(value['witness']);
  void require(bool ok, String key) {
    if (!ok) issues.add(key);
  }

  require({'user-files', 'mtp'}.contains(witness['method']), 'witness.method');
  for (final key in [
    'externalImport',
    'qaSlotReleased',
    'onlyControlledGrant',
    'approved',
  ]) {
    require(witness[key] == true, 'witness.$key');
  }
  require(witness['nativeOwnerObserved'] == false, 'witness.ownerNotObserved');
  require(
    value['selection'] == 'explicit-presentLimited-video',
    'fixture.selection',
  );
  return issues;
}

/// External witness, explicitly distinct from native ownership verification.
List<String> nativeCompletedAuthWitnessIssues(
  Object? input, {
  required Map<String, dynamic> definition,
  required String fixtureSha256,
  required String definitionsSha256,
  required String apkSha256,
}) {
  final value = _map(input);
  final issues = nativeCompletedAuthDefinitionIssues(definition);
  issues.addAll(
    nativeCompletedAuthFixtureIssues({
      ...definition,
      'witness': value['witness'],
    }),
  );
  if (value['schema'] != 1) issues.add('witness.schema');
  for (final pair in {
    'fixtureSha256': fixtureSha256,
    'definitionsSha256': definitionsSha256,
    'apkSha256': apkSha256,
  }.entries) {
    if (!_digest(pair.value) || value[pair.key] != pair.value) {
      issues.add('witness.${pair.key}');
    }
  }
  return issues;
}

List<String> nativeCompletedAuthAcceptanceIssues(
  Object? report, {
  required Map<String, dynamic> fixture,
  required Map<String, dynamic> identity,
  required String fixtureSha256,
}) {
  final issues = nativeCompletedAuthFixtureIssues(fixture);
  void require(bool ok, String key) {
    if (!ok) issues.add(key);
  }

  final data = _map(report);
  require(data['suite'] == nativeCompletedAuthSuite, 'suite');
  require(data['status'] == 'passed', 'status');
  require(
    data['unavailable'] is List && (data['unavailable'] as List).isEmpty,
    'unavailable',
  );
  final actual = _map(data['identity']);
  require(
    identity['pluginId'] == 'device' && identity['version'] == '1.0.14',
    'expectedIdentity',
  );
  require(
    identity['publisherFingerprint'] == nativeCompletedAuthPublisher,
    'expectedPublisher',
  );
  for (final key in [
    'pluginId',
    'version',
    'wgpSha256',
    'sourceSha256',
    'publisherFingerprint',
  ]) {
    require(actual[key] == identity[key], 'identity.$key');
  }
  for (final key in ['wgpSha256', 'sourceSha256', 'publisherFingerprint']) {
    require(_digest(identity[key]), 'expectedIdentity.$key');
  }
  require(actual['installed'] == true, 'identity.installed');
  require(actual['activeMatches'] == true, 'identity.activeMatches');
  final sample = _map(fixture['sample']), observed = _map(data['fixture']);
  require(
    _digest(fixtureSha256) && observed['definitionSha256'] == fixtureSha256,
    'fixture.definition',
  );
  require(observed['sampleSha256'] == sample['sha256'], 'fixture.sampleHash');
  require(observed['sampleBytes'] == sample['bytes'], 'fixture.sampleBytes');
  require(observed['sampleBytesMatched'] == true, 'fixture.bytesMatched');
  require(observed['externalImportWitness'] == true, 'fixture.importWitness');
  require(observed['nativeOwnerObserved'] == false, 'fixture.ownerNotObserved');
  final permission = _map(data['permission']);
  require(permission['visualType'] == 3, 'permission.visualType');
  require(permission['videoType'] == 2, 'permission.videoType');
  require(permission['visual'] == 'limited', 'permission.visual');
  require(permission['video'] == 'limited', 'permission.video');
  require(
    {
      'denied',
      'restricted',
      'limited',
      'notDetermined',
    }.contains(permission['image']),
    'permission.image',
  );
  final native = _map(data['native']);
  require(_count(native['permissionReplies'], 3), 'native.permissionReplies');
  require(_count(native['videoAlbumReplies'], 3), 'native.videoAlbumReplies');
  require(native['rawVideoAssets'] == 1, 'native.rawVideoAssets');
  require(_count(native['rawVideoAlbums'], 1), 'native.rawVideoAlbums');
  require(native['filteredCollections'] == 0, 'native.filteredCollections');
  for (final key in [
    'sampleVisible',
    'onlySampleVisible',
    'repliesUnmodified',
  ]) {
    require(native[key] == true, 'native.$key');
  }
  final cache = _map(data['cache']);
  for (final key in [
    'sameKeyWarm',
    'warmFilteredEmpty',
    'oldSnapshotInvalidated',
    'nativeReadAfterCompleted',
  ]) {
    require(cache[key] == true, 'cache.$key');
  }
  require(cache['accountDelta'] == 1, 'cache.accountDelta');
  require(cache['otherAccountDelta'] == 0, 'cache.otherAccountDelta');
  final pending = _map(data['pending']);
  for (final key in [
    'nativeReplyBeforeHold',
    'oldRejected',
    'freshSnapshotPreserved',
    'allProducersSettled',
  ]) {
    require(pending[key] == true, 'pending.$key');
  }
  require(pending['accountDelta'] == 1, 'pending.accountDelta');
  require(pending['otherAccountDelta'] == 0, 'pending.otherAccountDelta');
  require(
    pending['claim'] == 'host-delivery-after-native-reply',
    'pending.claim',
  );
  final empty = _map(data['defaultEmpty']);
  require(empty['status'] == 'passed', 'defaultEmpty.status');
  require(empty['beforeNativeAssets'] == 0, 'defaultEmpty.actualZero');
  require(empty['afterNativeAssets'] == 1, 'defaultEmpty.afterAssets');
  require(empty['afterSampleVisible'] == true, 'defaultEmpty.visible');
  require(
    empty['selection'] == 'explicit-presentLimited-video',
    'defaultEmpty.separateSelection',
  );
  final cleanup = _map(data['cleanup']);
  require(cleanup['scope'] == 'qa-owned-temp-only', 'cleanup.scope');
  for (final key in [
    'producerSettled',
    'gateReleased',
    'observerDetached',
    'tempsRemoved',
    'originalErrorPreserved',
  ]) {
    require(cleanup[key] == true, 'cleanup.$key');
  }
  require(cleanup['foreignSampleDeleted'] == false, 'cleanup.foreignRetained');
  final captures = data['screenshots'];
  var valid = false;
  if (captures is List && captures.length == 1) {
    final capture = _map(captures.single),
        bytes = _map(captures.single)['bytes'];
    if (capture['screenshotName'] == 'device_completed_auth_safe' &&
        bytes is List &&
        bytes.length >= 24 &&
        bytes.length <= 16 * 1024 * 1024 &&
        bytes.every((b) => b is int && b >= 0 && b <= 255)) {
      final data = Uint8List.fromList(bytes.cast<int>());
      final header = ByteData.sublistView(data);
      final width = header.getUint32(16), height = header.getUint32(20);
      if (width > 0 &&
          height > 0 &&
          width <= 4096 &&
          height <= 4096 &&
          width * height <= 12 * 1024 * 1024) {
        try {
          final decoded = image.decodePng(data);
          valid =
              decoded != null &&
              decoded.width == width &&
              decoded.height == height;
        } on Object {
          // Malformed capture rejects evidence; never substitutes placeholder bytes.
        }
      }
    }
  }
  require(valid, 'safeCompletePng');
  return issues;
}

List<String> nativeCompletedAuthBindingIssues(
  Object? manifest, {
  required Map<String, dynamic> current,
}) {
  final data = _map(manifest), issues = <String>[];
  for (final key in [
    'source',
    'targetSha256',
    'driverSha256',
    'fixtureSha256',
    'apkSha256',
    'apkSignerSha256',
    'fullProofSha256',
  ]) {
    if (!_same(data[key], current[key]) ||
        (key == 'source' ? _map(data[key]).isEmpty : !_digest(data[key]))) {
      issues.add('binding.$key');
    }
  }
  for (final entry in {
    'kind': nativeCompletedAuthSuite,
    'target': nativeCompletedAuthTarget,
    'driver': nativeCompletedAuthDriver,
    'mode': 'profile',
    'package': 'io.wowgallery.wowgallery.qa',
  }.entries) {
    if (data[entry.key] != entry.value) issues.add('binding.${entry.key}');
  }
  return issues;
}

List<String> nativeCompletedAuthProtectionIssues(Object? protection) {
  final data = _map(protection), issues = <String>[];
  if (data['qaPackage'] != 'io.wowgallery.wowgallery.qa') {
    issues.add('protection.package');
  }
  if (data['resourceLease'] is! String ||
      (data['resourceLease'] as String).isEmpty) {
    issues.add('protection.lease');
  }
  if (data['unchanged'] != true ||
      _map(data['before']).isEmpty ||
      !_same(data['before'], data['after'])) {
    issues.add('protection.unchanged');
  }
  return issues;
}
