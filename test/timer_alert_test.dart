import 'package:flutter_test/flutter_test.dart';
import 'package:teumview/timer_alert.dart';

void main() {
  test('finish watcher fires once on running to finished transition', () {
    final watcher = TimerFinishWatcher();
    final start = DateTime(2026, 12, 12, 12);
    final end = start.add(const Duration(minutes: 5)).millisecondsSinceEpoch;
    expect(watcher.check(end, start), isFalse);
    expect(
        watcher.check(end, start.add(const Duration(minutes: 4))), isFalse);
    expect(
        watcher.check(end, start.add(const Duration(minutes: 5))), isTrue);
    expect(
        watcher.check(end, start.add(const Duration(minutes: 6))), isFalse);
  });

  test('finish watcher stays silent for an already finished timer', () {
    final watcher = TimerFinishWatcher();
    final now = DateTime(2026, 12, 12, 12);
    final end = now.subtract(const Duration(minutes: 1)).millisecondsSinceEpoch;
    expect(watcher.check(end, now), isFalse);
    expect(watcher.check(0, now), isFalse);
  });
}
