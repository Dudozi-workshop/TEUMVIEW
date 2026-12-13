import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:teumview/board_store.dart';
import 'package:teumview/desk_cards.dart';
import 'package:teumview/layout.dart';
import 'package:teumview/main.dart';
import 'package:teumview/tile_frame.dart';

void main(){
  test('both desk layouts preserve resize, move and calendar identity on reload',(){
    for(final wide in [true,false]){
      final board=Board.preset(wide,'desk');
      final t=board.tiles.last;
      final smaller=dragTile(t,const Offset(10,10),10,10,Alignment.topLeft);
      expect(smaller.w,t.w-1);
      expect(smaller.x,t.x+1);
      final resized=board.put(smaller)!;
      final moved=dragTile(smaller,const Offset(0,-10),10,10,null);
      final loaded=Board.restore(resized.put(moved)!.encode(),wide);
      expect(loaded.desk,isTrue);
      expect(loaded.tiles.last.toJson(),moved.toJson());
      expect(Board.restore(Board.defaults(wide).encode(),wide).desk,isFalse);
    }
  });
  testWidgets('calendar design and transparent surface survive dashboard recreation', (tester)async{
    // This test covers the original Desk calendar, not the new starter layout.
    Board calendarBoard(bool wide) => Board(
          wide ? 40 : 20,
          wide ? 20 : 40,
          [
            Tile('preset_clock', 'clock', 1, 1, wide ? 19 : 18, 11),
            Tile('preset_calendar', 'calendar', 1, wide ? 13 : 14,
                wide ? 19 : 18, wide ? 6 : 12),
          ],
          desk: true,
        );
    SharedPreferences.setMockInitialValues({
      'intro_seen': true,
      'board_false': calendarBoard(false).encode(),
      'board_true': calendarBoard(true).encode(),
    });
    final prefs=await SharedPreferences.getInstance();
    Widget app()=>MaterialApp(home:Dashboard(prefs:prefs,surface:Colors.grey,onSettings:(){},burnin:false,lowPower:true,radius:8,photo:null));
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    final tile=BoardStore(prefs).load('default',true).tiles.last;
    final other=BoardStore(prefs).load('default',false);
    expect(other.tiles.last.id,tile.id);
    await tester.drag(find.byKey(const ValueKey('panel_stack_0')), const Offset(0, -400));
    await tester.pumpAndSettle();
    // Long-press enters the single panel editor; tapping the card
    // row opens its design sheet.
    await tester.longPressAt(const Offset(200, 200));
    await tester.pumpAndSettle();
    expect(find.text('패널 구성'), findsOneWidget);
    await tester.tap(find.text('캘린더'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('주간'));
    await tester.tap(find.text('주간'));
    await tester.pumpAndSettle();
    final slider=find.byType(Slider);
    await tester.ensureVisible(slider);
    tester.widget<Slider>(slider).onChanged!(0);
    await tester.pump();
    await tester.ensureVisible(find.text('적용'));
    await tester.tap(find.text('적용'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    await tester.drag(find.byKey(const ValueKey('panel_stack_0')), const Offset(0, -400));
    await tester.pumpAndSettle();
    final calendar=tester.widgetList<DeskFace>(find.byType(DeskFace)).firstWhere((w)=>w.kind=='calendar');
    expect(calendar.style.design,'week');
    expect(calendar.style.opacity,0);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
