import 'package:deepcloud_mobile/core/bootstrap/startup_performance_trace.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('records only fixed startup stages and elapsed milliseconds', () {
    final marks = <(StartupMetricStage, int)>[];
    final trace = StartupPerformanceTrace(
      onMark: (stage, elapsed) => marks.add((stage, elapsed)),
    );

    trace.start();
    trace.mark(StartupMetricStage.databaseReady);
    trace.mark(StartupMetricStage.firstFrame);

    expect(marks.map((mark) => mark.$1), [
      StartupMetricStage.databaseReady,
      StartupMetricStage.firstFrame,
    ]);
    expect(marks.every((mark) => mark.$2 >= 0), isTrue);
  });
}
