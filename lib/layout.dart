import 'dart:convert';

/// All kinds that may exist in saved boards. Legacy kinds stay
/// renderable so pruning the picker never breaks a saved panel.
const widgetKinds = ['clock','date','weather','calendar','agenda','tasks','memo','battery','dday','photo','timer','quickTimer','stopwatch','music','favorite','contact','notifications','worldClock','alarm','sun','steps','focusStats','quote','moon','air','countdown','breathing','ambientSound','aiStatus','webhook','action','pcStatus'];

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
    // Confirmed 2026-12-12 layouts. These only seed new/default panels;
    // stored boards are never rearranged.
    if (kind == 'deskStart' || kind == 'desk') {
      return wide
          ? Board(40, 20, const [
              Tile('preset_clock', 'clock', 1, 1, 19, 12),
              Tile('preset_weather', 'weather', 21, 11, 18, 8),
              Tile('preset_battery', 'battery', 1, 14, 9, 5),
              Tile('preset_agenda', 'agenda', 21, 1, 18, 9),
              Tile('preset_timer', 'timer', 11, 14, 9, 5),
            ], desk: true)
          : Board(20, 40, const [
              Tile('preset_clock', 'clock', 1, 1, 18, 11),
              Tile('preset_weather', 'weather', 1, 13, 9, 5),
              Tile('preset_battery', 'battery', 10, 13, 9, 5),
              Tile('preset_agenda', 'agenda', 1, 19, 18, 9),
              Tile('preset_timer', 'timer', 1, 29, 18, 9),
            ], desk: true);
    }
    if (kind == 'planner') {
      return wide
          ? Board(40, 20, const [
              Tile('preset_agenda', 'agenda', 1, 1, 22, 11),
              Tile('preset_memo', 'memo', 1, 13, 22, 6),
              Tile('preset_tasks', 'tasks', 24, 1, 15, 18),
            ], desk: true)
          : Board(20, 40, const [
              Tile('preset_agenda', 'agenda', 1, 1, 18, 14),
              Tile('preset_memo', 'memo', 1, 16, 18, 7),
              Tile('preset_tasks', 'tasks', 1, 24, 18, 15),
            ], desk: true);
    }
    if (kind == 'focus') {
      return wide
          ? Board(40, 20, const [
              Tile('preset_timer', 'timer', 1, 1, 22, 18),
              Tile('preset_tasks', 'tasks', 24, 1, 15, 12),
              Tile('preset_agenda', 'agenda', 24, 14, 15, 5),
            ], desk: true)
          : Board(20, 40, const [
              Tile('preset_timer', 'timer', 1, 1, 18, 18),
              Tile('preset_tasks', 'tasks', 1, 20, 18, 11),
              Tile('preset_agenda', 'agenda', 1, 32, 18, 6),
            ], desk: true);
    }
    if (kind == 'sleep') {
      return wide
          ? Board(40, 20, const [
              Tile('preset_clock', 'clock', 1, 2, 22, 16),
              Tile('preset_battery', 'battery', 24, 2, 15, 16),
            ], desk: true)
          : Board(20, 40, const [
              Tile('preset_clock', 'clock', 1, 2, 18, 16),
              Tile('preset_battery', 'battery', 1, 20, 18, 16),
            ], desk: true);
    }
    final kinds = switch(kind) {
      'work' => ['clock','agenda','tasks','memo'],
      'photo' => ['photo','clock','date','dday'],
      _ => <String>[],
    };
    if(kinds.isEmpty) return defaults(wide);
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

/// Kinds offered for new cards. The 2026-12-26 prune to 18 kinds
/// was partly reversed the same day at the owner's request: AI
/// approval (aiStatus), date, dday, favorite, contact, breathing,
/// ambientSound, stopwatch, worldClock, steps, focusStats and moon
/// are offered again. Only the developer plumbing cards (webhook,
/// pcStatus) stay out of the picker. Saved cards still render via
/// [widgetKinds] either way.
const legacyWidgetKinds = [
  'webhook','pcStatus',
];
const pickerWidgetKinds = [
  'clock','date','weather','calendar','agenda','tasks','memo','battery',
  'dday','photo','timer','quickTimer','stopwatch','music','favorite',
  'contact','notifications','worldClock','alarm','sun','steps',
  'focusStats','quote','moon','air','countdown','breathing',
  'ambientSound','aiStatus','action',
];
