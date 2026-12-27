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
export 'skin.dart' show Skin, SkinMode, AccentTheme, ThemePreset;
import 'layout.dart';
import 'panel_display.dart';
import 'panel_stack.dart';
import 'panel_appearance.dart';
import 'focus_timer.dart';
import 'timer_cards.dart';
import 'desk_cards.dart';
import 'desk_style_sheet.dart';
import 'board_store.dart';
import 'display_policy.dart';
import 'execution_modes.dart';
import 'live_card.dart';
import 'companion_cards.dart';
import 'panel_rules.dart';
import 'package:battery_plus/battery_plus.dart';
import 'dashboard_content.dart';
import 'calendar_widgets.dart';
import 'google_calendar_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

/// Dock orientation chosen in onboarding/settings, applied as a real
/// orientation lock. 'auto' (and any unknown/missing value, e.g.
/// upgrades that never chose) leaves rotation to the device.
List<DeviceOrientation> dockOrientations(String? dock) => switch (dock) {
      'landscape' => const [
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ],
      'portrait' => const [
          DeviceOrientation.portraitUp,
          DeviceOrientation.portraitDown,
        ],
      _ => const [],
    };

Future<void> applyDockOrientation(String? dock) async {
  try {
    await SystemChrome.setPreferredOrientations(dockOrientations(dock));
  } catch (e) {
    // The screensaver engine has no activity to rotate; the lock
    // applies to the app itself.
    debugPrint('Orientation lock unavailable: $e');
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // A broken card must read as an honest empty state on a desk display,
  // never as Flutter's red error screen.
  ErrorWidget.builder = (details) => const ColoredBox(
        color: Colors.transparent,
        child: Center(
          child: Text('표시할 수 없어요',
              style: TextStyle(color: Color(0xff8a8f98), fontSize: 14)),
        ),
      );
  final prefs = await SharedPreferences.getInstance();
  await applyDockOrientation(prefs.getString('dock_orientation'));
  if (WidgetsBinding.instance.platformDispatcher.defaultRouteName == '/standby') {
    final store=BoardStore(prefs);
    if(standbyTarget(store,DateTime.now().hour)==null){
      await standbyChannel.invokeMethod<void>('dismiss');
      return;
    }
    unawaited(CalendarService.instance.refreshDeviceQuietly(prefs));
    final dreamStyle=SkinStyle.forMode(
      SkinMode.fromStored(prefs.getString('theme_mode'),legacySkin:prefs.getString('skin')),
      AccentTheme.fromStored(prefs.getString('accent_theme'),legacySkin:prefs.getString('skin')),
      systemBrightness:WidgetsBinding.instance.platformDispatcher.platformBrightness,
      oled:prefs.getString('skin')=='oled');
    runApp(MaterialApp(debugShowCheckedModeBanner:false,theme:dreamStyle.theme(),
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
  late double photoDim = photoDimFromStored(widget.prefs.getDouble('photo_dim'));
  late String? presetId = widget.prefs.getString('theme_preset');
  late bool onboardingDone = widget.prefs.getBool('onboarding_seen') == true;
  late String dockOrientation = widget.prefs.getString('dock_orientation') ?? 'auto';
  late bool night = widget.prefs.getBool('night') ?? false;
  Timer? nightTimer;
  Timer? brightenTimer;
  DateTime? brightenedUntil;
  late CustomSkin custom=CustomSkin.decode(widget.prefs.getString('custom_skin')); 
  int revision=0;
  late double? brightness=widget.prefs.getDouble('brightness');
  late bool lowPower=widget.prefs.getBool('low_power')??false;
  Future<void> applyBrightness() async {
    try {
      final value=effectiveBrightness(brightness,dimming:dimming,brightenedUntil:brightenedUntil);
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
  /// Night dimming only: a tap lifts brightness briefly, then the
  /// cap settles back on its own. No chrome is shown for this.
  void nightTap() {
    if (!dimming) return;
    brightenedUntil = DateTime.now().add(nightBrightenFor);
    applyBrightness();
    brightenTimer?.cancel();
    brightenTimer = Timer(nightBrightenFor, () {
      brightenedUntil = null;
      applyBrightness();
    });
  }
  @override
  void initState() { super.initState(); WidgetsBinding.instance.addObserver(this); applyBrightness(); WakelockPlus.toggle(enable: effectiveAwake); var wasDimming=dimming; nightTimer=Timer.periodic(const Duration(minutes:1),(_){if(!mounted)return; if(dimming!=wasDimming){wasDimming=dimming;applyBrightness();} if(effectiveNight)setState((){});}); }
  @override void dispose(){WidgetsBinding.instance.removeObserver(this);nightTimer?.cancel();brightenTimer?.cancel();super.dispose();}
  @override void didChangePlatformBrightness(){if(mounted&&mode==SkinMode.auto)setState((){});}
  void setMode(SkinMode value){setState((){mode=value;presetId=null;});widget.prefs.remove('theme_preset');widget.prefs.setString('theme_mode',value.name);if(value!=SkinMode.auto)widget.prefs.setString('skin',value==SkinMode.dark&&oled?'oled':value.name);}
  void setAccent(AccentTheme value){setState((){accentTheme=value;presetId=null;});widget.prefs.remove('theme_preset');widget.prefs.setString('accent_theme',value.id);}
  /// Settings path for the onboarding dock choice: auto/landscape/
  /// portrait, applied immediately as an orientation lock.
  void setDockOrientation(String value){
    setState(()=>dockOrientation=value);
    widget.prefs.setString('dock_orientation',value);
    applyDockOrientation(value);
  }
  /// Applies a theme preset as one combination: base mode, point
  /// color, and every clock card's face. Layout/content untouched.
  Future<void> applyPreset(ThemePreset preset) async {
    setMode(preset.mode);
    setAccent(preset.accent);
    setState((){oled=preset.oled;presetId=preset.id;revision++;});
    await widget.prefs.setString('theme_preset',preset.id);
    await widget.prefs.setString('skin',preset.oled?'oled':preset.mode.name);
    if(preset.background!=null){
      for(final id in store.ids){
        await widget.prefs.setString('board_wall_$id',preset.background!);
        await widget.prefs.remove('board_set_$id');
      }
    }
    for(final id in store.ids){
      final stacks=store.loadStacks(id);
      for(final card in [...stacks.first,...stacks.second]){
        if(card.kind!='clock')continue;
        final style=DeskStyle.read('clock',widget.prefs.getString('content_style_${card.id}'));
        await widget.prefs.setString('content_style_${card.id}',style.copyWith(design:preset.clockDesign).encode());
      }
    }
    if(mounted)setState(()=>revision++);
  }
  Future<void> applyOnboarding(OnboardingResult result) async {
    await widget.prefs.setString('onboarding_template',result.template);
    await widget.prefs.setString('dock_orientation',result.dock);
    await widget.prefs.setBool('awake',result.awake);
    await widget.prefs.setBool('onboarding_seen',true);
    if(!onboardingDone&&result.template=='work'&&store.ids.contains('planner'))await store.select('planner');
    if(!mounted)return;
    setState((){awake=result.awake;dockOrientation=result.dock;onboardingDone=true;revision++;});
    WakelockPlus.toggle(enable:effectiveAwake);
    applyDockOrientation(result.dock);
  }
  @override
  Widget build(BuildContext context) {
    final isNightActive=effectiveNight&&isNight(DateTime.now().hour,22,7);
    final effective=isNightActive?const CustomSkin():custom;
    final base=isNightActive?SkinStyle.resolve('oled'):SkinStyle.forMode(mode,accentTheme,systemBrightness:WidgetsBinding.instance.platformDispatcher.platformBrightness,oled:oled);
    final style = effective.apply(base);
    final surface = style.surface;
    return MaterialApp(debugShowCheckedModeBanner: false, theme: style.theme().copyWith(textTheme:style.theme().textTheme.apply(fontFamily:effective.font=='system'?null:effective.font)), builder:(context,child)=>MediaQuery(data:MediaQuery.of(context).copyWith(textScaler:TextScaler.linear(effective.scale)),child:child!), home: !onboardingDone ? Builder(builder: (context) => OnboardingPage(prefs: widget.prefs, initialAccent: accentTheme, initialMode: mode, initialAwake: awake, initialDock: dockOrientation, onAccentChanged: setAccent, onModeChanged: setMode, onFinished: applyOnboarding)) : Builder(builder: (context) => Dashboard(key:ValueKey(revision), onNightTap: nightTap, prefs: widget.prefs, surface: surface.withValues(alpha: style.cardOpacity), radius:style.radius, photo:effective.photo, photoDim:photoDim, blackout:isNightActive, burnin:effectiveBurnin, lowPower:lowPower, onSettings: () => showModalBottomSheet<void>(context: context, builder: (context) => StatefulBuilder(builder: (context, update) => SafeArea(child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [const ListTile(title: Text('설정',style:TextStyle(fontSize:22,fontWeight:FontWeight.w600))),const SettingsSection('디스플레이'),
const ListTile(title:Text('거치 방향'),subtitle:Text('가로·세로로 고정하면 그 방향으로만 화면이 돌아가요. 자동은 기기 방향을 따라요.')),
Padding(padding:const EdgeInsets.symmetric(horizontal:16),child:Wrap(spacing:8,runSpacing:8,children:[for(final (value,label) in const [('auto','자동'),('landscape','가로'),('portrait','세로')]) ChoiceChip(key:ValueKey('dock_$value'),label:Text(label),selected:dockOrientation==value,onSelected:(_){setDockOrientation(value);update((){});})])),
SwitchListTile(title:const Text('저전력 모드'),subtitle:const Text('시계 갱신을 분 단위로 변경'),value:lowPower,onChanged:(v){setState(()=>lowPower=v);update((){});widget.prefs.setBool('low_power',v);}),
ListTile(title:Text(brightness==null?'시스템 밝기':'화면 밝기 ${(brightness!*100).round()}%'),subtitle:Slider(min:0.05,max:1,value:brightness??0.5,onChanged:(v){setState(()=>brightness=v);update((){});},onChangeEnd:(v)async{await widget.prefs.setDouble('brightness',v);await applyBrightness();}),trailing:IconButton(tooltip:'시스템 밝기 복원',icon:const Icon(Icons.restart_alt),onPressed:()async{setState(()=>brightness=null);update((){});await widget.prefs.remove('brightness');await applyBrightness();})), ListTile(title:Text('사진 배경 어둡게 ${(photoDim*100).round()}%'),subtitle:Slider(min:0,max:0.85,value:photoDim,onChanged:(v){setState(()=>photoDim=v);update((){});},onChangeEnd:(v)=>widget.prefs.setDouble('photo_dim',v))), const SettingsSection('스킨'),ListTile(title:const Text('사용자 스킨'),onTap:()async{final result=await showModalBottomSheet<CustomSkin>(context:context,isScrollControlled:true,builder:(_)=>CustomSkinEditor(initial:custom));if(result!=null&&mounted){await widget.prefs.setString('custom_skin',result.encode());if(mounted)setState(()=>custom=result);}}), const SettingsSection('화면 보호'),ListTile(leading:const Icon(Icons.bedtime_outlined),title:const Text('충전·대기 화면'),onTap:()=>Navigator.push(context,MaterialPageRoute(builder:(_)=>StandbySettings(store:store,onChanged:reloadExecution)))),SwitchListTile(title:const Text('번인 완화 위치 이동'),value:burnin,onChanged:(v){setState(()=>burnin=v);update((){});widget.prefs.setBool('burnin',v);}), const SettingsSection('외부 연동'),ListTile(title:const Text('Google Calendar'),subtitle:const Text('읽기 전용 · 일정 연동'),onTap:()=>Navigator.push(context,MaterialPageRoute(builder:(_)=>CalendarSettingsPage(prefs:widget.prefs)))), const SettingsSection('데이터 관리'),ListTile(title:const Text('백업 파일 저장'),onTap:()async{try{final personal=await showDialog<bool>(context:context,builder:(ctx)=>SimpleDialog(title:const Text('백업할 항목'),children:[
 SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,false),child:const Text('구성·디자인만 저장')),
 SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,true),child:const Text('개인 작성 내용과 사진도 포함'))]));
 if(personal==null)return;
 final raw=await FileBackup(store).export(includePersonal:personal);await FilePicker.platform.saveFile(fileName:'teumview_backup.json',type:FileType.custom,allowedExtensions:['json'],bytes:Uint8List.fromList(utf8.encode(raw)));}catch(_){if(context.mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('백업 실패')));}}), ListTile(title:const Text('백업 파일 복원'),onTap:()async{final confirmed=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('현재 설정을 덮어쓸까요?'),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('취소')),TextButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('복원'))]));if(confirmed!=true||!context.mounted)return;try{final result=await FilePicker.platform.pickFiles(type:FileType.custom,allowedExtensions:['json']);if(result==null)return;final path=result.files.single.path;if(path==null)throw const FormatException();final file=File(path);if(await file.length()>FileBackup.maxBytes*2)throw const FormatException();await FileBackup(store).restore(await file.readAsString());if(!mounted)return;setState((){revision++;brightness=widget.prefs.getDouble('brightness');lowPower=widget.prefs.getBool('low_power')??false;custom=CustomSkin.decode(widget.prefs.getString('custom_skin'));mode=SkinMode.fromStored(widget.prefs.getString('theme_mode'),legacySkin:widget.prefs.getString('skin'));accentTheme=AccentTheme.fromStored(widget.prefs.getString('accent_theme'),legacySkin:widget.prefs.getString('skin'));oled=widget.prefs.getString('skin')=='oled';night=widget.prefs.getBool('night')??false;awake=widget.prefs.getBool('awake')??false;burnin=widget.prefs.getBool('burnin')??false;execution=ExecutionSettings.fromPrefs(widget.prefs);photoDim=photoDimFromStored(widget.prefs.getDouble('photo_dim'));presetId=widget.prefs.getString('theme_preset');dockOrientation=widget.prefs.getString('dock_orientation')??'auto';});await applyBrightness();applyDockOrientation(dockOrientation);WakelockPlus.toggle(enable:effectiveAwake);if(context.mounted)Navigator.pop(context);}catch(_){if(context.mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('복원 실패')));}}), const SettingsSection('테마 프리셋'),Padding(padding:const EdgeInsets.symmetric(horizontal:16),child:Wrap(spacing:8,runSpacing:8,children:[for(final preset in ThemePreset.presets) ChoiceChip(key:ValueKey('preset_${preset.id}'),avatar:CircleAvatar(radius:7,backgroundColor:preset.accent.color),label:Text(preset.label),selected:presetId==preset.id,onSelected:(_)async{await applyPreset(preset);update((){});})])), const SettingsSection('화면 모드'),RadioGroup<SkinMode>(groupValue: mode, onChanged: (value) { if (value == null) return; setMode(value); update(() {}); }, child: Column(mainAxisSize: MainAxisSize.min, children: [for (final option in SkinMode.values) RadioListTile<SkinMode>(title: Text(option.label), secondary: SkinPreview(style: SkinStyle.forMode(option, accentTheme, systemBrightness: WidgetsBinding.instance.platformDispatcher.platformBrightness, oled: oled)), value: option)])), SwitchListTile(title: const Text('OLED 블랙'), subtitle: const Text('다크 모드에서 배경을 완전한 검정으로'), value: oled, onChanged: (value) { setState(() => oled = value); update(() {}); widget.prefs.setString('skin', value ? 'oled' : (mode == SkinMode.light ? 'light' : 'dark')); }), const SettingsSection('포인트 색상'),RadioGroup<AccentTheme>(groupValue: accentTheme, onChanged: (value) { if (value == null) return; setAccent(value); update(() {}); }, child: Column(mainAxisSize: MainAxisSize.min, children: [for (final option in AccentTheme.values) RadioListTile<AccentTheme>(title: Text(option.label), secondary: CircleAvatar(radius: 10, backgroundColor: option.color), value: option)])), ListTile(leading: const Icon(Icons.restart_alt), title: const Text('온보딩 다시 보기'), onTap: () async { final result = await Navigator.push<OnboardingResult>(context, MaterialPageRoute(builder: (_) => OnboardingPage(prefs: widget.prefs, initialAccent: accentTheme, initialMode: mode, initialAwake: awake, initialDock: dockOrientation, onAccentChanged: setAccent, onModeChanged: setMode))); if (result != null && mounted) { await applyOnboarding(result); update(() {}); } }),
const SettingsSection('화면 유지'),SwitchListTile(title: const Text('야간 OLED 모드 (22:00–07:00)'),value:night,onChanged:(value){setState(()=>night=value);update((){});widget.prefs.setBool('night',value);}), SwitchListTile(title: const Text('화면 항상 켜기'), value: awake, onChanged: (value) { setState(() => awake = value); update(() {}); widget.prefs.setBool('awake', value); WakelockPlus.toggle(enable: effectiveAwake); })]))))))));
  }
}

