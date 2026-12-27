import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teumview/companion_cards.dart';
import 'package:teumview/new_cards.dart';
import 'package:teumview/timer_cards.dart';

Widget host(Widget child, {Size size = const Size(420, 300)}) => MaterialApp(
      theme: ThemeData.dark().copyWith(
        colorScheme: const ColorScheme.dark(primary: Color(0xffe8a33d)),
      ),
      home: Scaffold(
        body: Center(
            child:
                SizedBox(width: size.width, height: size.height, child: child)),
      ),
    );

void main() {
  test('large Korean values avoid DeskLight, numerals keep it', () {
    expect(containsHangul('8시간 20분 뒤'), isTrue);
    expect(containsHangul('07:00'), isFalse);
    expect(quietValueStyle('좋음', Colors.white).fontFamily, isNull);
    expect(quietValueStyle('1시간 40분', Colors.white).fontWeight,
        FontWeight.w300);
    expect(quietValueStyle('07:00', Colors.white).fontFamily, 'DeskLight');
  });

  testWidgets('quote faces differ: rule, centered dot, date eyebrow',
      (tester) async {
    final now = DateTime(2026, 12, 27, 9);
    await tester.pumpWidget(
        host(QuoteCard(raw: '', now: now, design: 'line', save: null)));
    expect(find.text('오늘의 문장'), findsOneWidget);
    expect(find.textContaining('12월 27일'), findsNothing);

    await tester.pumpWidget(
        host(QuoteCard(raw: '', now: now, design: 'dated', save: null)));
    expect(find.textContaining('12월 27일'), findsOneWidget);
    expect(find.text('오늘의 문장'), findsNothing);

    await tester.pumpWidget(
        host(QuoteCard(raw: '', now: now, design: 'center', save: null)));
    expect(find.text('오늘의 문장'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('quick timer chips use point color, digits face is bare text',
      (tester) async {
    final now = DateTime(2026, 12, 27, 9);
    await tester.pumpWidget(host(QuickTimerFace(
        state: QuickTimerState.parse(''),
        now: now,
        design: 'chips',
        save: (_) async {})));
    final chip = tester.widget<ChoiceChip>(find.byType(ChoiceChip).first);
    expect(chip.selectedColor, const Color(0xffe8a33d));
    expect(chip.showCheckmark, isFalse);

    await tester.pumpWidget(host(QuickTimerFace(
        state: QuickTimerState.parse(''),
        now: now,
        design: 'digits',
        save: (_) async {})));
    expect(find.byType(ChoiceChip), findsNothing);
    expect(find.textContaining('분'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('action pair fits a narrow panel without overflow',
      (tester) async {
    final raw = const ActionConfig(actions: [
      CardAction('문서 열기', 'url', 'https://example.com'),
      CardAction('25분 집중', 'timer', '25'),
      CardAction('메모 앱 열기', 'app', 'com.example.memo'),
      CardAction('음악 재생', 'app', 'com.example.music'),
    ]).encode();
    await tester.pumpWidget(host(
        ActionCard(
            raw: raw,
            design: 'pair',
            now: DateTime(2026, 12, 27, 9),
            editing: true,
            save: (_) async {}),
        size: const Size(320, 240)));
    expect(tester.takeException(), isNull);
    expect(find.text('문서 열기'), findsOneWidget);
  });
}
