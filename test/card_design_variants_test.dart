import 'dart:convert';
import 'dart:io';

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
import 'package:teumview/phone_cards.dart';
import 'package:teumview/photo_frame.dart';
import 'package:teumview/timer_cards.dart';
import 'package:teumview/weather.dart';
import 'package:teumview/world_clock.dart';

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
      'worldClock': ['city', 'seoul', 'arc'],
      'photo': ['full', 'mat', 'caption'],
      'favorite': ['icon', 'name', 'dot'],
      'contact': ['name', 'initial', 'line'],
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
    // The four newly covered kinds keep their confirmed face as default
    // and round-trip a chosen design through storage encoding.
    expect(DeskStyle.read('worldClock', null).design, 'city');
    expect(DeskStyle.read('photo', null).design, 'full');
    expect(DeskStyle.read('favorite', null).design, 'icon');
    expect(DeskStyle.read('contact', null).design, 'name');
    for (final kind in ['worldClock', 'photo', 'favorite', 'contact']) {
      for (final id in deskDesigns[kind]!.keys) {
        final style = DeskStyle(id, deskDefaultSurface, 100);
        expect(DeskStyle.read(kind, style.encode()).design, id);
      }
    }
    // Every widget kind now offers at least one design choice.
    for (final kind in widgetKinds) {
      expect(deskDesigns[kind], isNotNull, reason: kind);
    }
  });

  test('seoul diff wording covers sign, minutes and same time', () {
    expect(seoulDiffText(const Duration(hours: 7)), '서울보다 +7시간');
    expect(seoulDiffText(const Duration(hours: -3, minutes: -30)),
        '서울보다 −3시간 30분');
    expect(seoulDiffText(const Duration(minutes: 30)), '서울보다 +30분');
    expect(seoulDiffText(Duration.zero), '서울과 같은 시간');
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
    expect(find.text('6 °/-2 °'), findsOneWidget);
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
    expect(find.text('일정 · 타임라인'), findsOneWidget);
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

  testWidgets('world clock city, seoul comparison and arc render',
      (tester) async {
    final now = DateTime.utc(2026, 12, 14, 9, 9);
    Widget clock(String design) => host(WorldClock(
          raw: 'Europe/London',
          now: now,
          design: design,
          save: (_) async {},
          editing: false,
        ));

    await tester.pumpWidget(clock('city'));
    expect(find.text('런던'), findsOneWidget);
    expect(find.textContaining('GMT'), findsOneWidget);

    await tester.pumpWidget(clock('seoul'));
    expect(find.text('서울보다 −9시간'), findsOneWidget);

    await tester.pumpWidget(clock('arc'));
    expect(find.text('0시'), findsOneWidget);
    expect(find.text('12시'), findsOneWidget);
    expect(find.byType(CustomPaint), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('photo full, mat and caption render without metadata',
      (tester) async {
    // 1x1 transparent PNG written to a temp file; the caption must come
    // from the date and album position only.
    final dir = Directory.systemTemp.createTempSync('teumview_photo_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final png = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8Xw8AAwMCAO+ip1sAAAAASUVORK5CYII=');
    final one = File('${dir.path}/one.png')..writeAsBytesSync(png);
    final two = File('${dir.path}/two.png')..writeAsBytesSync(png);
    final raw = FrameAlbum.encode([one.path, two.path]);
    Widget frame(String design) => host(PhotoFrame(
          raw: raw,
          now: DateTime(2026, 12, 14, 18, 9),
          design: design,
          save: (_) async {},
          editing: false,
        ));

    await tester.pumpWidget(frame('full'));
    await tester.pump();
    expect(find.text('2장'), findsOneWidget);

    await tester.pumpWidget(frame('mat'));
    await tester.pump();
    expect(find.text('2장'), findsNothing);

    await tester.pumpWidget(frame('caption'));
    await tester.pump();
    expect(find.textContaining('12월 14일 · '), findsOneWidget);
    expect(find.textContaining('/ 2'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('favorite icon, name and dot render the app name',
      (tester) async {
    final bus = TestWidgetsFlutterBinding.ensureInitialized()
        .defaultBinaryMessenger;
    bus.setMockMethodCallHandler(phoneChannel, (call) async => null);
    addTearDown(() => bus.setMockMethodCallHandler(phoneChannel, null));
    for (final design in ['icon', 'name', 'dot']) {
      await tester.pumpWidget(host(ShortcutCard(
        contact: false,
        raw: '{"app":"test.music","label":"음악 앱"}',
        design: design,
        save: (_) async {},
        editing: false,
      )));
      await tester.pump();
      expect(find.text('음악 앱'), findsOneWidget, reason: design);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('contact faces show the name and never the number',
      (tester) async {
    const number = '010-0000-1234';
    for (final design in ['name', 'initial', 'line']) {
      await tester.pumpWidget(host(ShortcutCard(
        contact: true,
        raw: '{"label":"김상현","number":"$number","action":"call"}',
        design: design,
        save: (_) async {},
        editing: false,
      )));
      expect(find.text('김상현'), findsOneWidget, reason: design);
      expect(find.textContaining(number), findsNothing, reason: design);
    }
    // No label stored: still no number fallback.
    await tester.pumpWidget(host(ShortcutCard(
      contact: true,
      raw: '{"number":"$number","action":"message"}',
      design: 'name',
      save: (_) async {},
      editing: false,
    )));
    expect(find.text('연락처 지정'), findsOneWidget);
    expect(find.textContaining(number), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
