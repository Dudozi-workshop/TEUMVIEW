import 'dart:convert';

const widgetKinds = ['clock','date','weather','calendar','agenda','tasks','memo','battery','dday','photo','timer','music','favorite','contact','notifications','worldClock'];

class Tile {
  const Tile(this.id, this.kind, this.x, this.y, this.w, this.h);
  final String id, kind;
  final int x,y,w,h;
  Tile change({int? x,int? y,int? w,int? h}) => Tile(id,kind,x??this.x,y??this.y,w??this.w,h??this.h);
  bool overlaps(Tile b) => x < b.x+b.w && x+w > b.x && y < b.y+b.h && y+h > b.y;
  Map<String,dynamic> toJson()=>{'id':id,'kind':kind,'x':x,'y':y,'w':w,'h':h};
  factory Tile.fromJson(Map<String,dynamic> m)=>Tile(m['id'] as String,m['kind'] as String,m['x'] as int,m['y'] as int,m['w'] as int,m['h'] as int);
}
class Board {
  Board(this.cols,this.rows,List<Tile> tiles,{this.desk = false}): tiles=List.unmodifiable(tiles);
  final int cols,rows;
  final bool desk;
  final List<Tile> tiles;
  bool fits(Tile t)=>t.x>=0 && t.y>=0 && t.w>0 && t.h>0 && t.x+t.w<=cols && t.y+t.h<=rows && !tiles.any((b)=>b.id!=t.id && b.overlaps(t));
  Board? put(Tile t)=>fits(t)?Board(cols,rows,[...tiles.where((b)=>b.id!=t.id),t],desk:desk):null;
  Board remove(String id)=>Board(cols,rows,tiles.where((t)=>t.id!=id).toList(),desk:desk);
  String encode() {
    final items = tiles.map((t) => t.toJson()).toList();
    return jsonEncode(desk ? {'template':'desk','tiles':items} : items);
  }
  static Board defaults(bool wide)=>wide?Board(8,4,const [Tile('clock','clock',0,0,5,4),Tile('date','date',5,0,3,2)]):Board(4,8,const [Tile('clock','clock',0,0,4,4),Tile('date','date',0,4,4,2)]);
  static Board preset(bool wide, String kind) {
    if (kind == 'deskStart') {
      return wide
          ? Board(40, 20, const [
              Tile('preset_clock', 'clock', 1, 1, 20, 16),
              Tile('preset_agenda', 'agenda', 22, 1, 17, 8),
              Tile('preset_timer', 'timer', 22, 10, 17, 7),
            ], desk: true)
          : Board(20, 40, const [
              Tile('preset_clock', 'clock', 1, 4, 18, 12),
              Tile('preset_agenda', 'agenda', 1, 16, 18, 9),
              Tile('preset_timer', 'timer', 1, 25, 18, 10),
            ], desk: true);
    }
    if (['planner','focus','sleep'].contains(kind)) {
      final entries = switch (kind) {
        'planner' => ['agenda','tasks','memo'],
        'focus' => ['timer','tasks'],
        _ => ['clock','battery'],
      };
      final tiles = <Tile>[];
      for (final (i, face) in entries.indexed) {
        final rect = wide
            ? (i == 0 ? [1, 2, 22, 16] : [24, 2 + (i-1)*9, 15, entries.length == 2 ? 16 : 7])
            : (i == 0 ? [1, 2, 18, 16] : [1, 20 + (i-1)*10, 18, entries.length == 2 ? 16 : 9]);
        tiles.add(Tile('preset_$face', face, rect[0], rect[1], rect[2], rect[3]));
      }
      return Board(wide ? 40 : 20, wide ? 20 : 40, tiles, desk: true);
    }
    final kinds = switch(kind) {
      'work' => ['clock','agenda','tasks','memo'],
      'desk' => ['clock','weather','battery','calendar'],
      'photo' => ['photo','clock','date','dday'],
      _ => <String>[],
    };
    if(kinds.isEmpty) return defaults(wide);
    if (kind == 'desk') {
      return wide ? Board(40, 20, const [
        Tile('preset_clock', 'clock', 1, 1, 20, 11),
        Tile('preset_weather', 'weather', 2, 13, 9, 5),
        Tile('preset_battery', 'battery', 12, 13, 9, 5),
        Tile('preset_calendar', 'calendar', 23, 2, 15, 16),
      ],desk:true) : Board(20, 40, const [
        Tile('preset_clock', 'clock', 1, 3, 18, 10),
        Tile('preset_weather', 'weather', 1, 15, 9, 4),
        Tile('preset_battery', 'battery', 11, 15, 8, 4),
        Tile('preset_calendar', 'calendar', 1, 20, 18, 14),
      ],desk:true);
    }
    return Board(wide?8:4,wide?4:8,[
      for(var i=0;i<kinds.length;i++)
        Tile('preset_${kinds[i]}',kinds[i],wide?(i%2)*4:0,wide?(i~/2)*2:i*2,4,2),
    ]);
  }
  static Board restore(String? raw,bool wide){
    final fallback=defaults(wide);
    if(raw==null)return fallback;
    try {
      final data = jsonDecode(raw);
      final desk = data is Map && data['template'] == 'desk';
      final shape = desk ? preset(wide,'desk') : fallback;
      var b=Board(shape.cols,shape.rows,[],desk:desk);
      for(final m in (desk ? data['tiles'] : data) as List){
        final t=Tile.fromJson(m as Map<String,dynamic>);
        if(b.tiles.any((a)=>a.id==t.id)||!widgetKinds.contains(t.kind))return fallback;
        final next=b.put(t); if(next==null)return fallback; b=next;
      }
      return b;
    } catch (_) {return fallback;}
  }
}
