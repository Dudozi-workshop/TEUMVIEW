import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:teumview/calendar_widgets.dart';
import 'package:teumview/dashboard_content.dart';
import 'package:teumview/desk_cards.dart';
import 'package:teumview/focus_timer.dart';
import 'package:teumview/google_calendar_service.dart';
import 'package:teumview/layout.dart';
import 'package:teumview/music_card.dart';
import 'package:teumview/timer_cards.dart';
import 'package:teumview/weather.dart';

void main() {
  Widget host(Widget child, [Size size = const Size(360, 240)]) => MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: Center(child: SizedBox.fromSize(size: size, child: child)),
        ),
      );

  test('new design ids resolve and legacy ids stay compatible', () {
    final expected = {
      'clock': [
        'light',
        'bold',
        'dot',
        'flipAmber',
        'segment',
        'twelve',
        'orbit',
        'word'
      ],
      'weather': ['current', 'range', 'week', 'graph'],
      'calendar': ['month', 'week', 'day', 'dots', 'list'],
      'agenda': ['next', 'today', 'agenda', 'timeline'],
      'timer': ['ring', 'track', 'dots'],
      'quickTimer': ['chips', 'digits', 'ring', 'bar'],
      'stopwatch': ['laps', 'digits', 'ring'],
      'tasks': ['list', 'single', 'progress', 'count', 'dots'],
      'memo': ['note', 'line', 'big', 'quote'],
      'music': ['minimal', 'disc', 'bars'],
      'battery': ['bar', 'ring', 'percent', 'line'],
      'date': ['standard', 'big', 'line'],
      'dday': ['standard', 'big', 'line'],
    };
    for (final entry in expected.entries) {
      for (final id in entry.value) {
        expect(deskDesigns[entry.key], contains(id));
        expect(
          DeskStyle.read(entry.key, '{"design":"$id"}').design,
          id,
        );
      }
    }
    // Unknown stored values still fall back to the first design.
    expect(DeskStyle.read('clock', '{"design":"removed"}').design, 'light');
    expect(DeskStyle.read('music', null).design, 'minimal');
  });

  test('word clock wording covers period, hour and minute', () {
    expect(wordClockText(DateTime(2026, 12, 13, 0, 0)), '오전 열두 시 정각');
    expect(wordClockText(DateTime(2026, 12, 13, 13, 5)), '오후 한 시 오 분');
    expect(wordClockText(DateTime(2026, 12, 13, 23, 36)), '오후 열한 시 삼십육 분');
  });

  testWidgets('word clock, calendar dots/list and battery variants render',
      (tester) async {
    final now = DateTime(2026, 12, 13, 23, 36);
    DeskFace face(String kind, String design) => DeskFace(
          kind: kind,
          style: DeskStyle(design, deskDefaultSurface, 100),
          now: now,
          ink: Colors.white,
          battery: 82,
          charging: true,
        );

    await tester.pumpWidget(host(face('clock', 'word')));
    expect(find.text('오후 열한 시 삼십육 분'), findsOneWidget);

    await tester.pumpWidget(host(face('calendar', 'dots')));
    expect(find.textContaining('2026년 12월'), findsOneWidget);

    await tester.pumpWidget(host(face('calendar', 'list')));
    expect(find.text('오늘'), findsOneWidget);
    expect(find.text('내일'), findsOneWidget);

    await tester.pumpWidget(host(face('battery', 'percent')));
    expect(find.text('82%'), findsOneWidget);
    expect(find.text('충전 중'), findsOneWidget);

    await tester.pumpWidget(host(face('battery', 'line')));
    expect(find.text('82%'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('weather graph renders daily highs and lows', (tester) async {
    final now = DateTime(2026, 12, 13, 12);
    final weather = WeatherReading(3, 0, now, low: -2, high: 6, days: [
      ForecastDay(DateTime(2026, 12, 13), -2, 6, 0),
      ForecastDay(DateTime(2026, 12, 14), -1, 7, 2),
      ForecastDay(DateTime(2026, 12, 15), 0, 5, 61),
    ]);
    await tester.pumpWidget(host(DeskFace(
      kind: 'weather',
      style: const DeskStyle('graph', deskDefaultSurface, 100),
      now: now,
      ink: Colors.white,
      weather: weather,
    )));
    expect(find.byType(CustomPaint), findsWidgets);
    expect(find.text('6°/-2°'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('agenda timeline renders cached events', (tester) async {
    final now = DateTime.now();
    final events = [
      CalendarEvent(
          id: 'one',
          calendarId: 'test',
          title: '첫 일정',
          start: now.add(const Duration(hours: 1)),
          end: now.add(const Duration(hours: 2)),
          allDay: false),
      CalendarEvent(
          id: 'two',
          calendarId: 'test',
          title: '다음 일정',
          start: now.add(const Duration(hours: 3)),
          end: now.add(const Duration(hours: 4)),
          allDay: false),
    ];
    SharedPreferences.setMockInitialValues({
      CalendarService.cacheKey:
          jsonEncode([for (final e in events) e.toJson()]),
    });
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(host(
      AgendaPanel(prefs: prefs, editing: false, design: 'timeline'),
      const Size(360, 260),
    ));
    expect(find.text('일정 타임라인'), findsOneWidget);
    expect(find.text('첫 일정'), findsOneWidget);
    expect(find.text('다음 일정'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('timer dot, quick ring/bar and stopwatch ring render',
      (tester) async {
    final now = DateTime(2026, 12, 13, 12);
    await tester.pumpWidget(host(FocusFace(
      clock: const FocusClock('left:750'),
      now: now,
      design: 'dots',
      save: (_) {},
    )));
    expect(find.text('12:30'), findsOneWidget);

    for (final design in ['ring', 'bar']) {
      await tester.pumpWidget(host(QuickTimerFace(
        state: const QuickTimerState(left: 120, duration: 300),
        now: now,
        design: design,
        save: (_) async {},
      )));
      expect(find.text('2:00'), findsOneWidget);
    }

    await tester.pumpWidget(host(StopwatchFace(
      state: const StopwatchState(accumulated: 65000),
      design: 'ring',
      save: (_) async {},
    )));
    expect(find.text('1:05.00'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('task count/dots and memo big/quote render', (tester) async {
    SharedPreferences.setMockInitialValues({
      'content_t': '[{"text":"준비","done":true},{"text":"검수","done":false}]',
      'content_m': '오늘은 천천히',
    });
    final prefs = await SharedPreferences.getInstance();
    Widget content(String kind, String design) => DashboardContent(
          tile: Tile(kind == 'tasks' ? 't' : 'm', kind, 0, 0, 1, 1),
          prefs: prefs,
          now: DateTime(2026, 12, 13, 12),
          editing: false,
          deskStyle: DeskStyle(design, deskDefaultSurface, 100),
        );

    await tester.pumpWidget(host(content('tasks', 'count')));
    expect(find.text('남은 할 일'), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
    expect(find.text('검수'), findsOneWidget);

    await tester.pumpWidget(host(content('tasks', 'dots')));
    expect(find.text('준비'), findsOneWidget);
    expect(find.text('검수'), findsOneWidget);

    for (final design in ['big', 'quote']) {
      await tester.pumpWidget(host(content('memo', design)));
      expect(find.text('오늘은 천천히'), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('music disc and bars render their empty states', (tester) async {
    for (final design in ['minimal', 'disc', 'bars']) {
      await tester.pumpWidget(host(MusicCard(active: false, design: design)));
      expect(find.text('음악'), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
  });
}
