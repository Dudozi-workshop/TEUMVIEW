import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teumview/dashboard_content.dart';
import 'package:teumview/layout.dart';
import 'package:teumview/timer_cards.dart';

void main() {
  test('card library has the 27 confirmed kinds plus legacy date', () {
    const confirmed = [
      'clock', 'worldClock', 'weather', 'battery', 'calendar', 'agenda',
      'tasks', 'memo', 'dday', 'timer', 'quickTimer', 'stopwatch', 'photo',
      'music', 'contact', 'notifications', 'favorite',
      'alarm', 'sun', 'steps', 'focusStats', 'quote',
      'moon', 'air', 'countdown', 'breathing', 'ambientSound',
    ];
    expect(confirmed.length, 27);
    for (final kind in confirmed) {
      expect(widgetKinds, contains(kind), reason: kind);
      expect(widgetLabels[kind], isNotNull, reason: kind);
    }
    // Legacy stored boards may still carry a date tile.
    expect(widgetKinds, contains('date'));
  });

  test('quick timer defaults to 3/5/10 and survives encode round trip', () {
    final now = DateTime(2026, 12, 12, 12);
    final state = const QuickTimerState().start(5, now);
    expect(state.presets, [3, 5, 10]);
    final restored = QuickTimerState.parse(state.encode());
    expect(restored.secondsLeft(now.add(const Duration(minutes: 2))), 180);
    expect(restored.runningAt(now.add(const Duration(minutes: 2))), isTrue);
  });

  test('quick timer pause and resume keep remaining time', () {
    final now = DateTime(2026, 12, 12, 12);
    final paused = const QuickTimerState()
        .start(3, now)
        .toggle(now.add(const Duration(seconds: 60)));
    expect(paused.running, isFalse);
    expect(paused.secondsLeft(now.add(const Duration(hours: 1))), 120);
    final resumed = paused.toggle(now.add(const Duration(hours: 1)));
    expect(
        resumed.secondsLeft(now.add(const Duration(hours: 1, seconds: 30))),
        90);
  });

  test('quick timer presets are editable and clamped', () {
    final state = const QuickTimerState().withPresets([1, 15, 45, 90]);
    expect(state.presets, [1, 15, 45]);
    expect(QuickTimerState.parse('not json').presets, [3, 5, 10]);
    expect(QuickTimerState.parse('{"presets":[0,999]}').presets, [3, 5, 10]);
  });

  test('stopwatch accumulates across pause and records laps', () {
    final now = DateTime(2026, 12, 12, 12);
    var state = const StopwatchState().toggle(now);
    state = state.lap(now.add(const Duration(seconds: 10)));
    state = state.toggle(now.add(const Duration(seconds: 20)));
    expect(state.elapsedMs(now.add(const Duration(hours: 1))), 20000);
    expect(state.laps, [10000]);
    final restored = StopwatchState.parse(state.encode());
    expect(restored.elapsedMs(now), 20000);
    expect(restored.laps, [10000]);
    expect(restored.reset().elapsedMs(now), 0);
  });

  test('copied panels keep presets but not live timer state', () {
    final now = DateTime(2026, 12, 12, 12);
    final quick = const QuickTimerState()
        .withPresets([2, 4, 6])
        .start(4, now)
        .encode();
    final copied = QuickTimerState.parse(copiedTimerContent('quickTimer', quick)!);
    expect(copied.presets, [2, 4, 6]);
    expect(copied.active, isFalse);
    expect(copiedTimerContent('stopwatch', '{"start":1}'), isNull);
    expect(copiedTimerContent('timer', 'end:1'), isNull);
    expect(copiedTimerContent('memo', 'hello'), 'hello');
  });

  testWidgets('quick timer wide card shows three presets', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 360,
          height: 220,
          child: QuickTimerFace(
            state: const QuickTimerState(),
            now: DateTime(2026, 12, 12, 12),
            design: 'chips',
            save: (_) async {},
          ),
        ),
      ),
    ));
    expect(find.text('3분'), findsOneWidget);
    expect(find.text('5분'), findsOneWidget);
    expect(find.text('10분'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('quick timer small card shows one representative preset',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 150,
          height: 100,
          child: QuickTimerFace(
            state: const QuickTimerState(),
            now: DateTime(2026, 12, 12, 12),
            design: 'chips',
            save: (_) async {},
          ),
        ),
      ),
    ));
    expect(find.text('3분'), findsOneWidget);
    expect(find.text('10분'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('stopwatch face renders time and controls', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 360,
          height: 240,
          child: StopwatchFace(
            state: const StopwatchState(accumulated: 12340, laps: [5000]),
            design: 'laps',
            save: (_) async {},
          ),
        ),
      ),
    ));
    expect(find.text('0:12.34'), findsOneWidget);
    expect(find.text('랩 1'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
