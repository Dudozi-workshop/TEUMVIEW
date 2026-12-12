import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:teumview/board_store.dart';
import 'package:teumview/desk_cards.dart';
import 'package:teumview/layout.dart';
import 'package:teumview/panel_stack.dart';

void main() {
  test('stacks derive from legacy board preserving tile ids', () {
    final board = Board.preset(true, 'desk');
    final stacks = PanelStacks.fromBoard(board, wide: true);
    expect(stacks.first.map((c) => c.kind), ['clock', 'battery', 'timer']);
    expect(stacks.second.map((c) => c.kind), ['agenda', 'weather']);
    expect(
      [...stacks.first, ...stacks.second].map((c) => c.id).toSet(),
      board.tiles.map((t) => t.id).toSet(),
    );
  });

  test('stack encode/decode and customer edits', () {
    var stacks = const PanelStacks(
      first: [PanelCard('a', 'clock'), PanelCard('b', 'timer')],
      second: [PanelCard('c', 'agenda')],
    );
    stacks = stacks.addCard(1, const PanelCard('d', 'weather'));
    stacks = stacks.moveCard(0, 1, -1);
    expect(stacks.first.map((c) => c.id), ['b', 'a']);
    stacks = stacks.moveCard(0, 0, 0, toOtherPanel: true);
    expect(stacks.second.map((c) => c.id), ['c', 'd', 'b']);
    stacks = stacks.removeCard(1, 0).copyWith(single: true, firstIndex: 9);
    final restored = PanelStacks.decode(stacks.encode())!;
    expect(restored.single, isTrue);
    expect(restored.first.map((c) => c.id), ['a']);
    expect(restored.firstIndex, 0);
    expect(PanelStacks.decode('broken'), isNull);
    expect(PanelStacks.decode('{"first":[],"second":[]}'), isNull);
  });

  test('clock faces include thin, bold, dot pixel, analog and flip', () {
    final designs = deskDesigns['clock']!;
    expect(designs.keys, containsAll(['light', 'bold', 'dot', 'twelve', 'flipAmber']));
    for (final design in ['light', 'bold', 'dot']) {
      expect(DeskStyle.read('clock', '{"design":"$design","color":4279309855,"opacity":100}').design,
          design);
    }
  });

  testWidgets('each panel slides up/down independently, portrait stacks panels',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 400);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var stacks = const PanelStacks(
      first: [PanelCard('a', 'clock'), PanelCard('b', 'timer')],
      second: [PanelCard('c', 'agenda'), PanelCard('d', 'weather')],
    );
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(
          builder: (context, update) => PanelStackView(
            stacks: stacks,
            onIndexChanged: (panel, index) =>
                update(() => stacks = stacks.withIndex(panel, index)),
            cardBuilder: (card) => Center(child: Text(card.kind)),
          ),
        ),
      ),
    ));
    expect(find.text('clock'), findsOneWidget);
    expect(find.text('agenda'), findsOneWidget);
    await tester.drag(find.byKey(const ValueKey('panel_stack_0')),
        const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(find.text('timer'), findsOneWidget);
    expect(find.text('agenda'), findsOneWidget);
    await tester.drag(find.byKey(const ValueKey('panel_stack_1')),
        const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(find.text('weather'), findsOneWidget);
    expect(stacks.firstIndex, 1);
    expect(stacks.secondIndex, 1);
    // Portrait: top/bottom panels.
    tester.view.physicalSize = const Size(400, 800);
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel(RegExp('위쪽 패널')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('아래쪽 패널')), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('single panel mode shows first panel large only', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: PanelStackView(
          stacks: PanelStacks(
            single: true,
            first: [PanelCard('a', 'clock')],
            second: [PanelCard('c', 'agenda')],
          ),
          cardBuilder: _label,
        ),
      ),
    ));
    expect(find.text('clock'), findsOneWidget);
    expect(find.text('agenda'), findsNothing);
  });

  testWidgets('editor adds, reorders, moves and deletes cards', (tester) async {
    var stacks = const PanelStacks(
      first: [PanelCard('a', 'clock'), PanelCard('b', 'timer')],
      second: [PanelCard('c', 'agenda')],
    );
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(
          builder: (context, update) => PanelStackEditor(
            stacks: stacks,
            labels: const {'clock': '시계', 'timer': '타이머', 'agenda': '일정', 'weather': '날씨'},
            onChanged: (value) => update(() => stacks = value),
            onAdd: (panel) async => const PanelCard('d', 'weather'),
          ),
        ),
      ),
    ));
    await tester.tap(find.byTooltip('아래로').first);
    await tester.pumpAndSettle();
    expect(stacks.first.map((c) => c.id), ['b', 'a']);
    await tester.tap(find.text('카드 추가').last);
    await tester.pumpAndSettle();
    expect(stacks.second.map((c) => c.id), ['c', 'd']);
    await tester.tap(find.byTooltip('오른쪽 패널로').first);
    await tester.pumpAndSettle();
    expect(stacks.first.map((c) => c.id), ['a']);
    await tester.tap(find.byTooltip('삭제').first);
    await tester.pumpAndSettle();
    expect(stacks.first, isEmpty);
    await tester.tap(find.text('1패널로 크게 보기'));
    await tester.pumpAndSettle();
    expect(stacks.single, isTrue);
  });

  test('stored stacks survive and backup includes them', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final store = BoardStore(prefs);
    await store.initialize();
    final stacks = store.loadStacks('default');
    await store.saveStacks('default', stacks.copyWith(single: true, firstIndex: 1));
    expect(store.loadStacks('default').single, isTrue);
    expect(store.loadStacks('default').firstIndex, 1);
    expect(store.export(), contains('panel_stacks_default'));
    // Existing board data untouched.
    expect(store.load('default', true).tiles.length, 5);
  });
}

Widget _label(PanelCard card) => Center(child: Text(card.kind));
