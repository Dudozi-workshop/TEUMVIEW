import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:teumview/board_store.dart';
import 'package:teumview/main.dart';
import 'package:teumview/tile_frame.dart';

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

  testWidgets('offline starter is visible and editor is reachable by tap', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final prefs = await openBoard(tester, {});
    final store = BoardStore(prefs);
    expect(store.load('default', false).tiles.map((t) => t.kind),
        ['clock', 'agenda', 'timer']);
    expect(find.text('캘린더 연결'), findsOneWidget);
    expect(find.text('TEUMVIEW'), findsOneWidget);
    expect(find.text('집중 타이머'), findsOneWidget);
    expect(find.text('편집'), findsOneWidget);
    await tester.tap(find.text('편집'));
    await tester.pumpAndSettle();
    expect(find.text('완료'), findsOneWidget);
    await tester.tap(find.text('완료'));
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(844, 390);
    await tester.pumpAndSettle();
    expect(store.load('default', true).tiles.map((t) => t.kind),
        ['clock', 'agenda', 'timer']);
    expect(find.text('편집'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('compact desk retains real controls and keeps edit clear of cards', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 568);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final prefs = await openBoard(tester, {});
    final store = BoardStore(prefs);
    final originalPortrait = store.load('default', false).encode();
    expect(find.text('캘린더 연결'), findsOneWidget);
    expect(find.byTooltip('시작'), findsOneWidget);
    final portrait = tester.getRect(find.byType(TileFrame).first);
    tester.view.physicalSize = const Size(640, 320);
    await tester.pumpAndSettle();
    final frames = find.byType(TileFrame);
    expect(frames, findsNWidgets(3));
    final editButton = find.widgetWithText(TextButton, '편집');
    final footerTop = tester.getTopLeft(editButton).dy;
    for (var i = 0; i < 3; i++) {
      expect(tester.getBottomLeft(frames.at(i)).dy, lessThanOrEqualTo(footerTop));
    }
    final start = find.widgetWithIcon(IconButton, Icons.play_arrow);
    expect(tester.getSize(start).shortestSide, greaterThanOrEqualTo(48));
    await tester.tap(start);
    await tester.pumpAndSettle();
    expect(find.byTooltip('일시정지'), findsOneWidget);
    await tester.tap(find.byTooltip('일시정지'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('시작'), findsOneWidget);
    await tester.tap(editButton);
    await tester.pumpAndSettle();
    final before = store.load('default', true).tiles.first;
    await tester.tap(frames.first);
    await tester.pumpAndSettle();
    await tester.drag(find.byKey(const ValueKey('resize_1.0_0.0')), const Offset(-45, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.text('완료'));
    await tester.pumpAndSettle();
    final saved = store.load('default', true).tiles.first;
    expect(saved.w, lessThan(before.w));
    final editedWidth = tester.getSize(frames.first).width;
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(MaterialApp(home: Dashboard(
      prefs: prefs, surface: Colors.grey, onSettings: () {},
      burnin: false, lowPower: true, radius: 8, photo: null,
    )));
    await tester.pumpAndSettle();
    expect(tester.getSize(frames.first).width, editedWidth);
    tester.view.physicalSize = const Size(320, 568);
    await tester.pumpAndSettle();
    expect(store.load('default', false).encode(), originalPortrait);
    expect(tester.getRect(find.byType(TileFrame).first), portrait);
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
    expect(find.byTooltip('실행 취소'), findsOneWidget);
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
