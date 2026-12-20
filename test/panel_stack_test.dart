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
    expect(stacks.secondIndex, 1); // preview shows the added card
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

  test('drag move reorders and crosses panels', () {
    const stacks = PanelStacks(
      first: [
        PanelCard('a', 'clock'),
        PanelCard('b', 'timer'),
        PanelCard('c', 'weather')
      ],
      second: [PanelCard('d', 'agenda')],
    );
    // Drop a onto c: inserts before c.
    expect(
        stacks.moveCardTo(0, 0, 0, 2).first.map((c) => c.id), ['b', 'a', 'c']);
    // Drop a on the end zone: appends.
    expect(
        stacks.moveCardTo(0, 0, 0, 3).first.map((c) => c.id), ['b', 'c', 'a']);
    // Drop b into the other panel before d.
    final crossed = stacks.moveCardTo(0, 1, 1, 0);
    expect(crossed.first.map((c) => c.id), ['a', 'c']);
    expect(crossed.second.map((c) => c.id), ['b', 'd']);
    // Out-of-range drag is a no-op.
    expect(stacks.moveCardTo(0, 9, 1, 0).first.length, 3);
  });

  test('clock faces include thin, bold, dot pixel, analog and flip', () {
    final designs = deskDesigns['clock']!;
    expect(designs.keys,
        containsAll(['light', 'bold', 'dot', 'twelve', 'flipAmber']));
    for (final design in ['light', 'bold', 'dot']) {
      expect(
          DeskStyle.read('clock',
                  '{"design":"$design","color":4279309855,"opacity":100}')
              .design,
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
    await tester.drag(
        find.byKey(const ValueKey('panel_stack_0')), const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(find.text('timer'), findsOneWidget);
    expect(find.text('agenda'), findsOneWidget);
    await tester.drag(
        find.byKey(const ValueKey('panel_stack_1')), const Offset(0, -300));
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

  testWidgets('panel dots hidden until touch or swipe, then fade out',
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
    double dotsOpacity(int panel) => tester
        .widget<AnimatedOpacity>(find.byKey(ValueKey('panel_dots_$panel')))
        .opacity;
    // 평소에는 양쪽 다 숨김.
    expect(dotsOpacity(0), 0);
    expect(dotsOpacity(1), 0);
    // 왼쪽 패널 터치: 그 패널 점만 잠깐 표시.
    await tester.tap(find.byKey(const ValueKey('panel_stack_0')));
    await tester.pump();
    expect(dotsOpacity(0), 1);
    expect(dotsOpacity(1), 0);
    await tester.pump(const Duration(milliseconds: 1300));
    expect(dotsOpacity(0), 0);
    // 오른쪽 패널 스와이프: 그 패널 점 표시 후 다시 사라짐.
    await tester.drag(
        find.byKey(const ValueKey('panel_stack_1')), const Offset(0, -300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(dotsOpacity(1), 1);
    expect(find.text('weather'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1300));
    expect(dotsOpacity(1), 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('editor preview keeps panel dots visible', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: PanelStackView(
          stacks: PanelStacks(
            first: [PanelCard('a', 'clock'), PanelCard('b', 'timer')],
            second: [PanelCard('c', 'agenda')],
          ),
          interactive: false,
          autoRotate: false,
          alwaysShowDots: true,
          cardBuilder: _label,
        ),
      ),
    ));
    expect(
        tester
            .widget<AnimatedOpacity>(find.byKey(const ValueKey('panel_dots_0')))
            .opacity,
        1);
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

  testWidgets('editor preview, drag chips, add, delete, single toggle',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 600);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var stacks = const PanelStacks(
      first: [PanelCard('a', 'clock'), PanelCard('b', 'timer')],
      second: [PanelCard('c', 'agenda')],
    );
    PanelCard? tapped;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(
          builder: (context, update) => PanelStackEditor(
            stacks: stacks,
            labels: const {
              'clock': '시계',
              'timer': '타이머',
              'agenda': '일정',
              'weather': '날씨'
            },
            onChanged: (value) => update(() => stacks = value),
            onAdd: (panel) async => const PanelCard('d', 'weather'),
            onCardTap: (card) => tapped = card,
          ),
        ),
      ),
    ));
    // Live preview on top, left/right chip columns, no arrow buttons.
    expect(find.byKey(const ValueKey('panel_preview')), findsOneWidget);
    expect(find.text('왼쪽 패널'), findsOneWidget);
    expect(find.text('오른쪽 패널'), findsOneWidget);
    expect(find.byTooltip('위로'), findsNothing);
    expect(find.byTooltip('아래로'), findsNothing);
    expect(find.byTooltip('오른쪽 패널로'), findsNothing);
    // Chip tap opens design settings.
    await tester.tap(find.byKey(const ValueKey('stack_card_a')));
    expect(tapped?.id, 'a');
    // Drag chip b onto chip a: reorder within the panel.
    await dragChip(tester, 'stack_card_b', 'stack_card_a');
    expect(stacks.first.map((c) => c.id), ['b', 'a']);
    // Drag chip b across to the other panel's end zone.
    await dragChip(tester, 'stack_card_b', 'stack_end_1');
    expect(stacks.first.map((c) => c.id), ['a']);
    expect(stacks.second.map((c) => c.id), ['c', 'b']);
    // + adds a card to that panel.
    await tester.tap(find.text('추가').last);
    await tester.pumpAndSettle();
    expect(stacks.second.map((c) => c.id), ['c', 'b', 'd']);
    // × deletes a chip.
    await tester.tap(find.byKey(const ValueKey('stack_delete_a')));
    await tester.pumpAndSettle();
    expect(stacks.first, isEmpty);
    expect(find.textContaining('카드 없음'), findsOneWidget);
    // 1-panel toggle stays.
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(stacks.single, isTrue);
  });

  testWidgets('editor portrait stacks top/bottom chip sections',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: PanelStackEditor(
          stacks: PanelStacks(
            first: [PanelCard('a', 'clock')],
            second: [PanelCard('c', 'agenda')],
          ),
          labels: {'clock': '시계', 'agenda': '일정'},
          onChanged: _ignoreStacks,
          onAdd: _noCard,
        ),
      ),
    ));
    expect(find.byKey(const ValueKey('panel_preview')), findsOneWidget);
    expect(find.text('위쪽 패널'), findsOneWidget);
    expect(find.text('아래쪽 패널'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('stored stacks survive and backup includes them', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final store = BoardStore(prefs);
    await store.initialize();
    final stacks = store.loadStacks('default');
    await store.saveStacks(
        'default', stacks.copyWith(single: true, firstIndex: 1));
    expect(store.loadStacks('default').single, isTrue);
    expect(store.loadStacks('default').firstIndex, 1);
    expect(store.export(), contains('panel_stacks_default'));
    // Existing board data untouched.
    expect(store.load('default', true).tiles.length, 5);
  });
}

Widget _label(PanelCard card) => Center(child: Text(card.kind));

Future<void> dragChip(WidgetTester tester, String from, String to) async {
  final start = tester.getCenter(find.byKey(ValueKey(from)));
  final end = tester.getCenter(find.byKey(ValueKey(to)));
  final gesture = await tester.startGesture(start);
  await tester.pump(const Duration(milliseconds: 600));
  await gesture.moveTo(Offset.lerp(start, end, .5)!);
  await tester.pump(const Duration(milliseconds: 100));
  await gesture.moveTo(end);
  await tester.pump(const Duration(milliseconds: 100));
  await gesture.up();
  await tester.pumpAndSettle();
}

void _ignoreStacks(PanelStacks _) {}
Future<PanelCard?> _noCard(int _) async => null;
