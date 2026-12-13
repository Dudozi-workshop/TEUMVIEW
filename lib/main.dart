import 'dart:convert';
import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'file_backup.dart';
import 'dart:async';
import 'package:screen_brightness/screen_brightness.dart';
import 'dart:io';
import 'custom_skin.dart';
import 'onboarding.dart';
import 'skin.dart';
export 'skin.dart' show Skin, SkinMode, AccentTheme;
import 'layout.dart';
import 'panel_display.dart';
import 'panel_stack.dart';
import 'panel_appearance.dart';
import 'focus_timer.dart';
import 'timer_cards.dart';
import 'desk_cards.dart';
import 'desk_style_sheet.dart';
import 'tile_frame.dart';
import 'board_store.dart';
import 'display_policy.dart';
import 'execution_modes.dart';
import 'package:battery_plus/battery_plus.dart';
import 'dashboard_content.dart';
import 'calendar_widgets.dart';
import 'google_calendar_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs = await SharedPreferences.getInstance();
  if (WidgetsBinding.instance.platformDispatcher.defaultRouteName == '/standby') {
    final store=BoardStore(prefs);
    if(standbyTarget(store,DateTime.now().hour)==null){
      await standbyChannel.invokeMethod<void>('dismiss');
      return;
    }
    unawaited(CalendarService.instance.refreshDeviceQuietly(prefs));
    runApp(MaterialApp(debugShowCheckedModeBanner:false,theme:ThemeData.dark(),
      home:const SizedBox.shrink(),
      onGenerateInitialRoutes:(_)=>[MaterialPageRoute<void>(settings:const RouteSettings(name:'/standby'),
        builder:(_)=>Scaffold(body:PanelDisplay(store:store,standby:true)))]));
    return;
  }
  await BoardStore(prefs).initialize();
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  // OAuth failures must not prevent the offline dashboard from starting.
  if(CalendarService.instance.device(prefs)){unawaited(CalendarService.instance.refreshDeviceQuietly(prefs));}
  else if(CalendarService.instance.selected(prefs).isNotEmpty){
    unawaited(CalendarService.instance.initialize().catchError((Object e){debugPrint('Calendar init unavailable: $e');}));
  }
  runApp(Teumview(prefs: prefs));
}



class Teumview extends StatefulWidget {
  const Teumview({super.key, required this.prefs});
  final SharedPreferences prefs;
  @override
  State<Teumview> createState() => _TeumviewState();
}

class _TeumviewState extends State<Teumview> with WidgetsBindingObserver {
  late SkinMode mode = SkinMode.fromStored(widget.prefs.getString('theme_mode'), legacySkin: widget.prefs.getString('skin'));
  late AccentTheme accentTheme = AccentTheme.fromStored(widget.prefs.getString('accent_theme'), legacySkin: widget.prefs.getString('skin'));
  late bool oled = widget.prefs.getString('skin') == 'oled';
  late bool onboardingDone = widget.prefs.getBool('onboarding_seen') == true;
  late bool night = widget.prefs.getBool('night') ?? false;
  Timer? nightTimer;
  late CustomSkin custom=CustomSkin.decode(widget.prefs.getString('custom_skin')); 
  int revision=0;
  late double? brightness=widget.prefs.getDouble('brightness');
  late bool lowPower=widget.prefs.getBool('low_power')??false;
  Future<void> applyBrightness() async {
    try {
      final value=effectiveBrightness(brightness,dimming:dimming);
      if(value==null){await ScreenBrightness.instance.resetApplicationScreenBrightness();}
      else {await ScreenBrightness.instance.setApplicationScreenBrightness(value.clamp(0.05,1.0).toDouble());}
    } catch(e) {debugPrint('Brightness unavailable: $e');}
  }

