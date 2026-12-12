import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:teumview/board_store.dart';
import 'package:teumview/onboarding.dart';
import 'package:teumview/skin.dart';

void main() {
  testWidgets('four steps with calendar skip finish with defaults', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    OnboardingResult? result;
    await tester.pumpWidget(MaterialApp(home: OnboardingPage(
      prefs: prefs,
      initialAccent: AccentTheme.amber,
      initialMode: SkinMode.auto,
      initialAwake: false,
      onFinished: (r) => result = r,
    )));
    expect(find.text('어떤 틈으로 시작할까요?'), findsOneWidget);
    await tester.tap(find.text('다음'));
    await tester.pumpAndSettle();
    expect(find.text('옆으로 눕혀 거치하세요'), findsOneWidget);
    await tester.tap(find.text('다음'));
    await tester.pumpAndSettle();
    expect(find.text('아직 연결 안 됨'), findsOneWidget);
    await tester.tap(find.text('건너뛰기'));
    await tester.pumpAndSettle();
    expect(find.text('화면과 테마'), findsOneWidget);
    // Screen-on defaults off; amber and auto are preselected.
    expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value, isFalse);
    await tester.tap(find.text('다음'));
    await tester.pumpAndSettle();
    expect(find.text('준비됐어요'), findsOneWidget);
    expect(find.text('일정 · 연결하기'), findsOneWidget);
    await tester.tap(find.text('시작하기'));
    await tester.pumpAndSettle();
    expect(result?.template, 'daily');
    expect(result?.dock, 'landscape');
    expect(result?.awake, isFalse);
    expect(result?.accent, AccentTheme.amber);
    expect(result?.mode, SkinMode.auto);
  });

  test('existing installs are marked onboarding-seen on initialize', () async {
    SharedPreferences.setMockInitialValues({'intro_seen': true, 'board_true': '[]'});
    final prefs = await SharedPreferences.getInstance();
    await BoardStore(prefs).initialize();
    expect(prefs.getBool('onboarding_seen'), isTrue);
  });

  test('fresh installs still owe onboarding after seeding', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await BoardStore(prefs).initialize();
    expect(prefs.getBool('intro_seen'), isTrue);
    expect(prefs.getBool('onboarding_seen'), isNot(isTrue));
  });
}