class Dashboard extends StatefulWidget {
  const Dashboard({super.key, required this.prefs, required this.surface, required this.onSettings, required this.burnin,required this.lowPower,required this.radius,required this.photo,this.blackout=false,this.onNightTap,this.photoDim=photoDimDefault});
  final VoidCallback? onNightTap;
  final SharedPreferences prefs;
  final Color surface;
  final double radius;
  final String? photo;
  final double photoDim;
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
      for(final bg in AmbientBackground.values)
        ListTile(leading:SizedBox(width:64,height:40,child:ClipRRect(borderRadius:BorderRadius.circular(8),child:AmbientBackgroundView(background:bg,staticTime:0.35))),title:Text(bg.label),subtitle:Text(bg.description),onTap:()=>Navigator.pop(ctx,bg.storedId)),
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
  // Rule-based auto switching: rules override only the displayed
  // index (see panel_rules.dart); stored stacks stay the user's.
  final ruleEngine=RuleEngine();
  late List<PanelRule> panelRules=loadPanelRules(widget.prefs,active);
  RuleOutcome ruleOutcome=const RuleOutcome();
  bool rulesReceiverHeld=false;
  void syncRulesReceiver(){
    final need=panelRules.any((r)=>r.enabled&&ruleNeedsPc(r.condition));
    if(need&&!rulesReceiverHeld){rulesReceiverHeld=true;WebhookReceiver.instance.acquire(widget.prefs);}
    else if(!need&&rulesReceiverHeld){rulesReceiverHeld=false;WebhookReceiver.instance.release();}
  }
  void evaluateRules(){
    if(!mounted||editing||standby)return;
    final outcome=ruleEngine.evaluate(rules:panelRules,stacks:stacks,
      context:RuleContext.fromPrefs(widget.prefs,now:DateTime.now(),phoneCharging:charging==true),
      now:DateTime.now());
    if(!outcome.sameAs(ruleOutcome))setState(()=>ruleOutcome=outcome);
  }
  void onRuleFeed(){evaluateRules();}
  Future<void> switchBoard(String id) async {await store.select(id);if(!mounted)return;setState((){active=id;stacks=store.loadStacks(id);panelRules=loadPanelRules(widget.prefs,id);ruleEngine.reset();ruleOutcome=const RuleOutcome();selected=null;for(final wide in [false,true]){boards[wide]=store.load(id,wide);undo[wide]!.clear();redo[wide]!.clear();}initialLayouts..clear()..addAll(boards);originalStyles.clear();});syncRulesReceiver();evaluateRules();}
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
  PanelStacks? stacksSnapshot;
  String? dismissedLiveKey;
  void beginEdit([String? id]){
    if(!editing){
      initialLayouts.clear();
      initialLayouts.addAll(boards);
      originalStyles.clear();
      stacksSnapshot = stacks;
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
    if (stacksSnapshot != null) {
      stacks = stacksSnapshot!;
      store.saveStacks(active, stacks);
    }
    finishEditing();
  }
  bool editing=false;
  String? selected;
  DateTime now=DateTime.now();
  Timer? timer;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    syncRulesReceiver();
    WebhookReceiver.instance.revision.addListener(onRuleFeed);
    Battery().batteryState.then((state){if(mounted){charging=state==BatteryState.charging||state==BatteryState.connectedNotCharging;evaluateRules();}}).catchError((_){});
    WidgetsBinding.instance.addPostFrameCallback((_)=>evaluateRules());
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
        evaluateRules();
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
      evaluateRules();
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
            subtitle: Text(firstRun ? '화면을 길게 누르면 언제든 편집할 수 있어요.' : '패널 구성을 바꿉니다. 편집 취소로 되돌릴 수 있어요.'),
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
              subtitle: Text(Board.preset(false, key).tiles.map((t) => widgetLabels[t.kind] ?? t.kind).join(' · ')),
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
    // The visible surface is the stacks, so a template must replace
    // them too (derived from the wide preset, ids preserved).
    final presetBoard = Board.preset(true, choice);
    saveStacks(PanelStacks.fromBoard(
      Board(presetBoard.cols, presetBoard.rows, [
        for (final t in presetBoard.tiles)
          Tile('${prefix}_${t.id}', t.kind, t.x, t.y, t.w, t.h),
      ], desk: presetBoard.desk),
      wide: true,
    ));
    setState(() {
      editing = !(firstRun && choice=='desk');
      selected = null;
    });
  }