  late final store=BoardStore(widget.prefs);
  late bool burnin=widget.prefs.getBool('burnin')??false;
  late bool awake = widget.prefs.getBool('awake') ?? false;
  late ExecutionSettings execution=ExecutionSettings.fromPrefs(widget.prefs);
  bool get effectiveAwake=>execution.keepAwake(awake);
  bool get effectiveBurnin=>execution.pixelShift(burnin);
  bool get effectiveNight=>execution.nightDim(night);
  bool get dimming=>nightDimActive(DateTime.now(),enabled:effectiveNight);
  void reloadExecution(){
    setState(()=>execution=ExecutionSettings.fromPrefs(widget.prefs));
    WakelockPlus.toggle(enable:effectiveAwake);
    applyBrightness();
  }
  @override
  void initState() { super.initState(); WidgetsBinding.instance.addObserver(this); applyBrightness(); WakelockPlus.toggle(enable: effectiveAwake); var wasDimming=dimming; nightTimer=Timer.periodic(const Duration(minutes:1),(_){if(!mounted)return; if(dimming!=wasDimming){wasDimming=dimming;applyBrightness();} if(effectiveNight)setState((){});}); }
  @override void dispose(){WidgetsBinding.instance.removeObserver(this);nightTimer?.cancel();super.dispose();}
  @override void didChangePlatformBrightness(){if(mounted&&mode==SkinMode.auto)setState((){});}
  void setMode(SkinMode value){setState(()=>mode=value);widget.prefs.setString('theme_mode',value.name);if(value!=SkinMode.auto)widget.prefs.setString('skin',value==SkinMode.dark&&oled?'oled':value.name);}
  void setAccent(AccentTheme value){setState(()=>accentTheme=value);widget.prefs.setString('accent_theme',value.id);}
  Future<void> applyOnboarding(OnboardingResult result) async {
    await widget.prefs.setString('onboarding_template',result.template);
    await widget.prefs.setString('dock_orientation',result.dock);
    await widget.prefs.setBool('awake',result.awake);
    await widget.prefs.setBool('onboarding_seen',true);
    if(!onboardingDone&&result.template=='work'&&store.ids.contains('planner'))await store.select('planner');
    if(!mounted)return;
    setState((){awake=result.awake;onboardingDone=true;revision++;});
    WakelockPlus.toggle(enable:effectiveAwake);
  }
  @override
  Widget build(BuildContext context) {
    final isNightActive=effectiveNight&&isNight(DateTime.now().hour,22,7);
    final effective=isNightActive?const CustomSkin():custom;
    final base=isNightActive?SkinStyle.resolve('oled'):SkinStyle.forMode(mode,accentTheme,systemBrightness:WidgetsBinding.instance.platformDispatcher.platformBrightness,oled:oled);
    final style = effective.apply(base);
    final surface = style.surface;
    return MaterialApp(debugShowCheckedModeBanner: false, theme: style.theme().copyWith(textTheme:style.theme().textTheme.apply(fontFamily:effective.font=='system'?null:effective.font)), builder:(context,child)=>MediaQuery(data:MediaQuery.of(context).copyWith(textScaler:TextScaler.linear(effective.scale)),child:child!), home: !onboardingDone ? Builder(builder: (context) => OnboardingPage(prefs: widget.prefs, initialAccent: accentTheme, initialMode: mode, initialAwake: awake, onAccentChanged: setAccent, onModeChanged: setMode, onFinished: applyOnboarding)) : Builder(builder: (context) => Dashboard(key:ValueKey(revision), prefs: widget.prefs, surface: surface.withValues(alpha: style.cardOpacity), radius:style.radius, photo:effective.photo, blackout:isNightActive, burnin:effectiveBurnin, lowPower:lowPower, onSettings: () => showModalBottomSheet<void>(context: context, builder: (context) => StatefulBuilder(builder: (context, update) => SafeArea(child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [const ListTile(title: Text('설정',style:TextStyle(fontSize:22,fontWeight:FontWeight.w600))),const SettingsSection('디스플레이'),
SwitchListTile(title:const Text('저전력 모드'),subtitle:const Text('시계 갱신을 분 단위로 변경'),value:lowPower,onChanged:(v){setState(()=>lowPower=v);update((){});widget.prefs.setBool('low_power',v);}),
ListTile(title:Text(brightness==null?'시스템 밝기':'화면 밝기 ${(brightness!*100).round()}%'),subtitle:Slider(min:0.05,max:1,value:brightness??0.5,onChanged:(v){setState(()=>brightness=v);update((){});},onChangeEnd:(v)async{await widget.prefs.setDouble('brightness',v);await applyBrightness();}),trailing:IconButton(tooltip:'시스템 밝기 복원',icon:const Icon(Icons.restart_alt),onPressed:()async{setState(()=>brightness=null);update((){});await widget.prefs.remove('brightness');await applyBrightness();})), const SettingsSection('스킨'),ListTile(title:const Text('사용자 스킨'),onTap:()async{final result=await showModalBottomSheet<CustomSkin>(context:context,isScrollControlled:true,builder:(_)=>CustomSkinEditor(initial:custom));if(result!=null&&mounted){await widget.prefs.setString('custom_skin',result.encode());if(mounted)setState(()=>custom=result);}}), const SettingsSection('화면 보호'),ListTile(leading:const Icon(Icons.bedtime_outlined),title:const Text('충전·대기 화면'),onTap:()=>Navigator.push(context,MaterialPageRoute(builder:(_)=>StandbySettings(store:store,onChanged:reloadExecution)))),SwitchListTile(title:const Text('번인 완화 위치 이동'),value:burnin,onChanged:(v){setState(()=>burnin=v);update((){});widget.prefs.setBool('burnin',v);}), const SettingsSection('외부 연동'),ListTile(title:const Text('Google Calendar'),subtitle:const Text('읽기 전용 · 일정 연동'),onTap:()=>Navigator.push(context,MaterialPageRoute(builder:(_)=>CalendarSettingsPage(prefs:widget.prefs)))), const SettingsSection('데이터 관리'),ListTile(title:const Text('백업 파일 저장'),onTap:()async{try{final personal=await showDialog<bool>(context:context,builder:(ctx)=>SimpleDialog(title:const Text('백업할 항목'),children:[
 SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,false),child:const Text('구성·디자인만 저장')),
 SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,true),child:const Text('개인 작성 내용과 사진도 포함'))]));
 if(personal==null)return;
 final raw=await FileBackup(store).export(includePersonal:personal);await FilePicker.platform.saveFile(fileName:'teumview_backup.json',type:FileType.custom,allowedExtensions:['json'],bytes:Uint8List.fromList(utf8.encode(raw)));}catch(_){if(context.mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('백업 실패')));}}), ListTile(title:const Text('백업 파일 복원'),onTap:()async{final confirmed=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('현재 설정을 덮어쓸까요?'),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('취소')),TextButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('복원'))]));if(confirmed!=true||!context.mounted)return;try{final result=await FilePicker.platform.pickFiles(type:FileType.custom,allowedExtensions:['json']);if(result==null)return;final path=result.files.single.path;if(path==null)throw const FormatException();final file=File(path);if(await file.length()>FileBackup.maxBytes*2)throw const FormatException();await FileBackup(store).restore(await file.readAsString());if(!mounted)return;setState((){revision++;brightness=widget.prefs.getDouble('brightness');lowPower=widget.prefs.getBool('low_power')??false;custom=CustomSkin.decode(widget.prefs.getString('custom_skin'));mode=SkinMode.fromStored(widget.prefs.getString('theme_mode'),legacySkin:widget.prefs.getString('skin'));accentTheme=AccentTheme.fromStored(widget.prefs.getString('accent_theme'),legacySkin:widget.prefs.getString('skin'));oled=widget.prefs.getString('skin')=='oled';night=widget.prefs.getBool('night')??false;awake=widget.prefs.getBool('awake')??false;burnin=widget.prefs.getBool('burnin')??false;execution=ExecutionSettings.fromPrefs(widget.prefs);});await applyBrightness();WakelockPlus.toggle(enable:effectiveAwake);if(context.mounted)Navigator.pop(context);}catch(_){if(context.mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('복원 실패')));}}), const SettingsSection('화면 모드'),RadioGroup<SkinMode>(groupValue: mode, onChanged: (value) { if (value == null) return; setMode(value); update(() {}); }, child: Column(mainAxisSize: MainAxisSize.min, children: [for (final option in SkinMode.values) RadioListTile<SkinMode>(title: Text(option.label), secondary: SkinPreview(style: SkinStyle.forMode(option, accentTheme, systemBrightness: WidgetsBinding.instance.platformDispatcher.platformBrightness, oled: oled)), value: option)])), SwitchListTile(title: const Text('OLED 블랙'), subtitle: const Text('다크 모드에서 배경을 완전한 검정으로'), value: oled, onChanged: (value) { setState(() => oled = value); update(() {}); widget.prefs.setString('skin', value ? 'oled' : (mode == SkinMode.light ? 'light' : 'dark')); }), const SettingsSection('포인트 색상'),RadioGroup<AccentTheme>(groupValue: accentTheme, onChanged: (value) { if (value == null) return; setAccent(value); update(() {}); }, child: Column(mainAxisSize: MainAxisSize.min, children: [for (final option in AccentTheme.values) RadioListTile<AccentTheme>(title: Text(option.label), secondary: CircleAvatar(radius: 10, backgroundColor: option.color), value: option)])), ListTile(leading: const Icon(Icons.restart_alt), title: const Text('온보딩 다시 보기'), onTap: () async { final result = await Navigator.push<OnboardingResult>(context, MaterialPageRoute(builder: (_) => OnboardingPage(prefs: widget.prefs, initialAccent: accentTheme, initialMode: mode, initialAwake: awake, onAccentChanged: setAccent, onModeChanged: setMode))); if (result != null && mounted) { await applyOnboarding(result); update(() {}); } }),
