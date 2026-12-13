import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:teumview/board_store.dart';
import 'package:teumview/main.dart';

void main() {
  Future<SharedPreferences> openBoard(WidgetTester tester, Map<String, Object> initial) async {
    SharedPreferences.setMockInitialValues(initial);
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(MaterialApp(home: Dashboard(
      prefs: prefs, surface: Colors.grey, onSettings: () {},
      burnin: false, lowPower: true, radius: 8, photo: null,
    )));
    await tester.pumpAndSettle();
    return prefs;
  }

  testWidgets('new installs open desk directly and wrap from first to last', (tester) async {
    final prefs=await openBoard(tester,{});
    final store=BoardStore(prefs);
    expect(store.ids.map(store.name),['데스크','플래너','포커스']);
    expect(find.text('완료'),findsNothing);
    await tester.dragFrom(const Offset(250,250),const Offset(180,0));
    await tester.pumpAndSettle();
    expect(store.active,'focus');
    await tester.dragFrom(const Offset(450,250),const Offset(-180,0));
    await tester.pumpAndSettle();
    expect(store.active,'default');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('normal screen has no edit label; long press edits',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final prefs = await openBoard(tester, {});
    final store = BoardStore(prefs);
    expect(store.load('default', false).tiles.map((t) => t.kind),
        ['clock', 'weather', 'battery', 'agenda', 'timer']);
    expect(find.text('캘린더 연결'), findsOneWidget);
    // StandBy grammar: no edit affordance on the normal screen.
    expect(find.text('편집'), findsNothing);
        await tester.longPressAt(const Offset(195, 300));
    await tester.pumpAndSettle();
    expect(find.text('패널 구성'), findsOneWidget);
    expect(find.text('완료'), findsOneWidget);
    await tester.tap(find.text('완료'));
    await tester.pumpAndSettle();
    expect(find.text('패널 구성'), findsNothing);
    tester.view.physicalSize = const Size(844, 390);
    await tester.pumpAndSettle();
    expect(store.load('default', true).tiles.map((t) => t.kind),
        ['clock', 'weather', 'battery', 'agenda', 'timer']);
    expect(find.text('편집'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('compact desk retains real controls and unified editor edits stacks',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 568);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final prefs = await openBoard(tester, {});
    final store = BoardStore(prefs);
    // Two panels: clock on the first, agenda on the second.
    expect(find.text('캘린더 연결'), findsOneWidget);
    expect(find.text('편집'), findsNothing);
    // Slide the first panel up twice: clock -> battery -> timer.
    await tester.dragFrom(const Offset(160, 260), const Offset(0, -240));
    await tester.pumpAndSettle();
    await tester.dragFrom(const Offset(160, 260), const Offset(0, -240));
    await tester.pumpAndSettle();
    expect(store.loadStacks('default').firstIndex, 2);
    final start = find.byWidgetPredicate((w) => w is IconButton && w.tooltip == '시작', skipOffstage: false);
    expect(start, findsOneWidget);
    expect(tester.getSize(find.byType(IconButton).first).shortestSide,
        greaterThanOrEqualTo(48));
    await tester.tapAt(tester.getCenter(start));
    await tester.pumpAndSettle();
    expect(find.byWidgetPredicate((w) => w is IconButton && w.tooltip == '일시정지', skipOffstage: false), findsOneWidget);
    await tester.tapAt(tester.getCenter(
        find.byWidgetPredicate((w) => w is IconButton && w.tooltip == '일시정지', skipOffstage: false)));
    await tester.pumpAndSettle();
    expect(find.byWidgetPredicate((w) => w is IconButton && w.tooltip == '시작', skipOffstage: false), findsOneWidget);
    tester.view.physicalSize = const Size(640, 320);
    await tester.pumpAndSettle();
    await tester.longPressAt(const Offset(160, 160));
    await tester.pumpAndSettle();
    // One editor only: panel composition, no grid frames.
    expect(find.text('패널 구성'), findsOneWidget);
    expect(find.text('추가'), findsNWidgets(2));
    expect(find.byKey(const ValueKey('panel_preview')), findsOneWidget);
    // Delete the timer chip (third chip of the first panel).
    final timerId = store.loadStacks('default').first
        .firstWhere((c) => c.kind == 'timer').id;
    final timerChip = find.byKey(ValueKey('stack_delete_$timerId'));
    await tester.drag(
        find.byKey(const ValueKey('stack_list_0')), const Offset(0, -140));
    await tester.pumpAndSettle();
    await tester.ensureVisible(timerChip);
    await tester.pumpAndSettle();
    await tester.tap(timerChip);
    await tester.pumpAndSettle();
    expect(store.loadStacks('default').first.map((c) => c.kind),
        isNot(contains('timer')));
    await tester.tap(find.text('완료'));
    await tester.pumpAndSettle();
    expect(find.text('패널 구성'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('existing saved board is preserved on upgrade without the onboarding flag', (tester) async {
    final prefs = await openBoard(tester, {'board_true': '[]'});
    expect(find.text('어떤 대시보드로 시작할까요?'), findsNothing);
    expect(BoardStore(prefs).load('default', true).tiles, isEmpty);
    expect(prefs.getBool('intro_seen'), isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('landscape template selection survives leaving edit mode with Back', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(640, 320);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({'intro_seen': true});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(MaterialApp(home: Dashboard(
      prefs: prefs, surface: Colors.grey, onSettings: () {},
      burnin: false, lowPower: true, radius: 8, photo: null,
    )));
    await tester.longPressAt(const Offset(550, 250));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('추천 템플릿'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('사진 중심'));
    await tester.pumpAndSettle();
    expect(find.text('패널 구성'), findsOneWidget);
    expect(BoardStore(prefs).loadStacks('default').first.map((c) => c.kind),
        contains('photo'));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('완료'), findsNothing);
    expect(find.byType(Dashboard), findsOneWidget);
    expect(BoardStore(prefs).load('default', true).tiles.map((t) => t.kind),
        ['photo', 'clock', 'date', 'dday']);
    expect(BoardStore(prefs).load('default', false).tiles.length, 2);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
