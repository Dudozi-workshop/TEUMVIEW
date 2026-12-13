import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:teumview/ambient_cards.dart';
import 'package:teumview/dashboard_content.dart';
import 'package:teumview/desk_cards.dart';
import 'package:teumview/layout.dart';
import 'package:teumview/panel_stack.dart';

Widget host(Widget child, {Size size = const Size(420, 300)}) => MaterialApp(
      theme: ThemeData.dark(),
      home: Scaffold(
        body: Center(
            child:
                SizedBox(width: size.width, height: size.height, child: child)),
      ),
    );

void main() {
  test('moon phase is computed on-device and cycles monthly', () {
    final known = DateTime.utc(2000, 1, 6, 18, 14);
    expect(moonPhase(known).name, '삭');
    expect(moonPhase(known).illumination, lessThan(0.02));
    final full = known.add(const Duration(days: 15));
    expect(moonPhase(full).illumination, greaterThan(0.95));
    expect(daysToFullMoon(known), inInclusiveRange(14, 16));
    // A month later the phase repeats.
    final later = moonPhase(known.add(const Duration(days: 30)));
    expect(later.ageDays, lessThan(2));
  });

  test('air quality parses Open-Meteo shape and grades PM2.5', () {
    final reading = parseAirQuality({
      'current': {'pm2_5': 12.4, 'pm10': 28.0}
    }, DateTime(2026, 12, 13, 15))!;
    expect(reading.grade, '좋음');
    expect(
        parseAirQuality({
          'current': {'pm2_5': 40}
        }, DateTime(2026))
            ?.grade,
        '나쁨');
    expect(
        parseAirQuality({
          'current': {'pm2_5': 90}
        }, DateTime(2026))
            ?.grade,
        '매우 나쁨');
    expect(parseAirQuality({'current': {}}, DateTime(2026)), isNull);
    expect(parseAirQuality({}, DateTime(2026)), isNull);
  });

  test('countdown rolls yearly events and clamps Feb 29', () {
    final setting = CountdownSetting('생일', DateTime(2020, 2, 29),
        yearly: true);
    expect(setting.occurrence(DateTime(2026, 3, 1)), DateTime(2027, 2, 28));
    expect(setting.daysFrom(DateTime(2027, 2, 28)), 0);
    expect(countdownText(0), 'D-Day');
    expect(countdownText(30), 'D-30');
    expect(countdownText(-3), 'D+3');
    final restored = CountdownSetting.parse(setting.encode())!;
    expect(restored.title, '생일');
    expect(restored.yearly, isTrue);
    expect(CountdownSetting.parse('junk'), isNull);
    final once = CountdownSetting('행사', DateTime(2026, 12, 25));
    expect(once.daysFrom(DateTime(2026, 12, 13)), 12);
    expect(once.daysFrom(DateTime(2026, 12, 26)), -1);
  });

  testWidgets('moon and countdown cards render their values', (tester) async {
    await tester.pumpWidget(host(
        MoonCard(now: DateTime.utc(2000, 1, 21, 18), design: 'phase')));
    expect(find.text('보름달'), findsOneWidget);
    expect(find.textContaining('밝기'), findsOneWidget);

    await tester.pumpWidget(host(CountdownCard(
      raw: CountdownSetting('전시', DateTime(2026, 12, 25)).encode(),
      now: DateTime(2026, 12, 13),
      design: 'dday',
      save: (_) async {},
    )));
    expect(find.text('D-12'), findsOneWidget);
    expect(find.textContaining('2026년 12월 25일'), findsOneWidget);
  });

  testWidgets('air card reuses weather coordinates and fails honestly',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'panel_stacks_main':
          '{"v":1,"single":false,"first":[{"id":"w1","kind":"weather"}],'
              '"second":[{"id":"a1","kind":"air"}],"firstIndex":0,"secondIndex":0}',
      'content_w1': '37.57,126.98',
    });
    final prefs = await SharedPreferences.getInstance();
    // No loader injected in DashboardContent, so use the card directly
    // with the reused coordinates the dashboard would pass.
    await tester.pumpWidget(host(AirCard(
      coordinates: '37.57,126.98',
      design: 'grade',
      onSetLocation: () {},
      loader: (lat, lon) async {
        expect((lat, lon), (37.57, 126.98));
        return AirReading(
            pm25: 21, pm10: 44, fetchedAt: DateTime(2026, 12, 13, 15, 5));
      },
    )));
    await tester.pump();
    expect(find.text('보통'), findsOneWidget);
    expect(find.textContaining('초미세 21㎍/㎥'), findsOneWidget);
    expect(prefs.getString('content_w1'), '37.57,126.98');

    await tester.pumpWidget(host(AirCard(
      key: const ValueKey('air-fail'),
      coordinates: '37.57,126.98',
      design: 'grade',
      onSetLocation: () {},
      loader: (lat, lon) async => throw Exception('offline'),
    )));
    await tester.pump();
    expect(find.text('정보 없음'), findsOneWidget);
    expect(find.textContaining('불러오지 못했어요'), findsOneWidget);

    await tester.pumpWidget(host(const AirCard(
      key: ValueKey('air-none'),
      coordinates: null,
      design: 'grade',
      onSetLocation: null,
    )));
    expect(find.text('위치 없음'), findsOneWidget);
  });

  testWidgets('breathing card starts on tap and cycles 4-4-4',
      (tester) async {
    await tester.pumpWidget(host(const BreathingCard(design: 'count')));
    expect(find.text('4·4·4'), findsOneWidget);
    await tester.tap(find.byType(BreathingCard));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('들이쉬기'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    expect(find.text('멈추기'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    expect(find.text('내쉬기'), findsOneWidget);
    await tester.tap(find.byType(BreathingCard));
    await tester.pump();
    expect(find.text('눌러서 호흡 시작'), findsOneWidget);
  });

  testWidgets('ambient sound card toggles generated playback',
      (tester) async {
    final calls = <String?>[];
    await tester.pumpWidget(host(AmbientSoundCard(
      design: 'ocean',
      player: (mode) async {
        calls.add(mode);
        return mode != null;
      },
    )));
    expect(find.text('파도'), findsOneWidget);
    await tester.tap(find.byType(AmbientSoundCard));
    await tester.pump();
    expect(calls, ['ocean']);
    expect(find.textContaining('재생 중'), findsOneWidget);
    await tester.tap(find.byType(AmbientSoundCard));
    await tester.pump();
    expect(calls, ['ocean', null]);
  });

  testWidgets('new kinds render through the dashboard content switch',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'content_c1':
          CountdownSetting('전시', DateTime(2026, 12, 25)).encode(),
    });
    final prefs = await SharedPreferences.getInstance();
    for (final kind in ['moon', 'countdown', 'breathing', 'ambientSound']) {
      await tester.pumpWidget(host(DashboardContent(
        key: ValueKey(kind),
        tile: Tile(kind == 'countdown' ? 'c1' : 'x_$kind', kind, 0, 0, 4, 4),
        prefs: prefs,
        now: DateTime(2026, 12, 13, 15),
        editing: false,
      )));
      await tester.pump();
      expect(tester.takeException(), isNull, reason: kind);
    }
    expect(widgetLabels['moon'], '달 위상');
    expect(widgetKinds, containsAll(['moon', 'air', 'countdown', 'breathing', 'ambientSound']));
  });

  testWidgets('clock digits roll when the minute changes', (tester) async {
    Widget clock(DateTime now) => host(DeskFace(
          kind: 'clock',
          style: const DeskStyle('light', deskDefaultSurface, 100),
          now: now,
          ink: Colors.white,
        ));
    await tester.pumpWidget(clock(DateTime(2026, 12, 13, 15, 9)));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('rolling_4_9')), findsOneWidget);
    await tester.pumpWidget(clock(DateTime(2026, 12, 13, 15, 10)));
    // Mid-roll both the leaving and entering digit are present.
    await tester.pump(const Duration(milliseconds: 120));
    expect(find.byKey(const ValueKey('rolling_4_9')), findsOneWidget);
    expect(find.byKey(const ValueKey('rolling_4_0')), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('rolling_4_9')), findsNothing);
    expect(find.byKey(const ValueKey('rolling_4_0')), findsOneWidget);
  });

  testWidgets('panel cards fade while sliding between stack cards',
      (tester) async {
    const stacks = PanelStacks(first: [
      PanelCard('a', 'clock'),
      PanelCard('b', 'weather'),
    ], second: [
      PanelCard('c', 'calendar'),
    ]);
    await tester.pumpWidget(host(
      PanelStackView(
        stacks: stacks,
        cardBuilder: (card) => Center(child: Text(card.id)),
      ),
      size: const Size(800, 400),
    ));
    await tester.pumpAndSettle();
    final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey('panel_stack_0'))));
    await gesture.moveBy(const Offset(0, -120));
    await tester.pump();
    final opacities = tester
        .widgetList<Opacity>(find.byType(Opacity))
        .map((w) => w.opacity)
        .toList();
    expect(opacities.any((o) => o < 0.95), isTrue,
        reason: 'sliding cards should fade: $opacities');
    await gesture.up();
    await tester.pumpAndSettle();
  });
}
