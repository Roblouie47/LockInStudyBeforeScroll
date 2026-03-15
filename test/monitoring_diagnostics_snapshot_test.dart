import 'package:flutter_test/flutter_test.dart';

import 'package:lockin_study_before_scroll/core/models/models.dart';

void main() {
  test('monitoring diagnostics snapshot map parses with valid baseline fields', () {
    final model = MonitoringDiagnosticsModel.fromMap({
      'loop_count': 42,
      'avg_poll_delay_ms': 750.0,
      'lock_triggers': 3,
      'used_heap_mb': 64.5,
      'process_pss_mb': 88.2,
      'battery_percent': 73,
      'monitor_profile': 'balanced',
      'last_trigger_at': DateTime.now().toIso8601String(),
    });

    expect(model.loopCount, greaterThanOrEqualTo(0));
    expect(model.averagePollDelayMs, greaterThan(0));
    expect(model.monitorProfile, isNotEmpty);
    expect(model.batteryPercent, inInclusiveRange(-1, 100));
  });
}
