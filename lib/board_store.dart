import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'layout.dart';
import 'panel_stack.dart';
import 'timer_cards.dart';

class BoardStore {
  BoardStore(this.prefs);
  final SharedPreferences prefs;
  List<String> get ids {
    final stored=prefs.get('dashboard_ids');
    if(stored is List){
      final ids=stored.whereType<String>().where((id)=>id.isNotEmpty).toSet().toList();
      if(ids.isNotEmpty)return ids;
    }
    final recovered=<String>{};
    if(prefs.containsKey('board_true') || prefs.containsKey('board_false'))recovered.add('default');
    final pattern=RegExp(r'^board_(.+)_(true|false)$');
    for(final key in prefs.getKeys().toList()..sort()){
      final match=pattern.firstMatch(key);
      if(match!=null)recovered.add(match.group(1)!);
    }
    return recovered.isEmpty?['default']:recovered.toList();
  }
  String get active {
    final stored=prefs.get('active_dashboard'), panels=ids;
    return stored is String && panels.contains(stored)?stored:panels.first;
  }
  String key(String id, bool wide) => id == 'default' ? 'board_$wide' : 'board_${id}_$wide';
  Board load(String id,bool wide) => Board.restore(prefs.getString(key(id,wide)),wide);
  /// 2-panel stacks for a dashboard. Stored stacks win; otherwise they
  /// are derived from the existing wide board so upgrades keep every
  /// card (and its content/style ids) without rewriting stored boards.
  PanelStacks loadStacks(String id) =>
      PanelStacks.decode(prefs.getString('panel_stacks_$id')) ??
      PanelStacks.fromBoard(load(id,true),wide:true);
  Future<void> saveStacks(String id,PanelStacks stacks) =>
      prefs.setString('panel_stacks_$id',stacks.encode());
  static const templates = {'desk':'데스크','planner':'플래너','focus':'포커스','sleep':'수면'};
  // New panels use the confirmed navy/black (or light) theme background,
  // not a wallpaper. Stored walls on existing panels are preserved.
  static const walls = <String,String>{};
  Future<void> initialize() async {
    if (prefs.getBool('intro_seen') == true) {
      // Upgrades never see onboarding again.
      if (prefs.getBool('onboarding_seen') != true) await prefs.setBool('onboarding_seen', true);
      return;
    }
    final pending = prefs.getBool('initializing_panels') == true;
    final existing = prefs.getKeys().any((k) => k.startsWith('board_') || k.startsWith('content_') || k == 'dashboard_ids');
    if (existing && !pending) await prefs.setBool('onboarding_seen', true);
    if (pending || !existing) {
      await prefs.setBool('initializing_panels', true);
      for (final entry in {'default':'deskStart','planner':'planner','focus':'focus'}.entries) {
        await _writeTemplate(entry.key, entry.value);
      }
      await prefs.setStringList('dashboard_ids', ['default','planner','focus']);
    }
    await prefs.setBool('intro_seen', true);
    await prefs.remove('initializing_panels');
  }
  Future<void> _writeTemplate(String id, String template) async {
    for (final wide in [false,true]) {
      final base = template == 'empty' ? Board(wide?40:20,wide?20:40,[],desk:true) : Board.preset(wide,template);
      final tiles = [for (final t in base.tiles) Tile('${id}_${t.id}',t.kind,t.x,t.y,t.w,t.h)];
      await prefs.setString(key(id,wide),Board(base.cols,base.rows,tiles,desk:base.desk).encode());
    }
    await prefs.setString('board_template_$id',template);
    await prefs.setString('board_name_$id', templates[template == 'deskStart' ? 'desk' : template] ?? '새 패널');
    await prefs.setString('board_wall_$id',walls[template] ?? 'none');
    await saveStacks(id,PanelStacks.fromBoard(load(id,true),wide:true));
    // Confirmed faces for newly seeded panels only.
    const navy = 4279309855; // 0xff11161f card surface
    Future<void> style(String tile, String design) => prefs.setString(
        'content_style_${id}_preset_$tile',
        '{"design":"$design","color":$navy,"opacity":100}');
    if (template=='deskStart' || template=='desk') {
      await style('clock','light');
      await style('agenda','next');
      await style('weather','current');
      await style('battery','bar');
      await style('timer','flip');
    }
    if (template=='planner') {
      await style('agenda','next');
      await style('memo','line');
      await style('tasks','list');
    }
    if (template=='focus') {
      await style('timer','ring');
      await style('tasks','single');
      await style('agenda','next');
    }
  }
  Future<void> create({String template='desk', String? copy}) async {
    final existingIds=ids;
    final id=DateTime.now().microsecondsSinceEpoch.toString();
    if(copy == null) {
      await _writeTemplate(id,template);
    } else {
      final copied = <String>{};
      for(final wide in [false,true]) {
        final b=load(copy,wide);
        final tiles=<Tile>[];
        for(final t in b.tiles) {
          final tid='${id}_${t.id}';
          tiles.add(Tile(tid,t.kind,t.x,t.y,t.w,t.h));
          if(copied.add(t.id)) {
            for(final prefix in ['content_','content_style_']) {
              final value=prefs.getString('$prefix${t.id}');
              final copiedValue = prefix=='content_style_' ? value : copiedTimerContent(t.kind,value);
              if(copiedValue!=null) await prefs.setString('$prefix$tid',copiedValue);
            }
          }
        }
        await prefs.setString(key(id,wide),Board(b.cols,b.rows,tiles,desk:b.desk).encode());
      }
      for(final prefix in ['board_wall_','board_template_','board_photo_']) {
        final value=prefs.getString('$prefix$copy');
        if(value!=null) await prefs.setString('$prefix$id',value);
      }
      final appearance=prefs.getString('board_set_$copy');
      if(appearance!=null){
        final data=jsonDecode(appearance) as Map;
        final inputs=data['inputs'];
        if(inputs is Map) data['inputs']={for(final e in inputs.entries) '${id}_${e.key}':e.value};
        await prefs.setString('board_set_$id',jsonEncode(data));
      }
      final stacks=loadStacks(copy);
      PanelCard remap(PanelCard c)=>PanelCard('${id}_${c.id}',c.kind,size:c.size);
      await saveStacks(id,stacks.copyWith(
        first:[for(final c in stacks.first) remap(c)],
        second:[for(final c in stacks.second) remap(c)]));
      await prefs.setString('board_name_$id','${name(copy)} 복사본');
    }
    await prefs.setStringList('dashboard_ids',[...existingIds,id]);
    await select(id);
  }
  Future<void> move(String id,int offset) async {
    final order=ids.toList();
    final from=order.indexOf(id),to=from+offset;
    if(from<0 || to<0 || to>=order.length)return;
    order.removeAt(from);
    order.insert(to,id);
    await prefs.setStringList('dashboard_ids',order);
  }
  Future<void> select(String id) async {if(ids.contains(id)) await prefs.setString('active_dashboard',id);}
  String name(String id) => prefs.getString('board_name_$id') ?? 'Dashboard ${ids.indexOf(id)+1}';
  Future<void> rename(String id,String value) async {
    final label=value.trim();
    if(!ids.contains(id)||label.isEmpty||label.length>40) throw ArgumentError('Invalid name');
    if(!await prefs.setString('board_name_$id',label)) throw StateError('Save failed');
  }
  Future<void> delete(String id) async {
    final remaining=ids.where((x)=>x!=id).toList();
    if(!ids.contains(id)||remaining.isEmpty) throw StateError('Cannot delete dashboard');
    if(active==id) await select(remaining.first);
    if(!await prefs.setStringList('dashboard_ids',remaining)) throw StateError('Save failed');
    for(final wide in [false,true]) {await prefs.remove(key(id,wide));}
    for(final prefix in ['board_name_','board_template_','board_wall_','board_set_','board_photo_','panel_stacks_','panel_rules_']) {await prefs.remove('$prefix$id');}
    for(final key in ['standby_day','standby_night']) {
      if(prefs.getString(key)==id || (id=='default' && key=='standby_day' && !prefs.containsKey(key))) await prefs.setString(key,'');
    }
  }
  bool allowed(String k)=>['standby_enabled','standby_idle','standby_day','standby_night','standby_private','charge_auto_show','charge_auto_exit','always_on_mode'].contains(k)||k.startsWith('board_')||k.startsWith('panel_stacks_')||k.startsWith('panel_rules_')||k.startsWith('content_')||['dashboard_ids','active_dashboard','skin','theme_mode','accent_theme','dock_orientation','onboarding_template','night','awake','brightness','low_power','burnin','custom_skin','theme_preset','photo_dim','focus_stats','steps_baseline'].contains(k);
  String export({bool includePersonal=false}) {
    final settings=<String,dynamic>{};
    final visibleTiles={for(final id in ids) ...{for(final wide in [false,true]) for(final t in load(id,wide).tiles) t.id, for(final c in [...loadStacks(id).first,...loadStacks(id).second]) c.id}};
    for(final k in prefs.getKeys().where(allowed)) {
      if(k.startsWith('board_photo_') && !includePersonal)continue;
      // Focus history and the steps baseline are personal records:
      // only in a personal backup, like card contents.
      if((k=='focus_stats' || k=='steps_baseline') && !includePersonal)continue;
      if(k.startsWith('content_') && !k.startsWith('content_style_') &&
          (!includePersonal || !visibleTiles.contains(k.substring('content_'.length)))) continue;
      if(k=='custom_skin' && !includePersonal) {
        final skin=jsonDecode(prefs.getString(k)!) as Map;
        skin.remove('photo');
        settings[k]=jsonEncode(skin);
      } else {settings[k]=prefs.get(k);}
    }
    return jsonEncode({'version':1,'settings':settings});
  }
  Future<void> restore(String raw) async {
    final root=jsonDecode(raw);
    if(root is! Map || root['version']!=1 || root['settings'] is! Map) throw const FormatException('Invalid backup');
    final data=Map<String,dynamic>.from(root['settings'] as Map);
    for(final e in data.entries){
      if(!allowed(e.key)) throw const FormatException('Unknown setting');
      final v=e.value;
      if(e.key=='dashboard_ids'){if(v is! List || v.isEmpty || v.any((x)=>x is! String || x.isEmpty) || v.toSet().length!=v.length) throw const FormatException('Invalid dashboards');}
      else if(e.key=='standby_idle' && !['0','1','5','15'].contains(v)){throw const FormatException('Invalid standby delay');}
      else if(e.key=='dock_orientation' && !['auto','landscape','portrait'].contains(v)){throw const FormatException('Invalid dock orientation');}
      else if(e.key=='brightness'){if(v is! num || v<0.05 || v>1) throw const FormatException('Invalid brightness');}
      else if(e.key=='photo_dim'){if(v is! num || v<0 || v>0.85) throw const FormatException('Invalid photo dim');}
      else if(['night','awake','burnin','low_power','standby_enabled','standby_private','charge_auto_show','charge_auto_exit','always_on_mode'].contains(e.key)){if(v is! bool) throw const FormatException('Invalid flag');}
      else if(v is! String) {throw const FormatException('Invalid value');}
    }
    final previous={for(final k in prefs.getKeys().where(allowed)) k:prefs.get(k)};
    try {await _apply(data);} catch (_) {await _apply(Map<String,dynamic>.from(previous));rethrow;}
  }
  Future<void> _apply(Map<String,dynamic> data) async {
    for(final k in prefs.getKeys().where(allowed).toList()){if(!await prefs.remove(k))throw StateError('Remove failed');}
    for(final e in data.entries){final v=e.value; final bool ok;
      if(v is String){ok=await prefs.setString(e.key,v);}else if(v is bool){ok=await prefs.setBool(e.key,v);}else if(v is num){ok=await prefs.setDouble(e.key,v.toDouble());}else{ok=await prefs.setStringList(e.key,List<String>.from(v as List));}
      if(!ok)throw StateError('Save failed');
    }
  }
}