const SettingsSection('화면 유지'),SwitchListTile(title: const Text('야간 OLED 모드 (22:00–07:00)'),value:night,onChanged:(value){setState(()=>night=value);update((){});widget.prefs.setBool('night',value);}), SwitchListTile(title: const Text('화면 항상 켜기'), value: awake, onChanged: (value) { setState(() => awake = value); update(() {}); widget.prefs.setBool('awake', value); WakelockPlus.toggle(enable: effectiveAwake); })]))))))));
  }
}

class Dashboard extends StatefulWidget {
  const Dashboard({super.key, required this.prefs, required this.surface, required this.onSettings, required this.burnin,required this.lowPower,required this.radius,required this.photo,this.blackout=false});
  final SharedPreferences prefs;
  final Color surface;
  final double radius;
  final String? photo;
  final VoidCallback onSettings;
  final bool burnin,lowPower,blackout;
  @override
  State<Dashboard> createState()=>_DashboardState();
}
class _DashboardState extends State<Dashboard> with WidgetsBindingObserver {
  Timer? dotsTimer;
  StreamSubscription<BatteryState>? batterySub;
  bool? charging;
  double travel=0;
  bool dots=false,standby=false,foreground=true;
  DateTime touched=DateTime.now();
  void resetIdle(){touched=DateTime.now();}
  @override void didChangeAppLifecycleState(AppLifecycleState state){
    foreground=state==AppLifecycleState.resumed;
    if(CalendarService.instance.device(widget.prefs)){
      if(foreground){unawaited(CalendarService.instance.refreshDeviceQuietly(widget.prefs));}
      else{CalendarService.instance.hideDeviceEvents();}
    }
    resetIdle();
    if(!foreground && standby && mounted)setState(()=>standby=false);
  }
  Future<void> swipe(int offset) async {
    final ids=store.ids;
    if(editing || ids.length<2)return;
    final next=ids[(ids.indexOf(active)+offset)%ids.length];
    await switchBoard(next);
    if(!mounted)return;
    dotsTimer?.cancel();
    setState(()=>dots=true);
    dotsTimer=Timer(const Duration(milliseconds:950),(){if(mounted)setState(()=>dots=false);});
  }
  Future<void> newPanel()async {
    final choice=await showModalBottomSheet<String>(context:context,builder:(ctx)=>SafeArea(child:ListView(shrinkWrap:true,children:[
      for(final e in {...BoardStore.templates,'empty':'빈 패널'}.entries) ListTile(title:Text(e.value),onTap:()=>Navigator.pop(ctx,e.key))])));
    if(choice!=null && mounted){await store.create(template:choice);if(mounted)await switchBoard(store.active);}
  }
  Future<void> wallPicker()async {
    final panel=active;
    final value=await showModalBottomSheet<String>(context:context,builder:(ctx)=>SafeArea(child:ListView(shrinkWrap:true,children:[
      ListTile(leading:const Icon(Icons.add_photo_alternate_outlined),title:const Text('내 사진'),onTap:()=>Navigator.pop(ctx,'photo')),
      ListTile(leading:const Icon(Icons.palette_outlined),title:const Text('테마 배경'),subtitle:const Text('라이트·다크 기본 배경'),onTap:()=>Navigator.pop(ctx,'none')),
      ListTile(leading:Image.asset('assets/desk/dusk.jpg',width:64,fit:BoxFit.cover),title:Text(wallpapers['dusk']!.$1),onTap:()=>Navigator.pop(ctx,'dusk'))])));
    if(value==null || !mounted)return;
    try{
      if(value=='photo'){
        final picked=await ImagePicker().pickImage(source:ImageSource.gallery);
        if(picked==null || !mounted)return;
        final dir=await getApplicationDocumentsDirectory();
        final file=await File(picked.path).copy('${dir.path}/photo_wall_${DateTime.now().microsecondsSinceEpoch}');
        await widget.prefs.setString('board_photo_$panel',file.path);
      }else{
        await widget.prefs.setString('board_wall_$panel',value);
        await widget.prefs.remove('board_photo_$panel');
        // Choosing a background explicitly replaces any legacy panel set.
        await widget.prefs.remove('board_set_$panel');
      }
      if(mounted)setState((){});
    }catch(_){if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('배경 사진을 저장하지 못했어요.')));}

  }
  late final store=BoardStore(widget.prefs);
  late String active=store.active;
  late final boards=<bool,Board>{for(final wide in [false,true]) wide:store.load(active,wide)};
  late PanelStacks stacks=store.loadStacks(active);
  Future<void> switchBoard(String id) async {await store.select(id);if(!mounted)return;setState((){active=id;stacks=store.loadStacks(id);selected=null;preview=null;for(final wide in [false,true]){boards[wide]=store.load(id,wide);undo[wide]!.clear();redo[wide]!.clear();}initialLayouts..clear()..addAll(boards);originalStyles.clear();});}
  Future<void> renameBoard() async {
    String value=store.name(active);
    final result=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(title:const Text('대시보드 이름 변경'),content:TextFormField(initialValue:value,maxLength:40,onChanged:(v)=>value=v),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('취소')),TextButton(onPressed:()=>Navigator.pop(ctx,value),child:const Text('저장'))]));
    if(result==null||result.trim().isEmpty||!mounted)return;
    await store.rename(active,result);if(mounted)setState((){});
  }
  Future<void> deleteBoard() async {
    final id=active;
    final yes=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:Text('${store.name(id)}을(를) 삭제할까요?'),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('취소')),TextButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('삭제'))]));
    if(yes!=true||!mounted)return;
    await store.delete(id);if(mounted)await switchBoard(store.active);
  }
  final undo=<bool,List<Board>>{false:[],true:[]};
  final redo=<bool,List<Board>>{false:[],true:[]};
  final initialLayouts=<bool,Board>{};
  final originalStyles=<String,String?>{};
  void beginEdit([String? id]){
    if(!editing){
      initialLayouts.clear();
      initialLayouts.addAll(boards);
      originalStyles.clear();
    }
    setState((){editing=true;selected=id;});
  }
  Future<void> cancelEdit()async{
    final panel=active;
    final originals=Map<String,String?>.of(originalStyles);
    for(final e in initialLayouts.entries){
      if(boards[e.key]?.encode()!=e.value.encode())await widget.prefs.setString(store.key(panel,e.key),e.value.encode());
    }
    for(final e in originals.entries){
      if(e.value==null){await widget.prefs.remove(e.key);}else{await widget.prefs.setString(e.key,e.value!);}
    }
    if(!mounted || panel!=active)return;
    boards.addAll(initialLayouts);
    finishEditing();
  }
  bool editing=false;
  Tile? preview;
  String? selected;
  DateTime now=DateTime.now();
  Timer? timer;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if(widget.prefs.getBool('intro_seen')!=true){
      store.initialize().then((_){if(mounted)switchBoard(store.active);});
    }
    // In-app charge handling: the screensaver covers the locked/idle
    // case; while the app is open, charge start enters the standby
    // panel and unplugging leaves it, per the execution settings.
    try {
      batterySub = Battery().onBatteryStateChanged.listen((state) {
        final nowCharging = state == BatteryState.charging ||
            state == BatteryState.connectedNotCharging;
        final wasCharging = charging;
        charging = nowCharging;
        if (!mounted || wasCharging == null || wasCharging == nowCharging) {
          return;
        }
        final settings = ExecutionSettings.fromPrefs(widget.prefs);
        if (shouldShowOnCharge(
                standbyEnabled:
                    widget.prefs.getBool('standby_enabled') == true,
                settings: settings,
                charging: nowCharging) &&
            foreground &&
            !editing &&
            standbyTarget(store, DateTime.now().hour) != null) {
          setState(() => standby = true);
        } else if (shouldExitOnDisconnect(
                settings: settings,
                wasCharging: wasCharging,
                charging: nowCharging) &&
            standby) {
          resetIdle();
          setState(() => standby = false);
        }
      }, onError: (_) {});
    } catch (_) {}
    timer = Timer.periodic(const Duration(seconds: 1), (_) {
      final next = DateTime.now();
      final minutes=int.tryParse(widget.prefs.getString('standby_idle')??'5')??5;
      final running=boards.values.expand((b)=>b.tiles).any((t){
        final raw=widget.prefs.getString('content_${t.id}')??'';
        return switch(t.kind){
          'timer'=>FocusClock(raw).end>next.millisecondsSinceEpoch,
          'quickTimer'=>QuickTimerState.parse(raw).end>next.millisecondsSinceEpoch,
          'stopwatch'=>StopwatchState.parse(raw).running,
          _=>false,
        };
      });
      if(!foreground || editing || running || ModalRoute.of(context)?.isCurrent!=true)resetIdle();
      if(minutes>0 && next.difference(touched).inMinutes>=minutes && widget.prefs.getBool('standby_enabled')==true){
        final elsewhere=store.ids.where((id)=>id!=active).any((id)=>[false,true].any((wide)=>store.load(id,wide).tiles.any((t)=>t.kind=='timer' && FocusClock(widget.prefs.getString('content_${t.id}')??'').end>next.millisecondsSinceEpoch)));
        if(elsewhere)resetIdle();
      }
      if(!standby && minutes>0 && next.difference(touched).inMinutes>=minutes && standbyTarget(store,next.hour)!=null){
        setState(()=>standby=true);
      }
      if (running || !widget.lowPower || next.minute != now.minute ||
          next.hour != now.hour || next.day != now.day) {
        setState(() => now = next);
      }
    });
  }

  Future<void> chooseTemplate({bool firstRun = false}) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => SafeArea(child: ListView(
        padding: const EdgeInsets.only(bottom: 8),
        shrinkWrap: true,
        children: [
          ListTile(
            title: Text(firstRun ? '어떤 대시보드로 시작할까요?' : '추천 템플릿'),
            subtitle: Text(firstRun ? '카드를 길게 누르면 언제든 편집할 수 있어요.' : '현재 방향의 배치를 바꿉니다. 실행 취소할 수 있어요.'),
          ),
          for (final (key, label, icon) in const [
            ('desk', '데스크', Icons.schedule),
            ('planner', '플래너', Icons.event_note),
            ('focus','포커스',Icons.timer_outlined),
            ('photo', '사진 중심', Icons.photo_outlined),
          ])
            ListTile(
              leading: Icon(icon),
              title: Text(label),
              subtitle: Text(Board.preset(false, key).tiles.map((t) => widgetLabels[t.kind]!).join(' · ')),
              onTap: () => Navigator.pop(ctx, key),
            ),
          if (firstRun) TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('기본 시계로 시작'),
          ),
        ],
      )),
    );
    if (choice == null || !mounted) return;
    final size = MediaQuery.sizeOf(context);
    final padding = MediaQuery.paddingOf(context);
    final wide = size.width - padding.horizontal > size.height - padding.vertical;
    final prefix = '${active}_${DateTime.now().microsecondsSinceEpoch}';
    void apply(bool orientation) {
      final preset = Board.preset(orientation, choice);
      commit(orientation, Board(preset.cols, preset.rows, [
        for (final t in preset.tiles) Tile('${prefix}_${t.id}', t.kind,t.x,t.y,t.w,t.h),
      ],desk:preset.desk));
    }
    apply(wide);
    if(choice=='desk' && (firstRun || !widget.prefs.containsKey(store.key(active,!wide))))apply(!wide);
    setState(() {
      editing = !(firstRun && choice=='desk');
      selected = null;
      preview = null;
    });
  }

  @override
  void dispose(){WidgetsBinding.instance.removeObserver(this);dotsTimer?.cancel();timer?.cancel();batterySub?.cancel();super.dispose();}
  void save(bool wide,Board b){setState(()=>boards[wide]=b);widget.prefs.setString(store.key(active,wide),b.encode());}
  void commit(bool wide,Board? b){if(b!=null&&b.encode()==boards[wide]!.encode())return;if(b==null){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('배치 공간이 부족하거나 다른 위젯과 겹칩니다.'),duration:Duration(seconds:1)));return;}undo[wide]!.add(boards[wide]!);redo[wide]!.clear();save(wide,b);}
  void history(bool wide,bool back){final from=(back?undo:redo)[wide]!;final to=(back?redo:undo)[wide]!;if(from.isEmpty)return;to.add(boards[wide]!);save(wide,from.removeLast());}
  void add(bool wide,String kind){final b=boards[wide]!;for(var y=0;y<b.rows;y++){for(var x=0;x<b.cols;x++){final t=Tile(DateTime.now().microsecondsSinceEpoch.toString(),kind,x,y,b.desk?8:2,b.desk?5:2);final next=b.put(t);if(next!=null){commit(wide,next);return;}}}ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('위젯을 추가할 공간이 없습니다.')));}
  /// Duplicate the selected card into the first free slot, copying its
  /// content and style. Undo restores the previous board.
  void duplicateTile(bool wide, Tile tile) {
    final b = boards[wide]!;
    final id = DateTime.now().microsecondsSinceEpoch.toString();
    for (var y = 0; y < b.rows; y++) {
      for (var x = 0; x < b.cols; x++) {
        final copy = Tile(id, tile.kind, x, y, tile.w, tile.h);
        final next = b.put(copy);
        if (next != null) {
          for (final prefix in ['content_', 'content_style_']) {
            final raw = widget.prefs.getString('$prefix${tile.id}');
            final value = prefix == 'content_style_'
                ? raw
                : copiedTimerContent(tile.kind, raw);
            if (value != null) widget.prefs.setString('$prefix$id', value);
          }
          commit(wide, next);
          setState(() => selected = id);
          return;
        }
      }
    }
    ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('복제할 공간이 없습니다.')));
  }
  /// Hide = remove from this panel; 실행 취소 brings it back. Content and
  /// style keys are kept so undo restores the card as it was.
  void hideTile(bool wide, Tile tile) {
    commit(wide, boards[wide]!.remove(tile.id));
    setState(() => selected = null);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text('${widgetLabels[tile.kind] ?? tile.kind} 카드를 숨겼어요.'),
      action: SnackBarAction(label: '실행 취소', onPressed: () => history(wide, true)),
    ));
  }
  void finishEditing() {
    setState(() {
      editing = false;
      selected = null;
      preview = null;
      for (final history in [...undo.values, ...redo.values]) {
        history.clear();
      }
    });
  }

  String styleKey(Tile t)=>'content_style_${t.id}';
  DeskStyle? readStyle(Tile t,bool desk) {
    if(!deskDesigns.containsKey(t.kind))return null;
    final raw=widget.prefs.getString(styleKey(t));
    return desk || raw!=null || PanelAppearance(store,active).saved.isNotEmpty ? PanelAppearance(store,active).face(t.id,t.kind) : null;
  }
  String? get panelPhoto=>widget.prefs.getString('board_photo_$active')??
      (widget.prefs.containsKey('board_set_$active')||widget.prefs.containsKey('board_wall_$active')?null:widget.photo);
  Color backdrop(BuildContext context,bool desk)=>widget.blackout?Colors.black:panelPhoto!=null?const Color(0xff505050):
      (wallpapers[panelWall(store,active,desk)]?.$2??Theme.of(context).scaffoldBackgroundColor);
  Future<void> customize(Tile tile,bool desk)async {
    final wall=backdrop(context,desk);
    final result=await showModalBottomSheet<DeskStyle>(context:context,isScrollControlled:true,useSafeArea:true,
      builder:(ctx)=>ConstrainedBox(constraints:BoxConstraints(maxHeight:MediaQuery.sizeOf(ctx).height*.92),
        child:DeskStyleSheet(kind:tile.kind,wall:wall,initial:PanelAppearance(store,active).face(tile.id,tile.kind),
          previewPanel:(style)=>Navigator.push(ctx,MaterialPageRoute(builder:(_)=>Scaffold(appBar:AppBar(title:Text(store.name(active))),body:SafeArea(child:PanelDisplay(store:store,id:active,cardId:tile.id,cardStyle:style))))),
          preview:(style)=>DashboardContent(tile:tile,prefs:widget.prefs,now:DateTime.now(),editing:true,deskStyle:style,deskInk:style.inkOn(wall)))));
    if(result==null||!mounted)return;
    originalStyles.putIfAbsent(styleKey(tile),()=>widget.prefs.getString(styleKey(tile)));
    final ok=await widget.prefs.setString(styleKey(tile),result.encode());
    if(!mounted)return;
    setState((){});
    if(!ok)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('카드 디자인을 저장하지 못했어요.')));
  }
  void saveStacks(PanelStacks value){setState(()=>stacks=value);store.saveStacks(active,value);}
  Future<void> editStacks()async{
    await showModalBottomSheet<void>(context:context,isScrollControlled:true,useSafeArea:true,
      builder:(ctx)=>StatefulBuilder(builder:(ctx,update)=>FractionallySizedBox(heightFactor:.92,
        child:PanelStackEditor(stacks:stacks,labels:widgetLabels,
          onChanged:(value){saveStacks(value);update((){});},
          onAdd:(panel)async{
            final kind=await showModalBottomSheet<String>(context:ctx,isScrollControlled:true,builder:(_)=>const WidgetPicker());
            if(kind==null)return null;
            final id=DateTime.now().microsecondsSinceEpoch.toString();
            // Keep a grid tile too so legacy editing/backup see the card.
            for(final wide in [false,true]){
              final b=boards[wide]!;
              outer:
              for(var y=0;y<b.rows;y++){for(var x=0;x<b.cols;x++){
                final next=b.put(Tile(id,kind,x,y,b.desk?8:2,b.desk?5:2));
                if(next!=null){boards[wide]=next;widget.prefs.setString(store.key(active,wide),next.encode());break outer;}
              }}
            }
            return PanelCard(id,kind);
          }))));
    if(mounted)setState((){});
  }
  Widget stackCard(PanelCard card){
    final tile=Tile(card.id,card.kind,0,0,1,1);
    final style=deskDesigns.containsKey(card.kind)?PanelAppearance(store,active).face(card.id,card.kind):null;
    final brightness=Theme.of(context).brightness;
    final ink=style?.inkFor(brightness,backdrop(context,true));
    final face=DashboardContent(key:ValueKey(card.id),tile:tile,prefs:widget.prefs,now:now,editing:false,deskStyle:style,deskInk:ink);
    final themed=style==null?face:Theme(data:Theme.of(context).copyWith(brightness:(ink?.computeLuminance()??0)>.5?Brightness.dark:Brightness.light),child:face);
    return GestureDetector(onLongPress:()=>beginEdit(card.id),child:themed);
  }
  Widget frame(Tile t,Board board,bool wide,double cw,double ch){
    final style=readStyle(t,board.desk);
    final brightness=Theme.of(context).brightness;
    final face=DashboardContent(key:ValueKey(t.id),tile:t,prefs:widget.prefs,now:now,editing:editing||standby,
      deskStyle:style,deskInk:style?.inkFor(brightness,backdrop(context,board.desk)));
    final offset = DeskStarterGeometry.cardOffset(
      starter: board.desk && active == 'default' &&
          widget.prefs.getString('board_template_$active') == 'deskStart',
      wide: wide, kind: t.kind, studio: style?.design == 'studio', editing: editing,
    );
    return Positioned(key:ValueKey(t.id),left:t.x*cw,top:t.y*ch,width:t.w*cw,height:t.h*ch,
      child:Padding(padding:EdgeInsets.only(top:offset),
      child:TileFrame(editing:editing,selected:selected==t.id,surface:style?.surfaceOn(brightness)??widget.surface,
        radius:16,content:style==null?face:Theme(data:Theme.of(context).copyWith(brightness:style.inkFor(brightness,backdrop(context,board.desk)).computeLuminance()>.5?Brightness.dark:Brightness.light),child:face),
        select:()=>beginEdit(t.id),
        preview:(delta,edge)=>setState(()=>preview=delta==null?null:dragTile(t,delta,cw,ch,edge)),
        commit:(delta,edge)=>commit(wide,boards[wide]!.put(dragTile(t,delta,cw,ch,edge))))));
  }

  @override
  Widget build(BuildContext context) => PopScope<void>(
    canPop: !editing && !standby,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop && standby){resetIdle();setState(()=>standby=false);}else if (!didPop && editing) finishEditing();
    },
    child: Scaffold(body:Listener(onPointerDown:(_)=>resetIdle(),onPointerMove:(_)=>resetIdle(),child:Stack(fit:StackFit.expand,children:[if(panelPhoto!=null&&!widget.blackout) Image.file(File(panelPhoto!),fit:BoxFit.cover,errorBuilder:(_,__,___)=>const SizedBox.shrink()),if(panelPhoto!=null&&!widget.blackout) const ColoredBox(color:Color(0x55000000)),SafeArea(child:LayoutBuilder(builder:(context,outer){
    final wide=outer.maxWidth>outer.maxHeight;
    final b=boards[wide]!;
    final wall=panelWall(store,active,b.desk);
    final current=b.tiles.where((t)=>t.id==selected).firstOrNull;
    final starter = b.desk && active == 'default' &&
        widget.prefs.getString('board_template_$active') == 'deskStart';
    final gridInsets = DeskStarterGeometry.gridInsets(
      starter: starter, wide: wide, height: outer.maxHeight, editing: editing,
      drift: widget.burnin && !editing ? now.minute % 3 * 2.0 : 0,
    );
    return Stack(fit:StackFit.expand,children:[
      if(wall!=null&&panelPhoto==null&&!widget.blackout)Image.asset('assets/desk/$wall.jpg',fit:BoxFit.cover),
      Column(children:[if(editing) SingleChildScrollView(scrollDirection:Axis.horizontal,child:Material(color:Theme.of(context).colorScheme.surface,child:Row(children:[
      TextButton(onPressed:finishEditing,child:const Text('완료')),
      TextButton.icon(onPressed:editStacks,icon:const Icon(Icons.view_column_outlined,size:18),label:const Text('패널 구성')),
      IconButton(onPressed:cancelEdit,tooltip:'편집 취소',icon:const Icon(Icons.close)),
      if(current!=null&&deskDesigns.containsKey(current.kind))IconButton(tooltip:'카드 꾸미기',onPressed:()=>customize(current,b.desk),icon:const Icon(Icons.palette_outlined)),
      if(current!=null)IconButton(tooltip:'위젯 삭제',onPressed:()=>commit(wide,b.remove(current.id)),icon:const Icon(Icons.delete_outline)),
      IconButton(tooltip:'실행 취소',onPressed:undo[wide]!.isEmpty?null:()=>history(wide,true),icon:const Icon(Icons.undo)),
      IconButton(tooltip:'다시 실행',onPressed:redo[wide]!.isEmpty?null:()=>history(wide,false),icon:const Icon(Icons.redo)),
      IconButton(tooltip:'위젯 추가',onPressed:() async {final kind=await showModalBottomSheet<String>(context:context,isScrollControlled:true,builder:(_)=>const WidgetPicker());if(kind!=null&&mounted)add(wide,kind);},icon:const Icon(Icons.add)),
      PopupMenuButton<String>(tooltip:'대시보드',onSelected:(id)async{if(id=='rename'){await renameBoard();}else if(id=='delete'){await deleteBoard();}else if(id=='+'){await newPanel();}else if(id=='copy'){await store.create(copy:active);await switchBoard(store.active);}else if(id=='prev'||id=='next'){await store.move(active,id=='prev'?-1:1);if(mounted)setState((){});}else if(id=='wall'){await wallPicker();}else{await switchBoard(id);}},itemBuilder:(_)=>[for(final id in store.ids) PopupMenuItem(value:id,child:Text('${store.name(id)}${id==active?" ✓":""}')),const PopupMenuItem(value:'+',child:Text('새 대시보드')),const PopupMenuItem(value:'copy',child:Text('패널 복제')),const PopupMenuItem(value:'wall',child:Text('패널 배경')),if(store.ids.first!=active)const PopupMenuItem(value:'prev',child:Text('앞으로 이동')),if(store.ids.last!=active)const PopupMenuItem(value:'next',child:Text('뒤로 이동')),const PopupMenuItem(value:'rename',child:Text('이름 변경')),if(store.ids.length>1)const PopupMenuItem(value:'delete',child:Text('삭제'))],icon:const Icon(Icons.dashboard_customize)),
      IconButton(tooltip:'설정',onPressed:widget.onSettings,icon:const Icon(Icons.settings)),
      IconButton(tooltip:'추천 템플릿', icon:const Icon(Icons.space_dashboard_outlined), onPressed:() => chooseTemplate()),
      IconButton(tooltip:'배치 초기화',onPressed:(){
        final template=widget.prefs.getString('board_template_$active');
        final base=template=='empty'?Board(b.cols,b.rows,[],desk:b.desk):b.desk?Board.preset(wide,template??'desk'):Board.defaults(wide);
        final tiles=base.tiles.map((t){
          final existing=b.tiles.where((v)=>v.kind==t.kind).firstOrNull;
          final id=b.desk?(existing?.id??'${active}_${t.id}'):(active=='default'?t.id:'${active}_${t.id}');
          return Tile(id,t.kind,t.x,t.y,t.w,t.h);
        }).toList();
        commit(wide,Board(base.cols,base.rows,tiles,desk:base.desk));
      },icon:const Icon(Icons.restart_alt)),
    ]))),Expanded(child:!editing?GestureDetector(behavior:HitTestBehavior.opaque,
        onHorizontalDragStart:(_)=>travel=0,
        onHorizontalDragUpdate:(d)=>travel+=d.delta.dx,
        onHorizontalDragEnd:(d){final v=d.primaryVelocity??0;if(travel.abs()>44 || v.abs()>320)swipe((travel.abs()>44?travel:v)<0?1:-1);},
        onLongPress:()=>beginEdit(),
        child:Padding(padding:const EdgeInsets.only(bottom:52),child:PanelStackView(stacks:stacks,cardBuilder:stackCard,
          shift:widget.burnin?pixelShiftOffset(now):Offset.zero,
          onIndexChanged:(panel,index)=>saveStacks(stacks.withIndex(panel,index)))))
      :Padding(padding:gridInsets,child:LayoutBuilder(builder:(context,c){
      final cw=c.maxWidth/b.cols,ch=c.maxHeight/b.rows;
      return GestureDetector(behavior:HitTestBehavior.opaque,
        onHorizontalDragStart:editing?null:(_)=>travel=0,
        onHorizontalDragUpdate:editing?null:(d)=>travel+=d.delta.dx,
        onHorizontalDragEnd:editing?null:(d){final v=d.primaryVelocity??0;if(travel.abs()>44 || v.abs()>320)swipe((travel.abs()>44?travel:v)<0?1:-1);},
        onLongPress:()=>beginEdit(),child:Stack(fit:StackFit.expand,children:[
        if(editing) for(var y=0;y<b.rows;y+=b.desk?4:1)for(var x=0;x<b.cols;x+=b.desk?4:1) Positioned(left:x*cw,top:y*ch,width:cw*(b.desk?4:1),height:ch*(b.desk?4:1),child:IgnorePointer(child:Container(margin:const EdgeInsets.all(2),decoration:BoxDecoration(border:Border.all(color:Theme.of(context).dividerColor.withAlpha(60)))))),
        for(final t in b.tiles) frame(t,b,wide,cw,ch),
        if(editing&&preview!=null&&preview!.w>0&&preview!.h>0) Positioned(left:preview!.x*cw,top:preview!.y*ch,width:preview!.w*cw,height:preview!.h*ch,child:IgnorePointer(child:Container(decoration:BoxDecoration(color:(b.fits(preview!)?Theme.of(context).colorScheme.primary:Theme.of(context).colorScheme.error).withAlpha(45),border:Border.all(color:b.fits(preview!)?Theme.of(context).colorScheme.primary:Theme.of(context).colorScheme.error,width:2)))))
      ]));
    }))),
      if(editing) Material(color:Theme.of(context).colorScheme.surface,child:Column(mainAxisSize:MainAxisSize.min,children:[
        if(current!=null) SingleChildScrollView(scrollDirection:Axis.horizontal,child:Row(children:[
          const SizedBox(width:8),
          Text(widgetLabels[current.kind]??current.kind,style:Theme.of(context).textTheme.labelLarge),
          const SizedBox(width:8),
          if(deskDesigns.containsKey(current.kind)) TextButton.icon(onPressed:()=>customize(current,b.desk),icon:const Icon(Icons.palette_outlined,size:18),label:const Text('설정')),
          TextButton.icon(onPressed:()=>duplicateTile(wide,current),icon:const Icon(Icons.copy_outlined,size:18),label:const Text('복제')),
          TextButton.icon(onPressed:()=>hideTile(wide,current),icon:const Icon(Icons.visibility_off_outlined,size:18),label:const Text('숨기기')),
          TextButton.icon(onPressed:(){commit(wide,b.remove(current.id));setState(()=>selected=null);},icon:const Icon(Icons.delete_outline,size:18),label:const Text('삭제')),
          const SizedBox(width:8),
        ])),
        SizedBox(height:72,child:ListView(scrollDirection:Axis.horizontal,padding:const EdgeInsets.symmetric(horizontal:8,vertical:6),children:[
          for(final kind in widgetKinds) Padding(padding:const EdgeInsets.only(right:8),child:InkWell(
            borderRadius:BorderRadius.circular(16),
            onTap:()=>add(wide,kind),
            child:Container(width:76,decoration:BoxDecoration(
              color:Theme.of(context).colorScheme.surface,
              borderRadius:BorderRadius.circular(16),
              border:Border.all(color:Theme.of(context).colorScheme.onSurface.withAlpha(18))),
              child:Column(mainAxisAlignment:MainAxisAlignment.center,children:[
                Icon(WidgetPicker.icons[kind]??Icons.widgets_outlined,size:20,color:Theme.of(context).colorScheme.primary),
                const SizedBox(height:4),
                Text(widgetLabels[kind]??kind,maxLines:1,overflow:TextOverflow.ellipsis,style:Theme.of(context).textTheme.labelSmall),
              ])))),
        ])),
      ])),
    ]),
      if (!editing && !standby)
        Positioned(
          left: 10,
          bottom: 4,
          child: TextButton.icon(
            onPressed: () => beginEdit(),
            icon: const Icon(Icons.edit_outlined, size: 17),
            label: const Text('편집'),
            style: TextButton.styleFrom(
              minimumSize: const Size(76, 48),
              backgroundColor: wall == 'dusk' ? const Color(0xff22332b) : Theme.of(context).colorScheme.surface,
              foregroundColor: wall == 'dusk' ? const Color(0xffd5e6d9) : Theme.of(context).colorScheme.onSurface,
            ),
          ),
        ),
      if(dots && !editing)Align(alignment:Alignment.bottomCenter,child:IgnorePointer(child:Padding(padding:const EdgeInsets.only(bottom:6),child:Row(mainAxisSize:MainAxisSize.min,children:[for(final id in store.ids)Container(width:7,height:7,margin:const EdgeInsets.all(3),decoration:BoxDecoration(shape:BoxShape.circle,color:id==active?Theme.of(context).colorScheme.primary:Theme.of(context).colorScheme.onSurface.withAlpha(90)))])))),
      if(standby)GestureDetector(behavior:HitTestBehavior.opaque,onTap:(){resetIdle();setState(()=>standby=false);},child:PanelDisplay(store:store,standby:true)),
    ]);
  }))]))));
}
class WidgetPicker extends StatelessWidget {
  const WidgetPicker({super.key});
  static const icons = <String, IconData>{
    'timer': Icons.timer_outlined, 'quickTimer': Icons.hourglass_bottom, 'stopwatch': Icons.timer_outlined, 'clock': Icons.schedule, 'date': Icons.today, 'weather': Icons.wb_sunny_outlined,
    'calendar': Icons.calendar_month, 'agenda': Icons.event_note, 'tasks': Icons.checklist,
    'memo': Icons.notes, 'battery': Icons.battery_full, 'dday': Icons.flag_outlined,
    'photo': Icons.image_outlined, 'music':Icons.music_note_outlined, 'favorite':Icons.apps,'contact':Icons.contact_phone_outlined,'notifications':Icons.notifications_outlined,'worldClock':Icons.public,
  };
  static const samples = <String, String>{
    'timer':'25:00','quickTimer':'3분 · 5분 · 10분','stopwatch':'00:00.00','clock':'09:41', 'date':'11월 26일', 'weather':'18° · 맑음',
    'calendar':'월 화 수 목 금', 'agenda':'09:00 일정', 'tasks':'할 일 2/4',
    'memo':'오늘의 메모', 'battery':'85%', 'dday':'D-7', 'photo':'갤러리 사진', 'music':'현재 재생 중','favorite':'앱 바로가기','contact':'연락처','notifications':'최근 알림','worldClock':'London',
  };
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(child: FractionallySizedBox(heightFactor: 0.8, child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(padding: const EdgeInsets.fromLTRB(20,16,12,12), child: Row(children:[
          Expanded(child: Text('위젯 추가', style: theme.textTheme.titleLarge)),
          IconButton(tooltip:'닫기',onPressed:()=>Navigator.pop(context),icon:const Icon(Icons.close)),
        ])),
        Expanded(child: GridView.builder(
          padding: const EdgeInsets.fromLTRB(16,0,16,16),
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent:200,mainAxisExtent:124,crossAxisSpacing:10,mainAxisSpacing:10),
          itemCount: widgetKinds.length,
          itemBuilder:(context,index){
            final kind=widgetKinds.elementAt(index);
            return Material(color:theme.colorScheme.surface,borderRadius:BorderRadius.circular(16),clipBehavior:Clip.antiAlias,
              child:InkWell(onTap:()=>Navigator.pop(context,kind),child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                Icon(icons[kind]??Icons.widgets_outlined,size:20,color:theme.colorScheme.primary),
                const Spacer(),
                FittedBox(fit:BoxFit.scaleDown,child:Text(samples[kind]??'',style:theme.textTheme.titleLarge)),
                const SizedBox(height:4),
                Text(widgetLabels[kind]??kind,style:theme.textTheme.labelMedium),
              ]))));
          },
        )),
      ],
    )));
  }
}

