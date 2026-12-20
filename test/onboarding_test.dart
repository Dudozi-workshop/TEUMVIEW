import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:teumview/board_store.dart';
import 'package:teumview/onboarding.dart';
import 'package:teumview/skin.dart';

void main() {
  // Fixed clock/battery/view so the preview layout and text never depend
  // on the host timezone, run time, battery plugin, or default surface.
  final fixedNow = DateTime(2026, 12, 13, 10, 30); // a Sunday

  void fixView(WidgetTester tester) {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    tester.platformDispatcher.textScaleFactorTestValue = 1;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  }

  testWidgets('four steps with calendar skip finish with defaults', (tester) async {
    fixView(tester);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    OnboardingResult? result;
    await tester.pumpWidget(MaterialApp(home: OnboardingPage(
      prefs: prefs,
      initialAccent: AccentTheme.amber,
      initialMode: SkinMode.auto,
      initialAwake: false,
      now: fixedNow,
      initialBatteryLevel: 82,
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
    expect(find.text('캘린더 연결'), findsOneWidget);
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

  testWidgets('every choice updates the live preview immediately', (tester) async {
    fixView(tester);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(MaterialApp(home: OnboardingPage(
      prefs: prefs,
      initialAccent: AccentTheme.amber,
      initialMode: SkinMode.dark,
      initialAwake: false,
      now: fixedNow,
      initialBatteryLevel: 82,
    )));
    await tester.pumpAndSettle();

    Finder preview() => find.byWidgetPredicate((w) =>
        w.key is ValueKey<String> &&
        (w.key! as ValueKey<String>).value.startsWith('onboarding-preview'));
    String previewLabel() => tester
        .getSemantics(find.ancestor(of: preview(), matching: find.byType(Semantics)).first)
        .label;
    Color previewBackground() {
      final container = tester.widget<AnimatedContainer>(preview());
      return (container.decoration! as BoxDecoration).color!;
    }

    // Starts as the daily Desk in landscape, dark, amber.
    expect(preview(), findsOneWidget);
    expect(previewLabel(), contains('일상 템플릿'));
    expect(previewLabel(), contains('가로 거치'));
    expect(previewLabel(), contains('앰버 포인트'));
    expect(previewLabel(), contains('다크 모드'));
    expect(previewBackground(), Colors.black);
    // Preview composition is the real first screen: clock | agenda.
    // Weather/timer sit behind a swipe and are not shown.
    expect(previewLabel(), contains('첫 화면 시계 · 일정'));
    expect(find.text('날씨 · 위치 설정'), findsNothing);
    expect(find.text('집중 타이머'), findsNothing);
    final landscapeSize = tester.getSize(preview());

    // Template choice swaps the preview arrangement right away.
    await tester.tap(find.text('작업'));
    await tester.pumpAndSettle();
    expect(previewLabel(), contains('작업 템플릿'));
    expect(find.text('PLANNER'), findsOneWidget);
    // Work first screen: agenda | tasks; memo is behind a swipe.
    expect(previewLabel(), contains('첫 화면 일정 · 할 일'));
    expect(find.text('메모 없음'), findsNothing);
    expect(find.text('할 일 없음'), findsOneWidget);

    // Dock choice changes the preview proportions.
    await tester.tap(find.text('다음'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('세로 거치'));
    await tester.pumpAndSettle();
    expect(previewLabel(), contains('세로 거치'));
    final portraitSize = tester.getSize(preview());
    expect(portraitSize.width, lessThan(landscapeSize.width));
    expect(portraitSize.height, greaterThan(landscapeSize.height));

    // Calendar step keeps the honest empty state in the preview.
    await tester.tap(find.text('다음'));
    await tester.pumpAndSettle();
    expect(previewLabel(), contains('캘린더 연결 안 됨'));
    expect(find.text('캘린더 연결'), findsOneWidget);
    await tester.tap(find.text('건너뛰기'));
    await tester.pumpAndSettle();

    // Accent, mode and screen-on all reflect immediately.
    await tester.ensureVisible(find.text('민트'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, '민트'));
    await tester.pumpAndSettle();
    expect(previewLabel(), contains('민트 포인트'));

    await tester.ensureVisible(find.text('라이트'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, '라이트'));
    await tester.pumpAndSettle();
    expect(previewLabel(), contains('라이트 모드'));
    expect(previewBackground(), Colors.white);

    await tester.ensureVisible(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    expect(previewLabel(), contains('화면 켜두기 켜짐'));
    expect(find.text('화면 유지 중'), findsOneWidget);

    // Completion shows the same chosen result.
    await tester.tap(find.text('다음'));
    await tester.pumpAndSettle();
    expect(find.text('준비됐어요'), findsOneWidget);
    expect(previewLabel(), contains('작업 템플릿'));
    expect(previewLabel(), contains('세로 거치'));
    expect(previewLabel(), contains('민트 포인트'));
    expect(previewLabel(), contains('라이트 모드'));
  });
}
