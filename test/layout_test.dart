import 'package:flutter_test/flutter_test.dart';
import 'package:teumview/layout.dart';
void main(){
 test('desk starter follows the confirmed layout across orientations',(){
   for (final wide in [false, true]) {
     final board = Board.preset(wide, 'deskStart');
     expect(board.desk, isTrue);
     expect(board.tiles.map((tile) => tile.kind),
         wide
             ? ['clock', 'weather', 'battery', 'agenda', 'timer']
             : ['clock', 'weather', 'battery', 'agenda', 'timer']);
     expect(board.tiles.every(board.fits), isTrue);
     final moved = board.put(board.tiles[1].change(x: board.tiles[1].x - 1))!;
     expect(Board.restore(moved.encode(), wide).encode(), moved.encode());
   }
 });
 test('planner and focus presets follow the confirmed order',(){
   for (final wide in [false, true]) {
     final planner = Board.preset(wide, 'planner');
     expect(planner.tiles.map((t) => t.kind), ['agenda', 'memo', 'tasks']);
     expect(planner.tiles.every(planner.fits), isTrue);
     final focus = Board.preset(wide, 'focus');
     expect(focus.tiles.map((t) => t.kind), ['timer', 'tasks', 'agenda']);
     expect(focus.tiles.every(focus.fits), isTrue);
     // Portrait order is top-to-bottom; landscape hero card is on the left.
     if (wide) {
       expect(planner.tiles[0].x, lessThan(planner.tiles[2].x));
       expect(focus.tiles[0].x, lessThan(focus.tiles[1].x));
     } else {
       expect(planner.tiles[0].y, lessThan(planner.tiles[1].y));
       expect(planner.tiles[1].y, lessThan(planner.tiles[2].y));
       expect(focus.tiles[0].y, lessThan(focus.tiles[1].y));
       expect(focus.tiles[1].y, lessThan(focus.tiles[2].y));
     }
   }
 });
 test('stored custom boards are restored unchanged',(){
   const raw = '{"template":"desk","tiles":[{"id":"a","kind":"memo","x":3,"y":5,"w":8,"h":5}]}';
   final board = Board.restore(raw, true);
   expect(board.tiles.single.id, 'a');
   expect(board.tiles.single.x, 3);
   expect(board.encode(), raw);
 });
 test('reject overlap and bounds',(){final b=Board.defaults(true);expect(b.put(const Tile('a','date',0,0,1,1)),isNull);expect(b.put(const Tile('a','date',8,0,1,1)),isNull);});
 test('move and resize persist',(){final b=Board.defaults(true);final n=b.put(b.tiles.last.change(y:2))!;expect(Board.restore(n.encode(),true).tiles.last.y,2);});
 test('invalid storage falls back',(){expect(Board.restore('bad',false).tiles.length,2);});
 test('empty layout round trip',(){expect(Board.restore('[]',false).tiles,isEmpty);});
}
