import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../../scripts/android/isolated.dart' as isolated;
import '../../../scripts/android/qa_device.dart';
import '../../../scripts/android/run_qa_driver.dart'
    show operatorManagedQaNetwork;

void main() {
  const normal = 'io.wowgallery.wowgallery';
  const qa = '$normal.qa';

  test(
    'device requests require a known suite and an explicit serial',
    () async {
      await expectLater(
        isolated.main(['qa-run', 'smoke']),
        throwsArgumentError,
      );
      await expectLater(
        isolated.main(['qa-run', '../main.dart', 'device']),
        throwsArgumentError,
      );
      await expectLater(
        isolated.main(['qa-build', 'release']),
        throwsArgumentError,
      );
    },
  );

  test('test gateway refuses production and undeclared identities', () {
    for (final id in [normal, '$qa.other', '$normal.unknown']) {
      expect(
        () => GuardedQaAdb(
          package: id,
          execute: (_) async => ProcessResult(0, 0, '', ''),
        ),
        throwsArgumentError,
      );
    }
  });

  test('dangerous commands never reach the device backend', () async {
    final calls = <List<String>>[];
    final gate = GuardedQaAdb(
      package: qa,
      execute: (args) async {
        calls.add(args);
        return ProcessResult(0, 0, '', '');
      },
    );
    final denied = <List<String>>[
      ['uninstall', normal],
      ['uninstall', qa],
      ['shell', 'pm', 'uninstall', normal],
      ['shell', 'pm', 'clear', normal],
      ['shell', 'cmd', 'package', 'clear', normal],
      ['shell', 'am', 'force-stop', normal],
      ['shell', 'dumpsys', 'meminfo', normal],
      ['shell', 'run-as', normal, 'rm', '-rf', 'files'],
      ['exec-in', 'run-as', normal, 'tar', '-xf', '-'],
      ['exec-out', 'sh', '-c', 'pm clear $normal'],
      ['shell', 'sh', '-c', 'pm clear $normal'],
      ['shell', 'am force-stop $qa; pm clear $normal'],
      ['install', '-r', 'unverified.apk'],
      ['-s', 'other', 'shell', 'pm', 'clear', normal],
      ['forward', '--remove-all'],
      ['shell', 'am', 'start', '-n', '$normal/.MainActivity'],
      ['shell', 'reboot'],
    ];
    for (final args in denied) {
      await expectLater(gate.run(args), throwsStateError, reason: '$args');
    }
    expect(calls, isEmpty);
  });

  test('read-only production checks and exact QA stop are allowed', () async {
    final calls = <List<String>>[];
    final gate = GuardedQaAdb(
      package: qa,
      execute: (args) async {
        calls.add(args);
        return ProcessResult(0, 0, '', '');
      },
    );
    await gate.run(['shell', 'pm', 'path', normal]);
    await gate.run(['shell', 'dumpsys', 'package', normal]);
    await gate.run(['shell', 'am', 'force-stop', qa]);
    await gate.memorySnapshot();
    expect(calls, hasLength(4));
    expect(calls.last, ['shell', 'dumpsys', 'meminfo', qa]);
  });

  test(
    'exit diagnostics are read-only and limited to the selected QA package',
    () async {
      final calls = <List<String>>[];
      final gate = GuardedQaAdb(
        package: qa,
        execute: (args) async {
          calls.add(args);
          return ProcessResult(0, 0, '', '');
        },
      );
      await gate.run(['shell', 'dumpsys', 'activity', 'exit-info', qa]);
      for (final id in [normal, '$normal.benchmark', '$qa.other']) {
        await expectLater(
          gate.run(['shell', 'dumpsys', 'activity', 'exit-info', id]),
          throwsStateError,
        );
      }
      expect(calls, [
        ['shell', 'dumpsys', 'activity', 'exit-info', qa],
      ]);
    },
  );

  test('manifest identity must match the selected isolated package exactly', () {
    expect(
      () => QaApkIdentity.parse(
        "package: name='$normal'\nlaunchable-activity: name='$normal.MainActivity'",
        qa,
      ),
      throwsStateError,
    );
    expect(
      () => QaApkIdentity.parse(
        "package: name='$qa.other'\nlaunchable-activity: name='$normal.MainActivity'",
        qa,
      ),
      throwsStateError,
    );
    expect(
      () => QaApkIdentity.parse("package: name='$qa'", qa),
      throwsStateError,
    );
    expect(
      QaApkIdentity.parse(
        "package: name='$qa'\nlaunchable-activity: name='$normal.MainActivity'",
        qa,
      ).component,
      '$qa/$normal.MainActivity',
    );
  });

  test('activity lifetime diagnostics allow only the exact read', () async {
    final calls = <List<String>>[];
    final gate = GuardedQaAdb(
      package: qa,
      execute: (args) async {
        calls.add(args);
        return ProcessResult(0, 0, '0', '');
      },
    );
    const query = [
      'shell',
      'settings',
      'get',
      'global',
      'always_finish_activities',
    ];
    await gate.run(query);
    for (final denied in [
      ['shell', 'settings', 'put', 'global', 'always_finish_activities', '0'],
      ['shell', 'settings', 'delete', 'global', 'always_finish_activities'],
      ['shell', 'settings', 'get', 'secure', 'always_finish_activities'],
      ['shell', 'settings', 'get', 'global', 'other_setting'],
      [...query, ';'],
    ]) {
      await expectLater(gate.run(denied), throwsStateError);
    }
    expect(calls, [query]);
  });

  test('validated Wi-Fi diagnostics accept Windows ADB line endings', () {
    final network = QaNetworkSnapshot.parse(
      'Active default network: 101\r\nCurrent Networks:\r\n'
      '  NetworkAgentInfo{network{101} nc{[ Transports: WIFI Capabilities: INTERNET&VALIDATED&NOT_SUSPENDED ]}}\r\n',
    );
    expect(network.rejection(QaNetworkRequirement.wifiInternet), isNull);
    expect(network.observed, isTrue);
  });

  test(
    'network history and a non-default validated route cannot grant access',
    () {
      final network = QaNetworkSnapshot.parse('''Active default network: 101
Current Networks:
  NetworkAgentInfo{network{100} nc{[ Transports: CELLULAR Capabilities: INTERNET&VALIDATED&NOT_SUSPENDED ]}}
  NetworkAgentInfo{network{101} nc{[ Transports: WIFI Capabilities: INTERNET&NOT_SUSPENDED ]}}
Validation history:
  NetworkAgentInfo{network{101} nc{[ Transports: WIFI Capabilities: INTERNET&VALIDATED&NOT_SUSPENDED ]}}
''');
      expect(
        network.rejection(QaNetworkRequirement.internet),
        'internet_not_validated',
      );
    },
  );

  test(
    'captive, suspended and mobile routes enforce their declared prerequisites',
    () {
      for (final (transport, caps, expected) in [
        (
          'WIFI',
          'INTERNET&VALIDATED&CAPTIVE_PORTAL&NOT_SUSPENDED',
          'captive_portal',
        ),
        ('WIFI', 'INTERNET&VALIDATED', 'network_suspended'),
        ('CELLULAR', 'INTERNET&VALIDATED&NOT_SUSPENDED', 'wifi_not_verified'),
      ]) {
        final network = QaNetworkSnapshot.parse(
          'Active default network: 101\nCurrent Networks:\n'
          '  NetworkAgentInfo{network{101} nc{[ Transports: $transport Capabilities: $caps ]}}\n',
        );
        expect(network.rejection(QaNetworkRequirement.wifiInternet), expected);
        if (transport == 'CELLULAR') {
          expect(network.rejection(QaNetworkRequirement.internet), isNull);
        }
      }
    },
  );

  test('unsupported, oversized and ambiguous diagnostics fail closed', () {
    for (final dump in [
      'Permission Denial: cannot dump ConnectivityService',
      'Active default network: 101\nActive default network: 100\n',
      'Active default network: 101\nCurrent Networks:\n',
      List.filled(1024 * 1024 + 1, 'x').join(),
    ]) {
      final network = QaNetworkSnapshot.parse(dump);
      expect(network.observed, isFalse);
      expect(network.rejection(QaNetworkRequirement.internet), isNotNull);
      expect(network.rejection(QaNetworkRequirement.offline), isNull);
    }
  });

  test(
    'QA records operator-managed networking without a passing observation',
    () {
      expect(operatorManagedQaNetwork, {
        'policy': 'operatorManaged',
        'observed': false,
        'automaticNetworkChecks': false,
        'separateServicePreflight': false,
      });
      expect(operatorManagedQaNetwork.containsKey('passed'), isFalse);
      expect(operatorManagedQaNetwork.containsKey('VALIDATED'), isFalse);
    },
  );
  test(
    'unvalidated Wi-Fi permits only a declared service probe, not verified Internet',
    () {
      final network = QaNetworkSnapshot.parse(
        'Active default network: 101\nCurrent Networks:\n'
        '  NetworkAgentInfo{network{101} nc{[ Transports: WIFI Capabilities: INTERNET&NOT_SUSPENDED ]}}\n',
      );
      expect(
        network.rejection(QaNetworkRequirement.wifiInternet),
        'internet_not_validated',
      );
      expect(network.rejection(QaNetworkRequirement.wifiServiceProbe), isNull);
      final evidence = network.evidence(QaNetworkRequirement.wifiServiceProbe);
      expect(evidence['serviceProbeRequired'], isTrue);
      expect(evidence['VALIDATED'], isFalse);
      expect(evidence['serviceReachabilityVerified'], isFalse);
    },
  );

  test('network diagnostics permit only the exact bounded read', () async {
    final calls = <List<String>>[];
    final gate = GuardedQaAdb(
      package: qa,
      execute: (args) async {
        calls.add(args);
        return ProcessResult(0, 0, 'Active default network: none\n', '');
      },
    );
    final network = await gate.networkSnapshot();
    expect(network.observed, isTrue);
    for (final denied in [
      ['shell', 'dumpsys', 'connectivity', 'reset'],
      ['shell', 'dumpsys', '-t', '5', 'connectivity', '--extra'],
      ['shell', 'cmd', 'wifi', 'set-wifi-enabled', 'enabled'],
      ['shell', 'settings', 'put', 'global', 'http_proxy', ':0'],
    ]) {
      await expectLater(gate.run(denied), throwsStateError);
    }
    expect(calls, [
      ['shell', 'dumpsys', '-t', '5', 'connectivity'],
    ]);
  });

  test('ambiguous capability fields cannot establish Internet readiness', () {
    for (final fields in [
      'Transports: WIFI Transports: CELLULAR Capabilities: INTERNET&VALIDATED&NOT_SUSPENDED',
      'Transports: WIFI Capabilities: INTERNET&VALIDATED&NOT_SUSPENDED Capabilities: INTERNET',
    ]) {
      final ambiguous = QaNetworkSnapshot.parse(
        'Active default network: 101\nCurrent Networks:\n'
        '  NetworkAgentInfo{network{101} nc{[ $fields ]}}\n',
      );
      expect(
        ambiguous.rejection(QaNetworkRequirement.wifiServiceProbe),
        isNotNull,
      );
    }
    final network = QaNetworkSnapshot.parse(
      'Active default network: 101\nCurrent Networks:\n'
      '  NetworkAgentInfo{network{101} nc{[ Transports: WIFI Capabilities: INTERNET&VALIDATED&NOT_SUSPENDED ]} nc{[ Transports: WIFI Capabilities: INTERNET ]}}\n',
    );
    expect(network.rejection(QaNetworkRequirement.wifiInternet), isNotNull);
  });

  test('network evidence cannot mutate the recorded transport prerequisite', () {
    final network = QaNetworkSnapshot.parse(
      'Active default network: 101\nCurrent Networks:\n'
      '  NetworkAgentInfo{network{101} nc{[ Transports: CELLULAR Capabilities: INTERNET&VALIDATED&NOT_SUSPENDED ]}}\n',
    );
    final evidence = network.evidence(QaNetworkRequirement.wifiInternet);
    expect(
      () => (evidence['transports'] as List).add('WIFI'),
      throwsUnsupportedError,
    );
    expect(
      network.rejection(QaNetworkRequirement.wifiInternet),
      'wifi_not_verified',
    );
  });

  Future<({int? code, Object? error, List<List<String>> calls})> exercise({
    String manifestPackage = qa,
    bool installationFails = false,
    bool changeSnapshot = false,
    String? expectedSha256,
    bool changeProduction = false,
    bool vmAvailable = true,
    int driverCode = 0,
    bool driverThrows = false,
  }) async {
    final temp = await Directory.systemTemp.createTemp('qa-test-');
    final apk = await File(
      '${temp.path}/test.apk',
    ).writeAsString('reviewed bytes');
    final calls = <List<String>>[];
    var checks = 0;
    final gate = GuardedQaAdb(
      package: qa,
      execute: (args) async {
        calls.add(args);
        if (args.contains('connectivity')) {
          throw StateError('Automatic network inspection is not permitted');
        }
        String output = '';
        int code = 0;
        switch (args.take(2).join(' ')) {
          case 'get-state':
            output = 'device';
          case 'shell pm':
            output =
                'package:/data/app/~~Ab_c-==/io.wowgallery.wowgallery-QA_==/base.apk';
          case 'shell sha256sum':
            output =
                '${List.filled(64, 'a').join()} /data/app/~~Ab_c-==/io.wowgallery.wowgallery-QA_==/base.apk';
          case 'shell dumpsys':
            checks++;
            output =
                'firstInstallTime=original\nlastUpdateTime=${changeProduction && checks > 1 ? 'changed' : 'original'}\nversionName=0.1\nversionCode=1';
          case 'install -r':
            if (installationFails) code = 1;
          case 'shell pidof':
            output = '123';
          case 'logcat -d':
            if (vmAvailable) {
              output =
                  'I/flutter(123): The Dart VM service is listening on http://127.0.0.1:12345/qa-token=/';
            }
          case 'forward tcp:0':
            output = '54321';
        }
        return ProcessResult(0, code, output, '');
      },
    );
    int? result;
    Object? error;
    try {
      result = await runQaDriver(
        apk: apk,
        expectedSha256: expectedSha256,
        package: qa,
        aapt: 'fake-aapt',
        device: gate,
        command: (_, args) async {
          if (changeSnapshot) await File(args.last).writeAsString('replaced');
          return ProcessResult(
            0,
            0,
            "package: name='$manifestPackage'\nlaunchable-activity: name='$normal.MainActivity'",
            '',
          );
        },
        connectionTimeout: vmAvailable
            ? const Duration(seconds: 1)
            : Duration.zero,
        driver: (uri) async {
          expect(uri.toString(), 'http://127.0.0.1:54321/qa-token=/');
          if (driverThrows) throw StateError('interrupted driver');
          return driverCode;
        },
      );
    } catch (e) {
      error = e;
    } finally {
      await temp.delete(recursive: true);
    }
    return (code: result, error: error, calls: calls);
  }

  test('production APK is refused before any device command', () async {
    final result = await exercise(manifestPackage: normal);
    expect(result.error, isStateError);
    expect(result.calls, isEmpty);
  });

  test(
    'operator-managed QA does not inspect or gate device networking',
    () async {
      final result = await exercise();
      expect(result.error, isNull);
      expect(result.code, 0);
      expect(
        result.calls.any((args) => args.contains('connectivity')),
        isFalse,
      );
      expect(
        result.calls.where((args) => args.first == 'install'),
        hasLength(1),
      );
      expect(result.calls.any((args) => args.contains('start')), isTrue);
    },
  );

  test('a stale build proof rejects the APK before any device call', () async {
    final result = await exercise(expectedSha256: '0' * 64);
    expect(result.error, isA<StateError>());
    expect(result.calls, isEmpty);
  });

  test(
    'changed APK or failed install cannot trigger uninstall or retry',
    () async {
      for (final changed in [false, true]) {
        final result = await exercise(
          changeSnapshot: changed,
          installationFails: !changed,
        );
        expect(result.error, isStateError);
        expect(
          result.calls.where((args) => args.first == 'install'),
          hasLength(changed ? 0 : 1),
        );
        expect(
          result.calls.any(
            (args) => args.contains('uninstall') || args.contains('clear'),
          ),
          isFalse,
        );
      }
    },
  );

  test(
    'success and failed driver preserve production and clean only owned resources',
    () async {
      for (final code in [0, 7]) {
        final result = await exercise(driverCode: code);
        expect(result.error, isNull);
        expect(result.code, code);
        expect(
          result.calls,
          contains(equals(['forward', '--remove', 'tcp:54321'])),
        );
        expect(
          result.calls
              .where((args) => args.contains('force-stop'))
              .every((args) => args.last == qa),
          isTrue,
        );
        expect(
          result.calls.any(
            (args) => args.contains('uninstall') || args.contains('clear'),
          ),
          isFalse,
        );
        expect(
          await File(
            result.calls.singleWhere((args) => args.first == 'install').last,
          ).exists(),
          isFalse,
        );
      }
    },
  );

  test(
    'driver interruption and missing VM do not fall back to unsafe launching',
    () async {
      for (final missing in [false, true]) {
        final result = await exercise(
          vmAvailable: !missing,
          driverThrows: !missing,
        );
        expect(result.error, isNotNull);
        expect(
          result.calls.where((args) => args.first == 'install'),
          hasLength(1),
        );
        expect(
          result.calls.any(
            (args) => args.contains('uninstall') || args.contains('clear'),
          ),
          isFalse,
        );
        expect(
          result.calls.where(
            (args) =>
                args.length == 4 &&
                args[0] == 'shell' &&
                args[1] == 'dumpsys' &&
                args[2] == 'package' &&
                args[3] == normal,
          ),
          hasLength(2),
        );
      }
    },
  );

  test(
    'unexpected production change fails acceptance without trying to restore it',
    () async {
      final result = await exercise(changeProduction: true);
      expect(result.error, isStateError);
      expect('$result', contains('Production app changed'));
      expect(
        result.calls.where((args) => args.first == 'install'),
        hasLength(1),
      );
    },
  );
}