  @override
  void dispose(){WidgetsBinding.instance.removeObserver(this);dotsTimer?.cancel();timer?.cancel();batterySub?.cancel();WebhookReceiver.instance.revision.removeListener(onRuleFeed);if(rulesReceiverHeld)WebhookReceiver.instance.release();super.dispose();}
  void save(bool wide,Board b){setState(()=>boards[wide]=b);widget.prefs.setString(store.key(active,wide),b.encode());}
  void commit(bool wide,Board? b){if(b!=null&&b.encode()==boards[wide]!.encode())return;if(b==null){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('배치 공간이 부족하거나 다른 위젯과 겹칩니다.'),duration:Duration(seconds:1)));return;}undo[wide]!.add(boards[wide]!);redo[wide]!.clear();save(wide,b);}
  void finishEditing() {
    setState(() {
      editing = false;
      selected = null;
      for (final history in [...undo.values, ...redo.values]) {
        history.clear();
      }
    });
    evaluateRules();
  }

  String styleKey(Tile t)=>'content_style_${t.id}';
  String? get panelPhoto=>widget.prefs.getString('board_photo_$active')??
      (widget.prefs.containsKey('board_set_$active')||widget.prefs.containsKey('board_wall_$active')?null:widget.photo);
  Color backdrop(BuildContext context,bool desk)=>widget.blackout?Colors.black:panelPhoto!=null?const Color(0xff505050):
      (wallpapers[panelWall(store,active,desk)]?.$2??panelAmbient(store,active)?.wallColor??Theme.of(context).scaffoldBackgroundColor);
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
  /// Adding a card creates only a stack entry. The old code also wrote
  /// a legacy grid tile with the same id, which made the card appear
  /// twice (grid + stack) — that duplication is gone.
  Future<PanelCard?> pickCard(int panel) async {
    final kind = await showModalBottomSheet<String>(
        context: context,
        isScrollControlled: true,
        builder: (_) => const WidgetPicker());
    if (kind == null) return null;
    return PanelCard(DateTime.now().microsecondsSinceEpoch.toString(), kind);
  }
  /// Live card: a running timer or an imminent event surfaces large
  /// over the panels, reusing its existing card. Cards already
  /// visible in their panel are left alone.
  LiveCandidate? liveCandidate() {
    final shown = effectiveStacks(stacks, ruleOutcome);
    final visible = <String>{
      if (shown.first.isNotEmpty) shown.first[shown.firstIndex].id,
      if (!shown.single && shown.second.isNotEmpty)
        shown.second[shown.secondIndex].id,
    };
    final candidates = <LiveCandidate>[];
    for (final card in [...stacks.first, ...stacks.second]) {
      if (card.kind == 'timer' || card.kind == 'quickTimer') {
        final end = runningTimerEnd(
            card.kind, widget.prefs.getString('content_${card.id}') ?? '', now);
        if (end != null) {
          candidates.add(LiveCandidate(
            card: card,
            label: '타이머 실행 중',
            triggerAt: end,
            key: '${card.id}@${end.millisecondsSinceEpoch}',
          ));
        }
      } else if (card.kind == 'aiStatus') {
        final feed =
            CompanionFeed.parse(widget.prefs.getString(companionFeedKey));
        final queue = ApprovalQueue.load(widget.prefs).pendingAt(now);
        // Already looking at an AI card: never duplicate it as a
        // live card (the approval face is right there).
        final aiVisible = [...stacks.first, ...stacks.second].any((c) =>
            c.kind == 'aiStatus' && visible.contains(c.id));
        if (!aiVisible && (queue.isNotEmpty || feed.waitingApproval)) {
          candidates.add(LiveCandidate(
            card: card,
            label: queue.isEmpty
                ? 'AI 승인 대기'
                : '승인 요청 · ${queue.first.sessionName}'
                    '${queue.length > 1 ? ' 외 ${queue.length - 1}건' : ''}',
            // Approval waits outrank timers/events: it is blocked on
            // a human, so it surfaces first.
            triggerAt: queue.isNotEmpty
                ? queue.first.requestedAt
                : feed.receivedAt ?? now,
            key: queue.isNotEmpty
                ? '${card.id}@approval@${queue.first.id}'
                : '${card.id}@waiting@${feed.receivedAt?.millisecondsSinceEpoch}',
          ));
        }
      } else if (card.kind == 'agenda') {
        final upcoming = CalendarService.instance
            .cached(widget.prefs)
            .where((e) =>
                !e.allDay &&
                e.end.isAfter(now) &&
                e.start.isBefore(now.add(liveEventWindow)))
            .toList();
        if (upcoming.isNotEmpty) {
          final event = upcoming.first;
          final hh = event.start.hour.toString().padLeft(2, '0');
          final mm = event.start.minute.toString().padLeft(2, '0');
          candidates.add(LiveCandidate(
            card: card,
            label: event.start.isAfter(now) ? '곧 일정 · $hh:$mm' : '진행 중 일정',
            triggerAt: event.start,
            key: '${card.id}@${event.id}@${event.start.millisecondsSinceEpoch}',
          ));
        }
      }
    }
    return pickLiveCard(candidates,
        visibleCardIds: visible, dismissedKey: dismissedLiveKey);
  }
  Widget stackCard(PanelCard card){
    final tile=Tile(card.id,card.kind,0,0,1,1);
    final style=deskDesigns.containsKey(card.kind)?PanelAppearance(store,active).face(card.id,card.kind):null;
    final brightness=Theme.of(context).brightness;
    final ink=style?.inkFor(brightness,backdrop(context,true));
    final face=DashboardContent(key:ValueKey(card.id),tile:tile,prefs:widget.prefs,now:now,editing:false,deskStyle:style,deskInk:ink);
    final themed=deskSurface(style,brightness,style==null?face:Theme(data:Theme.of(context).copyWith(brightness:(ink?.computeLuminance()??0)>.5?Brightness.dark:Brightness.light),child:face));
    // Favorite clock faces: a vertical swipe on the clock cycles only
    // the starred faces. With fewer than two favorites there is no
    // recognizer here, so the panel stack swipe keeps working.
    final favStyle = card.kind=='clock' && (style?.favorites.length??0)>=2
        ? style : null;
    return GestureDetector(
      onLongPress:()=>beginEdit(card.id),
      onVerticalDragEnd: favStyle==null ? null : (details) async {
        final velocity=details.primaryVelocity??0;
        if(velocity.abs()<120)return;
        final next=favStyle.cycleFavorite(velocity<0?1:-1);
        if(next==null)return;
        originalStyles.putIfAbsent('content_style_${card.id}',
            ()=>widget.prefs.getString('content_style_${card.id}'));
        await widget.prefs.setString('content_style_${card.id}',next.encode());
        if(mounted)setState((){});
      },
      child:themed);
  }
  @override
  Widget build(BuildContext context) => PopScope<void>(
    canPop: !editing && !standby,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop && standby){resetIdle();setState(()=>standby=false);}else if (!didPop && editing) finishEditing();
    },
    child: Scaffold(body:Listener(onPointerDown:(_){resetIdle();widget.onNightTap?.call();},onPointerMove:(_)=>resetIdle(),child:Stack(fit:StackFit.expand,children:[if(panelPhoto!=null&&!widget.blackout) Image.file(File(panelPhoto!),fit:BoxFit.cover,errorBuilder:(_,__,___)=>const SizedBox.shrink()),if(panelPhoto!=null&&!widget.blackout) ColoredBox(color:Color.fromRGBO(0,0,0,widget.photoDim)),SafeArea(child:LayoutBuilder(builder:(context,outer){
    final wide=outer.maxWidth>outer.maxHeight;
    final b=boards[wide]!;
    final wall=panelWall(store,active,b.desk);
    // Normal screen is only the panels (StandBy grammar): no edit
    // button, no labels — long-press enters editing.
    // Editing is one place only: the panel composition list. The old
    // grid editor (and its duplicate rendering) is gone.
    return Stack(fit:StackFit.expand,children:[
      if(wall!=null&&panelPhoto==null&&!widget.blackout)Image.asset('assets/desk/$wall.jpg',fit:BoxFit.cover),
      if(panelPhoto==null&&!widget.blackout&&panelAmbient(store,active)!=null)AmbientBackgroundView(background:panelAmbient(store,active)!,now:now),
      if(!editing)
        GestureDetector(behavior:HitTestBehavior.opaque,
          onHorizontalDragStart:(_)=>travel=0,
          onHorizontalDragUpdate:(d)=>travel+=d.delta.dx,
          onHorizontalDragEnd:(d){final v=d.primaryVelocity??0;if(travel.abs()>44 || v.abs()>320)swipe((travel.abs()>44?travel:v)<0?1:-1);},
          // Long-press only (StandBy grammar): a double-tap recognizer
          // here would delay/swallow taps on card controls.
          onLongPress:()=>beginEdit(),
          child:PanelStackView(stacks:effectiveStacks(stacks,ruleOutcome),cardBuilder:stackCard,
            shift:widget.burnin?pixelShiftOffset(now):Offset.zero,
            rotatePausedPanels:ruleOutcome.pausedPanels,
            onUserSwipe:(panel)=>ruleEngine.noteUserSwipe(panel,DateTime.now()),
            onIndexChanged:(panel,index){
              final manual=ruleEngine.noteIndexChanged(panel,index,DateTime.now());
              // Rule-driven jumps must not overwrite the stored index;
              // manual swipes and auto-rotate do.
              if(manual||!ruleOutcome.overrides.containsKey(panel))saveStacks(stacks.withIndex(panel,index));
              evaluateRules();
            }))
      else
        ColoredBox(
          color: Theme.of(context).scaffoldBackgroundColor,
          child: Column(children:[
            Row(children:[
              TextButton(onPressed:finishEditing,child:const Text('완료')),
              Expanded(child:Text(store.name(active),textAlign:TextAlign.center,
                style:Theme.of(context).textTheme.labelMedium)),
              IconButton(tooltip:'추천 템플릿',icon:const Icon(Icons.space_dashboard_outlined,size:20),onPressed:()=>chooseTemplate()),
              PopupMenuButton<String>(tooltip:'대시보드',onSelected:(id)async{if(id=='rename'){await renameBoard();}else if(id=='delete'){await deleteBoard();}else if(id=='+'){await newPanel();}else if(id=='copy'){await store.create(copy:active);await switchBoard(store.active);}else if(id=='prev'||id=='next'){await store.move(active,id=='prev'?-1:1);if(mounted)setState((){});}else if(id=='wall'){await wallPicker();}else{await switchBoard(id);}},itemBuilder:(_)=>[for(final id in store.ids) PopupMenuItem(value:id,child:Text('${store.name(id)}${id==active?" ✓":""}')),const PopupMenuItem(value:'+',child:Text('새 대시보드')),const PopupMenuItem(value:'copy',child:Text('패널 복제')),const PopupMenuItem(value:'wall',child:Text('패널 배경')),if(store.ids.first!=active)const PopupMenuItem(value:'prev',child:Text('앞으로 이동')),if(store.ids.last!=active)const PopupMenuItem(value:'next',child:Text('뒤로 이동')),const PopupMenuItem(value:'rename',child:Text('이름 변경')),if(store.ids.length>1)const PopupMenuItem(value:'delete',child:Text('삭제'))],icon:const Icon(Icons.more_horiz,size:20)),
              IconButton(tooltip:'설정',onPressed:widget.onSettings,icon:const Icon(Icons.settings_outlined,size:20)),
              IconButton(onPressed:cancelEdit,tooltip:'편집 취소',icon:const Icon(Icons.close,size:20)),
            ]),
            const Divider(height:1),
            Expanded(child:PanelStackEditor(
              stacks:stacks,labels:widgetLabels,selectedId:selected,
              onChanged:saveStacks,onAdd:pickCard,previewBuilder:stackCard,
              onRules:()=>showPanelRules(context,rules:panelRules,stacks:stacks,labels:widgetLabels,
                onChanged:(rules){setState(()=>panelRules=rules);savePanelRules(widget.prefs,active,rules);syncRulesReceiver();}),
              onCardTap:(card){
                setState(()=>selected=card.id);
                if(deskDesigns.containsKey(card.kind)){
                  customize(Tile(card.id,card.kind,0,0,1,1),true);
                }
              })),
          ]),
        ),
      if(dots && !editing)Align(alignment:Alignment.bottomCenter,child:IgnorePointer(child:Padding(padding:const EdgeInsets.only(bottom:6),child:Row(mainAxisSize:MainAxisSize.min,children:[for(final id in store.ids)Container(width:5,height:5,margin:const EdgeInsets.all(2.5),decoration:BoxDecoration(shape:BoxShape.circle,color:id==active?Theme.of(context).colorScheme.primary:Theme.of(context).colorScheme.onSurface.withAlpha(70)))])))),
      if(!editing && !standby) if(liveCandidate() case final live?)
        Align(alignment:Alignment.bottomCenter,child:Padding(
          padding:const EdgeInsets.fromLTRB(16,0,16,14),
          child:Container(
            key:const ValueKey('live_card'),
            constraints:const BoxConstraints(maxWidth:560),
            height:(MediaQuery.sizeOf(context).height*.42).clamp(140.0,220.0),
            decoration:BoxDecoration(
              color:Theme.of(context).scaffoldBackgroundColor,
              border:Border.all(color:Theme.of(context).dividerColor),
              borderRadius:BorderRadius.circular(16)),
            padding:const EdgeInsets.fromLTRB(18,6,6,12),
            child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
              Row(children:[
                Container(width:6,height:6,decoration:BoxDecoration(
                  shape:BoxShape.circle,color:Theme.of(context).colorScheme.primary)),
                const SizedBox(width:8),
                Expanded(child:Text(live.label,
                  style:Theme.of(context).textTheme.labelMedium)),
                IconButton(tooltip:'닫기',visualDensity:VisualDensity.compact,
                  icon:const Icon(Icons.close,size:16),
                  onPressed:()=>setState(()=>dismissedLiveKey=live.key)),
              ]),
              Expanded(child:stackCard(live.card)),
            ]),
          ),
        )),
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
    'photo': Icons.image_outlined, 'music':Icons.music_note_outlined, 'favorite':Icons.apps,'contact':Icons.contact_phone_outlined,'notifications':Icons.notifications_outlined,'worldClock':Icons.public,'alarm':Icons.alarm,'sun':Icons.wb_twilight,'steps':Icons.directions_walk,'focusStats':Icons.insights_outlined,'quote':Icons.format_quote,'moon':Icons.nightlight_outlined,'air':Icons.air,'countdown':Icons.celebration_outlined,'breathing':Icons.self_improvement,'ambientSound':Icons.graphic_eq,'aiStatus':Icons.smart_toy_outlined,'webhook':Icons.webhook_outlined,'action':Icons.touch_app_outlined,'pcStatus':Icons.computer_outlined,
  };
  static const samples = <String, String>{
    'timer':'25:00','quickTimer':'3분 · 5분 · 10분','stopwatch':'00:00.00','clock':'09:41', 'date':'11월 26일', 'weather':'18° · 맑음',
    'calendar':'월 화 수 목 금', 'agenda':'09:00 일정', 'tasks':'할 일 2/4',
    'memo':'오늘의 메모', 'battery':'85%', 'dday':'D-7', 'photo':'갤러리 사진', 'music':'현재 재생 중','favorite':'앱 바로가기','contact':'연락처','notifications':'최근 알림','worldClock':'London','alarm':'07:00','sun':'일출 07:38','steps':'8,240걸음','focusStats':'오늘 1시간 40분','quote':'천천히, 그러나 멈추지 않고.','moon':'보름달','air':'좋음','countdown':'D-30','breathing':'4·4·4','ambientSound':'빗소리','aiStatus':'승인 대기','webhook':'42','action':'25분','pcStatus':'CPU 42%',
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
          itemCount: pickerWidgetKinds.length,
          itemBuilder:(context,index){
            final kind=pickerWidgetKinds.elementAt(index);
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
