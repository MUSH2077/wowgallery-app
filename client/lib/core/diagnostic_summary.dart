import 'host_diagnostics.dart';

class DiagnosticFilter {
  const DiagnosticFilter({this.instance, this.operation, this.outcome});
  final String? instance, operation;
  final DiagnosticOutcome? outcome;
  bool accepts(DiagnosticEvent event) =>
      (instance == null || instance == event.instance) &&
      (operation == null || operation == event.operation) &&
      (outcome == null || outcome == event.outcome);
}

class DiagnosticSummary {
  DiagnosticSummary(Iterable<DiagnosticEvent> events) {
    final values = events.toList();
    samples = values.length;
    cancelled = values
        .where(
          (e) =>
              e.outcome == DiagnosticOutcome.cancelled ||
              e.outcome == DiagnosticOutcome.accountChanged,
        )
        .length;
    failed = values
        .where(
          (e) =>
              e.outcome != DiagnosticOutcome.success &&
              e.outcome != DiagnosticOutcome.cancelled &&
              e.outcome != DiagnosticOutcome.accountChanged,
        )
        .length;
    cacheHits = values.where((e) => e.cacheHit).length;
    final elapsed = values.map((e) => e.elapsedMs).toList()..sort();
    int percentile(double p) => elapsed.isEmpty
        ? 0
        : elapsed[((elapsed.length * p).ceil() - 1).clamp(
            0,
            elapsed.length - 1,
          )];
    p50 = percentile(.5);
    p95 = percentile(.95);
  }
  late final int samples, cancelled, failed, cacheHits, p50, p95;
}
