import 'package:flutter_test/flutter_test.dart';
import 'package:teumview/layout.dart';
void main(){
 test('desk starter has three compatible cards across orientations',(){
   for (final wide in [false, true]) {
     final board = Board.preset(wide, 'deskStart');
     expect(board.desk, isTrue);
     expect(board.tiles.map((tile) => tile.kind), ['clock', 'agenda', 'timer']);
     expect(board.tiles.every(board.fits), isTrue);
     final moved = board.put(board.tiles[1].change(x: board.tiles[1].x - 1))!;
     expect(Board.restore(moved.encode(), wide).encode(), moved.encode());
   }
 });
 test('reject overlap and bounds',(){final b=Board.defaults(true);expect(b.put(const Tile('a','date',0,0,1,1)),isNull);expect(b.put(const Tile('a','date',8,0,1,1)),isNull);});
 test('move and resize persist',(){final b=Board.defaults(true);final n=b.put(b.tiles.last.change(y:2))!;expect(Board.restore(n.encode(),true).tiles.last.y,2);});
 test('invalid storage falls back',(){expect(Board.restore('bad',false).tiles.length,2);});
 test('empty layout round trip',(){expect(Board.restore('[]',false).tiles,isEmpty);});
}
