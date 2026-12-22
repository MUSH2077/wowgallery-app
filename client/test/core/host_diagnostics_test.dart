import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/core/host_diagnostics.dart';

void main() {
  test(
    'diagnostics are opt-in, bounded, sanitized and discard late account spans',
    () async {
      final log = HostDiagnostics(capacity: 2);
      expect(
        log.begin('private-instance', 'getWork', DiagnosticPhase.operation),
        isNull,
      );
      await log.setEnabled(true);
      final old = log.begin(
        'private-instance',
        'getWork',
        DiagnosticPhase.operation,
      );
      log.clearInstance('private-instance');
      log.end(old, DiagnosticOutcome.success);
      expect(log.events, isEmpty);
      for (var i = 0; i < 3; i++) {
        final span = log.begin(
          'private-instance',
          'https://secret.test/?token=private',
          DiagnosticPhase.media,
        );
        log.end(span, DiagnosticOutcome.network, cacheHit: i == 2);
      }
      expect(log.events, hasLength(2));
      final report = log.export();
      expect(report, isNot(contains('private-instance')));
      expect(report, isNot(contains('secret.test')));
      expect(report, isNot(contains('token')));
      expect(report, contains('network'));
      log.end(
        log.begin(
          'private-instance',
          'AlphanumericSecret123',
          DiagnosticPhase.operation,
        ),
        DiagnosticOutcome.unknown,
      );
      expect(log.export(), isNot(contains('AlphanumericSecret123')));
      log.end(
        log.begin('private-instance', 'browse', DiagnosticPhase.operation),
        DiagnosticOutcome.cancelled,
        errorCode: 'cancelled',
        cancellationReason: 'selectionChanged',
      );
      expect(log.export(), contains('selectionChanged'));
      log.end(
        log.begin('private-instance', 'browse', DiagnosticPhase.operation),
        DiagnosticOutcome.network,
        errorCode: 'secretCookieValue',
      );
      expect(log.export(), isNot(contains('secretCookieValue')));
      final pending = log.begin(
        'private-instance',
        'getWork',
        DiagnosticPhase.operation,
      );
      await log.setEnabled(false);
      log.end(pending, DiagnosticOutcome.success);
      expect(log.events, isEmpty);
      log.dispose();
    },
  );
  test('a failed preference commit does not turn collection on', () async {
    final log = HostDiagnostics(
      persist: (_) async => throw StateError('disk full'),
    );
    await expectLater(log.setEnabled(true), throwsStateError);
    expect(log.enabled, false);
    log.dispose();
  });
}
