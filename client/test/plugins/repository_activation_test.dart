import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';
import 'package:wowgallery/plugins/plugin_repositories.dart';

void main() {
  const url = 'https://example.org/index.json';
  const id = 'example';
  for (final change in [
    'permanent removal',
    'confirmation',
    'validation',
    'uninstall',
    'competing install',
    'second manager',
    'same version archives',
    'external snapshot',
    'unrelated update',
  ]) {
    test('repository activation after $change', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final root = await Directory.systemTemp.createTemp('plugin-activation-');
      final http = Dio();
      addTearDown(() async {
        http.close(force: true);
        await root.delete(recursive: true);
      });
      final started = Completer<void>();
      final release = Completer<void>();
      final packages = PluginPackages(
        root,
        prefs,
        validate: (p) async {
          if (p.manifest.id == id && !started.isCompleted) {
            started.complete();
            await release.future;
          }
        },
      );
      final signer = Ed25519();
      final pair = await signer.newKeyPair();
      final key = (await pair.extractPublicKey()).bytes;
      Future<SignedPluginPackage> build(
        String name,
        String version, [
        String source = 'ok',
      ]) async {
        final bytes = ZipEncoder().encode(
          Archive()
            ..addFile(
              ArchiveFile.string(
                'manifest.json',
                jsonEncode({
                  'id': name,
                  'name': 'Plugin',
                  'version': version,
                  'sdkMajor': 1,
                  'publisher': 'test',
                  'permissions': [],
                  'domains': [],
                }),
              ),
            )
            ..addFile(ArchiveFile.string('main.dart', source)),
        );
        return SignedPluginPackage(
          bytes,
          (await signer.sign(bytes, keyPair: pair)).bytes,
          key,
        );
      }

      final signed = await build(id, '1.0.0');
      if (change == 'permanent removal') {
        final manager = PluginPackages(root, prefs, validate: (_) async {});
        await manager.trust('test', key);
        await manager.install(signed);
        final latest = await build(id, '1.1.0');
        await manager.install(latest);
        final old = manager.activationEpoch(id);
        await expectLater(
          manager.removePackage(
            id,
            epoch: old,
            instances: ['a'],
            stop: (_) async {
              expect(await manager.active(id), isNull);
              throw StateError('interrupted');
            },
          ),
          throwsStateError,
        );
        final restarted = PluginPackages(root, prefs, validate: (_) async {});
        expect(restarted.isRemoving(id), isTrue);
        expect(await restarted.inspect(id), isNull);
        await expectLater(restarted.setEnabled(id, true), throwsStateError);
        await expectLater(restarted.rollback(id), throwsStateError);
        await expectLater(restarted.install(latest), throwsStateError);
        await expectLater(
          restarted.removePackage(
            id,
            epoch: old,
            instances: ['a'],
            stop: (_) async {},
          ),
          throwsStateError,
        );
        await restarted.removePackage(
          id,
          epoch: restarted.activationEpoch(id),
          instances: ['a'],
          stop: (ids) async {
            expect(ids, ['a']);
          },
        );
        expect(restarted.pluginIds, isNot(contains(id)));
        expect(restarted.isEnabled(id), isFalse);
        expect(restarted.hasInstalled(id), isFalse);
        expect(await Directory('${root.path}/$id').exists(), isFalse);
        await expectLater(
          restarted.install(
            signed,
            fromRepository: true,
            allowNewPermissions: true,
          ),
          throwsFormatException,
        );
        final changed = await build(id, '1.1.0', 'different');
        await expectLater(
          restarted.install(
            changed,
            fromRepository: true,
            allowNewPermissions: true,
          ),
          throwsFormatException,
        );
        await expectLater(
          restarted.install(latest, fromRepository: true),
          throwsA(isA<PluginPermissionRequired>()),
        );
        await restarted.install(
          latest,
          fromRepository: true,
          allowNewPermissions: true,
        );
        expect(restarted.hasInstalled(id), isTrue);
        expect(restarted.isEnabled(id), isFalse);
        expect(restarted.hasPublisherRecovery(id), isFalse);
        expect(restarted.needsRestore(id), isTrue);
        await expectLater(restarted.setEnabled(id, true), throwsStateError);
        final restoreEpoch = restarted.activationEpoch(id);
        await expectLater(
          restarted.setEnabled(id, true, restoreEpoch: restoreEpoch - 1),
          throwsStateError,
        );
        await expectLater(
          restarted.setEnabled(
            id,
            true,
            restoreEpoch: restoreEpoch,
            checkSources: () => throw StateError('changed'),
          ),
          throwsStateError,
        );
        expect(restarted.isEnabled(id), isFalse);
        await restarted.setEnabled(id, true, restoreEpoch: restoreEpoch);
        expect(restarted.needsRestore(id), isFalse);
        expect((await restarted.active(id))!.manifest.version, '1.1.0');
        await expectLater(
          restarted.removePackage(
            'smb',
            epoch: 0,
            instances: [],
            stop: (_) async {},
          ),
          throwsStateError,
        );
        return;
      }
      final item = <String, dynamic>{
        'id': id,
        'version': '1.0.0',
        'url': 'packages/example.wgp',
        'sha256': sha256.convert(signed.bytes).toString(),
        'signature': base64Encode(signed.signature),
      };
      final index = PluginRepositoryIndex('test', key, [item]);
      var calls = 0;
      http.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            calls++;
            handler.resolve(
              Response<ResponseBody>(
                requestOptions: request,
                statusCode: 200,
                data: ResponseBody.fromBytes(signed.bytes, 200),
              ),
            );
          },
        ),
      );
      final repo = PluginRepositories(packages, http);
      await packages.trust(index.publisher, key);
      await repo.add(url, index);
      PluginPackages reopen() =>
          PluginPackages(root, prefs, validate: (_) async {});
      if (change == 'same version archives') {
        final installer = reopen();
        await installer.install(signed);
        final second = await build(id, '1.0.0', 'replacement');
        await installer.install(second);
        Map<String, dynamic> saved() =>
            jsonDecode(prefs.getString(PluginPackages.installedKey)!)[id];
        final old = saved();
        final displaced = old['packageSha256'];
        // The old host exchanged only paths and content digests.
        for (final (a, b) in [
          ('path', 'previous'),
          ('digest', 'previousDigest'),
        ]) {
          final original = old[a];
          old[a] = old[b];
          old[b] = original;
        }
        old.remove('previousVersion');
        old.remove('previousPackageSha256');
        expect(displaced, isNot(sha256.convert(signed.bytes).toString()));
        await prefs.setString(
          PluginPackages.installedKey,
          jsonEncode({id: old}),
        );
        final restarted = reopen();
        expect((await restarted.active(id))!.source, 'ok');
        await restarted.install(await build(id, '2.0.0'));
        expect(saved()['previousPackageSha256'], isNull);
        await restarted.rollback(id);
        expect((await restarted.active(id))!.source, 'ok');
        expect(saved()['packageSha256'], isNull);
        return;
      }
      if (change == 'external snapshot') {
        final manager = reopen();
        await manager.install(signed);
        final snapshot = jsonDecode(
          prefs.getString(PluginPackages.installedKey)!,
        );
        snapshot[id]['enabled'] = false;
        final epoch = manager.activationEpoch(id);
        await prefs.setString(
          PluginPackages.installedKey,
          jsonEncode(snapshot),
        );
        await expectLater(manager.uninstall(id), throwsStateError);
        expect(manager.activationEpoch(id), greaterThan(epoch));
        expect(manager.isEnabled(id), isFalse);
        await manager.setEnabled(id, true);
        expect(manager.isEnabled(id), isTrue);
        return;
      }
      if (change == 'second manager') {
        final other = reopen();
        expect(packages.hasInstalled(id), isFalse);
        final stale = repo.prepareInstall(url, index, item);
        final pending = stale(true);
        await started.future.timeout(const Duration(seconds: 5));
        final next = packages.activationChanges.first;
        await other.install(await build(id, '2.0.0'));
        release.complete();
        await expectLater(pending, throwsStateError);
        expect(packages.activationEpoch(id), other.activationEpoch(id));
        expect(
          await next.timeout(const Duration(seconds: 3)),
          other.activationRevision,
        );
        expect((await packages.active(id))!.manifest.version, '2.0.0');
        await packages.setEnabled(id, false);
        expect(other.isEnabled(id), isFalse);
        await other.setEnabled(id, true);
        expect(packages.isEnabled(id), isTrue);
        await packages.uninstall(id);
        expect(other.isEnabled(id), isFalse);
        expect(
          jsonDecode(
            prefs.getString(PluginPackages.installedKey)!,
          )[id]['removed'],
          isTrue,
        );
        return;
      }
      final attempt = repo.prepareInstall(url, index, item);
      if (change == 'confirmation') {
        await expectLater(
          attempt(false),
          throwsA(isA<PluginPermissionRequired>()),
        );
        await repo.remove(url);
        await repo.add(url, index);
        await expectLater(attempt(true), throwsStateError);
        expect(calls, 1);
        expect(packages.hasInstalled(id), isFalse);
        return;
      }
      final pending = attempt(true);
      await started.future.timeout(const Duration(seconds: 5));
      switch (change) {
        case 'validation':
          await PluginRepositories(packages, http).remove(url);
        case 'uninstall':
          await packages.uninstall(id);
        case 'competing install':
          await packages.install(await build(id, '2.0.0'));
        case 'unrelated update':
          await packages.install(await build('other', '1.0.0'));
      }
      release.complete();
      if (change == 'unrelated update') {
        await pending;
        expect(packages.hasInstalled('other'), isTrue);
        expect(packages.hasInstalled(id), isTrue);
      } else {
        await expectLater(pending, throwsStateError);
        if (change == 'competing install') {
          expect((await packages.active(id))!.manifest.version, '2.0.0');
        } else {
          expect(packages.hasInstalled(id), isFalse);
        }
      }
    });
  }
}
