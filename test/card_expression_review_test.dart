import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teumview/ambient_cards.dart';
import 'package:teumview/desk_cards.dart';
import 'package:teumview/layout.dart';
import 'package:teumview/new_cards.dart';

Widget host(Widget child, {Size size = const Size(420, 300)}) => MaterialApp(
      theme: ThemeData.dark(),
      home: Scaffold(
        body: Center(
            child:
                SizedBox(width: size.width, height: size.height, child: child)),
      ),
    );

void main() {
  test('every card kind offers at least three design expressions', () {
    for (final kind in widgetKinds) {
      expect(deskDesigns[kind]?.length ?? 0, greaterThanOrEqualTo(3),
          reason: '$kind has fewer than three expressions');
    }
  });

  testWidgets('third expressions render (new cards)', (tester) async {
    final now = DateTime(2026, 12, 13, 12);
    await tester.pumpWidget(host(AlarmCard(
      raw: const AlarmSetting(7, 0).encode(),
      now: now,
      design: 'line',
      save: null,
      systemAlarm: () async => null,
    )));
    await tester.pump();
    expect(find.text('07:00'), findsOneWidget);
    expect(find.textContaining('19시간 뒤'), findsOneWidget);

    await tester.pumpWidget(host(SunCard(
      coordinates: '37.57,126.98',
      now: now,
      design: 'arc',
      onSetLocation: null,
    )));
    expect(find.textContaining('일출'), findsOneWidget);
    expect(find.textContaining('일몰'), findsOneWidget);

    await tester.pumpWidget(host(StepsCard(
      raw: '{"goal":10000}',
      design: 'remain',
      save: null,
      baseline: () => {
        'date': FocusStats.dayKey(DateTime.now()),
        'base': 50000,
        'today': 0
      },
      saveBaseline: (_) async {},
      loader: () async => (StepsStatus.ok, 58240),
    )));
    await tester.pump();
    expect(find.text('1760'), findsOneWidget);

    var stats = const FocusStats().record(DateTime(2026, 12, 7, 10), 25, 1);
    stats = stats.record(now, 50, 2);
    await tester.pumpWidget(
        host(FocusStatsCard(stats: stats, now: now, design: 'bars')));
    expect(find.text('이번 주 집중'), findsOneWidget);
    expect(find.text('월'), findsOneWidget);
    expect(find.text('일'), findsOneWidget);

    await tester.pumpWidget(
        host(QuoteCard(raw: '', now: now, design: 'dated', save: null)));
    expect(find.textContaining('12월 13일'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('third expressions render (ambient cards)', (tester) async {
    final now = DateTime(2026, 12, 13, 12);
    await tester.pumpWidget(host(MoonCard(now: now, design: 'week')));
    expect(find.text('오늘'), findsOneWidget);
    expect(find.text('+6'), findsOneWidget);

    await tester.pumpWidget(host(AirCard(
      coordinates: '37.57,126.98',
      design: 'bar',
      onSetLocation: null,
      loader: (_, __) async => AirReading(pm25: 20, pm10: 40, fetchedAt: now),
    )));
    await tester.pump();
    expect(find.text('보통'), findsOneWidget);

    await tester.pumpWidget(host(CountdownCard(
      raw: CountdownSetting('행사', DateTime(2027, 1, 10)).encode(),
      now: now,
      design: 'weeks',
      save: null,
    )));
    expect(find.text('4주 뒤'), findsOneWidget);

    await tester.pumpWidget(host(const BreathingCard(design: 'bar')));
    expect(find.text('눌러서 호흡 시작'), findsOneWidget);
    await tester.tap(find.byType(BreathingCard));
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('들이쉬기'), findsOneWidget);
    await tester.tap(find.byType(BreathingCard));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('small panels do not overflow', (tester) async {
    final now = DateTime(2026, 12, 13, 12);
    const small = Size(180, 84);
    final cards = <Widget>[
      const BreathingCard(design: 'circle'),
      const BreathingCard(design: 'bar'),
      MoonCard(now: now, design: 'phase'),
      MoonCard(now: now, design: 'week'),
      SunCard(
          coordinates: '37.57,126.98',
          now: now,
          design: 'both',
          onSetLocation: null),
      SunCard(
          coordinates: '37.57,126.98',
          now: now,
          design: 'arc',
          onSetLocation: null),
      QuoteCard(
          raw: '아주 긴 문장도 작은 패널에서 넘치지 않아야 해요. ' * 2,
          now: now,
          design: 'dated',
          save: null),
      CountdownCard(
        raw: CountdownSetting('아주 긴 행사 이름입니다', DateTime(2027, 1, 10)).encode(),
        now: now,
        design: 'weeks',
        save: null,
      ),
      FocusStatsCard(
        stats: const FocusStats().record(now, 50, 1),
        now: now,
        design: 'bars',
      ),
      AirCard(
        coordinates: '37.57,126.98',
        design: 'bar',
        onSetLocation: null,
        loader: (_, __) async => AirReading(pm25: 20, pm10: 40, fetchedAt: now),
      ),
    ];
    for (final card in cards) {
      await tester.pumpWidget(host(card, size: small));
      await tester.pump();
      expect(tester.takeException(), isNull,
          reason: '${card.runtimeType} overflowed a small panel');
    }
    // Long alarm line in a narrow panel.
    await tester.pumpWidget(host(
      AlarmCard(
        raw: const AlarmSetting(7, 0).encode(),
        now: now,
        design: 'line',
        save: null,
        systemAlarm: () async => null,
      ),
      size: const Size(160, 84),
    ));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(jsonEncode({'ok': true}), '{"ok":true}');
  });
}