class SettingsSection extends StatelessWidget {
  const SettingsSection(this.label,{super.key});
  final String label;
  @override
  Widget build(BuildContext context)=>Padding(padding:const EdgeInsets.fromLTRB(16,20,16,6),child:Align(alignment:Alignment.centerLeft,child:Text(label,style:Theme.of(context).textTheme.labelLarge?.copyWith(color:Theme.of(context).colorScheme.primary,fontWeight:FontWeight.w600))));
}

class SkinDemo extends StatelessWidget {
  const SkinDemo({super.key, required this.style});

  final SkinStyle style;

  @override
  Widget build(BuildContext context) {
    final theme = style.theme();
    return Theme(
      data: theme,
      child: Scaffold(
        appBar: AppBar(title: Text(style.label), backgroundColor: style.background),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('미리보기 · 샘플 데이터', style: theme.textTheme.labelMedium),
                const SizedBox(height: 8),
                Expanded(child: LayoutBuilder(builder: (_, bounds) {
                  final clock = _tile('월요일', '09:41', 64);
                  final details = Column(children: [
                    Expanded(child: Row(children: [
                      Expanded(child: _tile('날씨', '18°', 32)),
                      const SizedBox(width: 8),
                      Expanded(child: _tile('디데이', 'D-7', 32)),
                    ])),
                    const SizedBox(height: 8),
                    Expanded(child: _tile('오늘의 일정', '09:00  미팅', 24)),
                  ]);
                  if (bounds.maxWidth > bounds.maxHeight) {
                    return Row(children: [
                      Expanded(child: clock),
                      const SizedBox(width: 8),
                      Expanded(child: details),
                    ]);
                  }
                  return Column(children: [
                    Expanded(flex: 3, child: clock),
                    const SizedBox(height: 8),
                    Expanded(flex: 4, child: details),
                  ]);
                })),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _tile(String label, String value, double size) => Container(
    alignment: Alignment.center,
    padding: const EdgeInsets.all(10),
    decoration: BoxDecoration(
      color: style.surface.withValues(alpha: style.cardOpacity),
      borderRadius: BorderRadius.circular(style.radius),
    ),
    child: FittedBox(
      fit: BoxFit.scaleDown,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text(label, style: TextStyle(color: style.brightness == Brightness.light ? Colors.black54 : style.accent)),
        Text(value, style: TextStyle(fontSize: size)),
      ]),
    ),
  );
}
