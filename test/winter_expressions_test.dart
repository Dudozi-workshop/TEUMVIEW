import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teumview/ambient_cards.dart';
import 'package:teumview/desk_cards.dart';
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
  test('winter expressions are registered, defaults unchanged', () {
    expect(deskDesigns['countdown']!.keys.first, 'dday');
    expect(deskDesigns['countdown'], contains('christmas'));
    expect(deskDesigns['countdown'], contains('yearEnd'));
    expect(deskDesigns['sun']!.keys.first, 'both');
    expect(deskDesigns['sun'], contains('sunset'));
  });

  test('seasonal counts', () {
    expect(christmasFrom(DateTime(2026, 12, 20)), DateTime(2026, 12, 25));
    expect(christmasFrom(DateTime(2026, 12, 25)), DateTime(2026, 12, 25));
    expect(christmasFrom(DateTime(2026, 12, 26)), DateTime(2027, 12, 25));
    expect(yearEndDays(DateTime(2026, 12, 20)), 11);
    expect(yearEndDays(DateTime(2026, 12, 31)), 0);
    expect(yearEndDays(DateTime(2027, 1, 1)), 364);
  });

  testWidgets('christmas and year-end render without a saved event',
      (tester) async {
    final now = DateTime(2026, 12, 20, 9);
    await tester.pumpWidget(host(CountdownCard(
        raw: '', now: now, design: 'christmas', save: null)));
    expect(find.text('크리스마스'), findsOneWidget);
    expect(find.text('D-5'), findsOneWidget);
    expect(find.text('12월 25일 금요일'), findsOneWidget);

    await tester.pumpWidget(
        host(CountdownCard(raw: '', now: now, design: 'yearEnd', save: null)));
    expect(find.text('연말'), findsOneWidget);
    expect(find.text('11'), findsOneWidget);
    expect(find.text('2026년이 끝나기까지 11일'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('sunset face shows today\'s sunset', (tester) async {
    // Midnight keeps "before sunset" true in any test timezone.
    final now = DateTime(2026, 12, 20);
    final times = sunTimes(now, 37.57, 126.98, now.timeZoneOffset)!;
    await tester.pumpWidget(host(SunCard(
      coordinates: '37.57,126.98',
      now: now,
      design: 'sunset',
      onSetLocation: null,
    )));
    expect(find.text('일몰'), findsOneWidget);
    expect(find.text(minutesText(times.sunset)), findsOneWidget);
    expect(find.textContaining('오늘 해 지는 시간'), findsOneWidget);

    // After sunset the face says so instead of promising today again.
    await tester.pumpWidget(host(SunCard(
      coordinates: '37.57,126.98',
      now: DateTime(2026, 12, 20, 20),
      design: 'sunset',
      onSetLocation: null,
    )));
    expect(find.textContaining('해가 졌어요'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('winter faces fit a small panel', (tester) async {
    final now = DateTime(2026, 12, 20, 9);
    const small = Size(180, 84);
    for (final card in <Widget>[
      CountdownCard(raw: '', now: now, design: 'christmas', save: null),
      CountdownCard(raw: '', now: now, design: 'yearEnd', save: null),
      SunCard(
          coordinates: '37.57,126.98',
          now: now,
          design: 'sunset',
          onSetLocation: null),
    ]) {
      await tester.pumpWidget(host(card, size: small));
      await tester.pump();
      expect(tester.takeException(), isNull,
          reason: '${card.runtimeType} overflowed a small panel');
    }
  });
}
