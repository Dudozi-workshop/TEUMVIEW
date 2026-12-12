import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:teumview/board_store.dart';
import 'package:teumview/layout.dart';
void main(){
 test('fresh start persists the desk starter; normal launch preserves edits',() async {
   SharedPreferences.setMockInitialValues({});
   final prefs = await SharedPreferences.getInstance();
   final store = BoardStore(prefs);
   await store.initialize();
   expect(store.active, 'default');
   for (final wide in [false, true]) {
     final board = store.load('default', wide);
     expect(board.tiles.map((tile) => tile.kind), ['clock', 'weather', 'battery', 'agenda', 'timer']);
     expect(board.tiles.every(board.fits), isTrue);
   }
   final board = store.load('default', false);
   final moved = board.put(board.tiles[1].change(x: 0))!;
   await prefs.setString(store.key('default', false), moved.encode());
   final reopened = BoardStore(prefs);
   await reopened.initialize();
   expect(reopened.load('default', false).encode(), moved.encode());
 });
 test('a pre-existing dashboard is not rewritten on startup',() async {
   final original = Board.preset(false, 'desk').encode();
   SharedPreferences.setMockInitialValues({'board_false': original});
   final prefs = await SharedPreferences.getInstance();
   await BoardStore(prefs).initialize();
   expect(prefs.getString('board_false'), original);
 });
 test('rename and delete preserve remaining board and reject last deletion',() async {
 SharedPreferences.setMockInitialValues({});final p=await SharedPreferences.getInstance();final s=BoardStore(p);
 await s.create();final id=s.active;await s.rename(id,'Desk');expect(s.name(id),'Desk');
 await s.delete(id);expect(s.active,'default');expect(s.ids,['default']);
 await expectLater(s.delete('default'),throwsStateError);
 });
 test('new dashboard has isolated tile ids and preserves legacy board',() async {
 SharedPreferences.setMockInitialValues({});final p=await SharedPreferences.getInstance();final s=BoardStore(p);await s.create();expect(s.ids.length,2);expect(s.load(s.active,true).tiles.first.id,isNot(s.load('default',true).tiles.first.id));
 });
 test('backup round trip and invalid version rejection',() async {
 SharedPreferences.setMockInitialValues({'skin':'dark'});final p=await SharedPreferences.getInstance();final s=BoardStore(p);final backup=s.export();await p.setString('skin','light');await s.restore(backup);expect(p.getString('skin'),'dark');await expectLater(s.restore('{"version":2}'),throwsFormatException);expect(p.getString('skin'),'dark');
 });
}
