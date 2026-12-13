import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'weather.dart';

const deskDesigns = {
  'clock': {'light':'얇은 디지털','bold':'굵은 디지털','dot':'도트 픽셀','flipAmber':'앰버 플립','flipWhite':'흰 플립 · 민트','flip':'플립 듀오','deck':'플립 + 날짜','studio':'데스크 플립','segment':'세그먼트 + 날짜','twelve':'열두 눈금','four':'네 눈금','orbit':'오비트'},
  'notifications': {'icons':'앱 아이콘','preview':'아이콘 + 한 줄'},
  'weather': {'current':'현재 기온','range':'최저·최고','week':'주간 예보'},
  'battery': {'bar':'잔량 막대','ring':'원형 게이지','devices':'연결 기기'},
  'agenda': {'next':'다음 일정','today':'오늘 일정','studio':'데스크 일정','agenda':'일정 목록','countdown':'시작까지'},
  'tasks': {'list':'체크리스트','single':'한 가지 할 일','progress':'진행률'},
  'memo': {'note':'노트','line':'한 줄 메모'},
  'timer': {'ring':'원형 링','digits':'얇은 숫자','flip':'플립','track':'진행 막대','deck':'포커스 카드','studio':'데스크 타이머'},
  'quickTimer': {'chips':'프리셋 버튼','digits':'얇은 숫자'},
  'stopwatch': {'laps':'랩 목록','digits':'얇은 숫자'},
  'calendar': {'month':'월간','week':'주간','day':'일간'},
  'alarm': {'time':'알람 시각','remain':'남은 시간'},
  'sun': {'both':'일출·일몰','next':'다음 해'},
  'steps': {'count':'걸음수','ring':'원형 게이지'},
  'focusStats': {'today':'오늘 집중','week':'이번 주 집중'},
  'quote': {'line':'왼쪽 정렬','center':'가운데 정렬'},
  'moon': {'phase':'달 모양','age':'월령'},
  'air': {'grade':'등급','values':'수치'},
  'countdown': {'dday':'디데이','date':'날짜'},
  'breathing': {'circle':'원','count':'숫자'},
  'ambientSound': {'rain':'빗소리','ocean':'파도','wind':'바람'},
};
/// Card surfaces offered in the style sheet. First entry is the confirmed
/// navy card; it adapts to white in light mode (see [DeskStyle.surfaceOn]).
const deskColors = [0xff11161f,0xffffffff,0xff1b2432,0xffe8a33d,0xff5fd3b3];
const deskDefaultSurface = 0xff11161f;

class DeskStyle {
  const DeskStyle(this.design,this.rgb,this.opacity,
      {this.favorites = const []});
  final String design;
  final int rgb,opacity;

  /// Favorite clock faces (design ids), marked in the style sheet.
  /// On the normal screen a vertical swipe on the clock cycles only
  /// these; empty means the panel swipe keeps its usual meaning.
  final List<String> favorites;

  DeskStyle copyWith({String? design, int? rgb, int? opacity,
          List<String>? favorites}) =>
      DeskStyle(design ?? this.design, rgb ?? this.rgb,
          opacity ?? this.opacity,
          favorites: favorites ?? this.favorites);

  DeskStyle toggleFavorite(String id) => copyWith(favorites: [
        for (final f in favorites)
          if (f != id) f,
        if (!favorites.contains(id)) id,
      ]);

  /// Next favorite face in swipe [direction] (+1 up / -1 down), or
  /// null when fewer than two favorites are marked.
  DeskStyle? cycleFavorite(int direction) {
    if (favorites.length < 2) return null;
    final at = favorites.indexOf(design);
    final next = at < 0
        ? (direction >= 0 ? favorites.first : favorites.last)
        : favorites[(at + (direction >= 0 ? 1 : -1)) % favorites.length];
    return copyWith(design: next);
  }
  Color get surface => Color(rgb).withAlpha((255*opacity/100).round());
  bool get isDefaultSurface => rgb == deskDefaultSurface;
  /// The confirmed card face: navy card with white ink in dark mode,
  /// white card with dark ink in light mode, same layout either way.
  /// Custom colors chosen by the user are kept as-is.
  /// Default face has no card background (2026-12-13): spacing and
  /// hairlines only. Custom colors chosen by the user are kept.
  Color surfaceOn(Brightness brightness) =>
      isDefaultSurface ? Colors.transparent : surface;
  Color inkFor(Brightness brightness, Color background) => isDefaultSurface
      ? (brightness == Brightness.light ? const Color(0xff14181f) : Colors.white)
      : inkOn(background);
  Color inkOn(Color background) =>
      Color.alphaBlend(surface,background).computeLuminance()>.32
          ? const Color(0xff14181f) : Colors.white;
  String encode()=>jsonEncode({'design':design,'color':rgb,'opacity':opacity,
      if(favorites.isNotEmpty)'favorites':favorites});
  factory DeskStyle.read(String kind,String? raw){
    // Unknown/legacy kinds must never crash card rendering.
    final options=deskDesigns[kind] ?? const {'default':'기본'};
    final initial=DeskStyle(options.keys.first,deskColors.first,100);
    if(raw==null)return initial;
    try{
      final data=jsonDecode(raw);
      if(data is! Map)return initial;
      final rgb=data['color'],opacity=data['opacity'];
      final favs=data['favorites'];
      return DeskStyle(options.containsKey(data['design'])?data['design'] as String:initial.design,
          rgb is int && rgb>=0xff000000 && rgb<=0xffffffff?rgb:initial.rgb,
          opacity is int && opacity>=0 && opacity<=100?opacity:initial.opacity,
          favorites: favs is List
              ? [for(final f in favs) if(f is String && options.containsKey(f)) f]
              : const []);
    }catch(_){return initial;}
  }
}

const _days=['일','월','화','수','목','금','토'];
String _two(int n)=>n.toString().padLeft(2,'0');

/// Clock digits that roll upward when they change (minute ticks),
/// one character at a time. Static when the system asks for reduced
/// motion. The colon keeps the accent color.
class RollingTime extends StatelessWidget {
  const RollingTime({
    super.key,
    required this.time,
    required this.style,
    required this.accent,
  });
  final String time;
  final TextStyle style;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    return Semantics(
      label: time,
      excludeSemantics: true,
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        for (var i = 0; i < time.length; i++)
          ClipRect(
            child: AnimatedSwitcher(
              duration: reduce
                  ? Duration.zero
                  : const Duration(milliseconds: 420),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              transitionBuilder: (child, animation) => SlideTransition(
                position: Tween<Offset>(
                  begin: const Offset(0, 0.55),
                  end: Offset.zero,
                ).animate(animation),
                child: FadeTransition(opacity: animation, child: child),
              ),
              child: Text(
                time[i],
                key: ValueKey('rolling_${i}_${time[i]}'),
                maxLines: 1,
                softWrap: false,
                style: time[i] == ':'
                    ? style.copyWith(color: accent)
                    : style,
              ),
            ),
          ),
      ]),
    );
  }
}

class DeskFace extends StatelessWidget {
  const DeskFace({super.key,required this.kind,required this.style,required this.now,
    required this.ink,this.accent=const Color(0xffe8a33d),this.weather,this.weatherStatus='위치 설정',this.weatherDetail,
    this.battery,this.charging=false,this.onWeatherTap});
  final String kind,weatherStatus;
  final String? weatherDetail;
  final DeskStyle style;
  final DateTime now;
  final Color ink;
  final Color accent;
  final WeatherReading? weather;
  final int? battery;
  final bool charging;
  final VoidCallback? onWeatherTap;
  Widget label(String value,double size,{FontWeight weight=FontWeight.w500,String? font}) =>
      Text(value,maxLines:1,softWrap:false,style:TextStyle(fontSize:size,color:ink,fontFamily:font,fontWeight:weight,height:1.1));
  /// Secondary information stays small and muted so the numerals lead.
  Widget mutedLabel(String value,double size,{FontWeight weight=FontWeight.w500}) =>
      Text(value,maxLines:1,softWrap:false,style:TextStyle(fontSize:size,color:ink.withValues(alpha:.55),fontWeight:weight,height:1.25));
  Widget line(List<Widget> items)=>Row(mainAxisSize:MainAxisSize.min,children:items);
  Widget column(List<Widget> items)=>Column(mainAxisSize:MainAxisSize.min,children:items);
  Widget get clock {
    final hh=_two(now.hour),mm=_two(now.minute),time='$hh:$mm';
    switch(style.design){
      case 'segment':return column([Builder(builder:(context)=>RollingTime(time:time,accent:accent,style:TextStyle(fontSize:68,height:1.1,color:ink,fontFamily:'DeskSegment'))),const SizedBox(height:12),
        mutedLabel('${now.month}월 ${now.day}일 ${_days[now.weekday%7]}요일',16)]);
      case 'four': case 'twelve': case 'orbit':
        return Semantics(label:time,child:CustomPaint(size:const Size.square(172),painter:_Dial(now,style.design,ink)));
      case 'studio':
        final dark = ink.computeLuminance() > .5;
        final leafTop = dark ? const Color(0xff161d28) : ink.withAlpha(20);
        final leafBottom = dark ? const Color(0xff10161f) : ink.withAlpha(12);
        Widget splitLeaf(String digits) => Container(
          width: 104,
          height: 112,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
              colors: [leafTop, leafTop, leafBottom, leafBottom], stops: const [0,.498,.502,1]),
            border: Border.all(color: ink.withAlpha(23)),
            borderRadius: BorderRadius.circular(13),
          ),
          child: label(digits, 70, weight: FontWeight.w400),
        );
        return column([
          line([Icon(Icons.schedule, color: ink.withAlpha(165), size: 12),
            const SizedBox(width: 5), mutedLabel('TEUMVIEW', 10, weight: FontWeight.w600)]),
          const SizedBox(height: 10),
          Semantics(label: time, excludeSemantics: true, child: line([
            splitLeaf(hh), const SizedBox(width: 8), splitLeaf(mm),
          ])),
          const SizedBox(height: 12),
          mutedLabel('${now.month}월 ${now.day}일 ${_days[now.weekday%7]}요일', 14),
        ]);
      case 'flipAmber': case 'flipWhite':
        final amber = style.design == 'flipAmber';
        final leafBg = amber ? const Color(0xff11161f) : Colors.white;
        final digit = amber ? const Color(0xffe8a33d) : const Color(0xff14181f);
        final point = amber ? const Color(0xffe8a33d) : const Color(0xff5fd3b3);
        Widget flipLeaf(String digits) => Container(
          width: 104, height: 112, alignment: Alignment.center,
          decoration: BoxDecoration(
            gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
              colors: [leafBg, leafBg, Color.alphaBlend(Colors.black.withAlpha(amber ? 60 : 18), leafBg), Color.alphaBlend(Colors.black.withAlpha(amber ? 60 : 18), leafBg)],
              stops: const [0,.498,.502,1]),
            border: Border.all(color: point.withAlpha(90)),
            borderRadius: BorderRadius.circular(13),
          ),
          child: Text(digits, maxLines: 1, style: TextStyle(fontSize: 70, height: 1.1,
            fontWeight: FontWeight.w400, color: digit,
            fontFeatures: const [FontFeature.tabularFigures()])),
        );
        return column([
          Semantics(label: time, excludeSemantics: true, child: line([
            flipLeaf(hh),
            Padding(padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Text(':', style: TextStyle(fontSize: 56, height: 1, color: point, fontWeight: FontWeight.w300))),
            flipLeaf(mm),
          ])),
          const SizedBox(height: 12),
          mutedLabel('${now.month}월 ${now.day}일 ${_days[now.weekday%7]}요일', 14),
        ]);
      case 'flip': case 'deck':
        Widget leaf(String digits)=>Container(padding:const EdgeInsets.symmetric(horizontal:10,vertical:6),
          decoration:BoxDecoration(color:ink.withAlpha(21),borderRadius:BorderRadius.circular(10)),
          child:Stack(alignment:Alignment.center,children:[label(digits,72,weight:FontWeight.w400),
            Positioned(left:0,right:0,child:ColoredBox(color:ink.withAlpha(80),child:const SizedBox(height:1)))]));
        final deck = style.design == 'deck';
        final face = line([leaf(hh), const SizedBox(width: 7), leaf(mm)]);
        if (!deck) return face;
        return column([
          mutedLabel('TEUMVIEW  /  DESK', 12, weight: FontWeight.w600),
          const SizedBox(height: 15),
          face,
          const SizedBox(height: 15),
          mutedLabel('${now.month}월 ${now.day}일 ${_days[now.weekday%7]}요일', 15),
        ]);
      case 'bold':
        return column([
          Builder(builder:(context)=>RollingTime(time:time,accent:accent,style:TextStyle(fontSize:104,height:1.05,fontWeight:FontWeight.w700,color:ink,fontFeatures:const [FontFeature.tabularFigures()]))),
          const SizedBox(height: 6),
          mutedLabel('${now.month}월 ${now.day}일 ${_days[now.weekday%7]}요일', 15),
        ]);
      case 'dot':
        return column([
          Semantics(label: time, excludeSemantics: true,
            child: CustomPaint(size: const Size(300, 96), painter: _DotDigits(time, ink, accent))),
          const SizedBox(height: 10),
          mutedLabel('${now.month}월 ${now.day}일 ${_days[now.weekday%7]}요일', 15),
        ]);
      default:
        // Confirmed base face: thin white digits, accent colon, date below.
        return column([
          Builder(builder:(context)=>RollingTime(time:time,accent:accent,style:TextStyle(fontSize:104,height:1.05,fontFamily:'DeskLight',fontWeight:FontWeight.w300,color:ink))),
          const SizedBox(height: 6),
          mutedLabel('${now.month}월 ${now.day}일 ${_days[now.weekday%7]}요일', 15),
        ]);
    }
  }
  Widget get calendar {
    if(style.design=='day')return column([label('${now.month}월',22),label('${now.day}',72),label('${_days[now.weekday%7]}요일',18)]);
    final month=style.design=='month';
    final offset=DateTime(now.year,now.month,1).weekday%7;
    final last=DateTime(now.year,now.month+1,0).day;
    final rows=month?(offset+last+6)~/7:1;
    final first=DateTime(now.year,now.month,now.day-now.weekday%7);
    Widget cell(String text,{bool current=false})=>SizedBox(width:37,height:26,
      child:Center(child:Container(alignment:Alignment.center,width:25,height:25,
        decoration:current?BoxDecoration(shape:BoxShape.circle,color:accent):null,
        child:Text(text,style:TextStyle(fontSize:15,height:1,fontWeight:current?FontWeight.w600:FontWeight.w300,color:current?Colors.white:ink)))));
    return column([mutedLabel(month?'${now.year}년 ${now.month}월':'${first.month}월 ${first.day}일 주간',15,weight:FontWeight.w600),
      const SizedBox(height:8),line([for(final w in _days)cell(w)]),
      for(int r=0;r<rows;r++)line([for(int i=0;i<7;i++)Builder(builder:(_){
        final day=month?r*7+i-offset+1:DateTime(first.year,first.month,first.day+i).day;
        return cell(month&&(day<1||day>last)?'':'$day',current:month?day==now.day:i==now.weekday%7);
      })])]);
  }
  Widget get weatherFace {
    final v=weather;
    if(v==null)return line([Icon(Icons.cloud_outlined,color:ink,size:32),const SizedBox(width:8),label(weatherStatus,21)]);
    final code=v.code;
    final icon=code==0?Icons.wb_sunny_outlined:code<=3?Icons.cloud_outlined:
      code==45||code==48?Icons.blur_on:code>=95?Icons.thunderstorm_outlined:
      (code>=71&&code<=77)||(code>=85&&code<=86)?Icons.ac_unit:Icons.grain;
    String temp(double? v)=>v==null?'—':'${v.round()}°';
    if(style.design=='week'){
      if(v.days.isEmpty) return label('예보 없음',18);
      return column([mutedLabel('주간 예보',14,weight:FontWeight.w600),const SizedBox(height:8),
        line([for(final day in v.days) Padding(padding:const EdgeInsets.symmetric(horizontal:4),
          child:column([mutedLabel(_days[day.date.weekday%7],14,weight:FontWeight.w600),mutedLabel(describeWeather(day.code),12),
            label(temp(day.high),18,weight:FontWeight.w600),mutedLabel(temp(day.low),15)]))]),
        if(weatherDetail!=null)mutedLabel(weatherDetail!,13)]);
    }
    return column([line([Icon(icon,color:accent,size:38),const SizedBox(width:14),label(temp(v.temperature),72,weight:FontWeight.w300,font:'DeskLight')]),
      if(style.design=='range')mutedLabel('↓ ${temp(v.low)}     ↑ ${temp(v.high)}',17),
      if(weatherDetail!=null)mutedLabel(weatherDetail!,13)]);
  }
  Widget get batteryFace {
    final v=battery,ratio=(v??0)/100;
    Widget meter;
    if(style.design=='ring'){
      meter=SizedBox.square(dimension:66,child:CircularProgressIndicator(value:ratio,color:accent,
        backgroundColor:ink.withAlpha(45),strokeWidth:7));
    }else{
      meter=Container(width:84,height:35,padding:const EdgeInsets.all(4),decoration:BoxDecoration(
        border:Border.all(color:ink.withValues(alpha:.45),width:1.5),borderRadius:BorderRadius.circular(7)),
        child:Align(alignment:Alignment.centerLeft,child:FractionallySizedBox(widthFactor:ratio,child:ColoredBox(color:accent,child:const SizedBox.expand()))));
    }
    return line([meter,const SizedBox(width:12),label(v==null?'—':'$v%',60,weight:FontWeight.w300,font:'DeskLight'),if(charging)Icon(Icons.bolt,color:accent,size:24)]);
  }
  @override Widget build(BuildContext context){
    final face=switch(kind){'clock'=>clock,'calendar'=>calendar,'weather'=>weatherFace,_=>batteryFace};
    final fitted=FittedBox(fit:BoxFit.contain,child:face);
    return kind=='weather'?Semantics(button:true,label:'날씨',child:GestureDetector(
      behavior:HitTestBehavior.opaque,onTap:onWeatherTap,child:fitted)):fitted;
  }
}

class _Dial extends CustomPainter {
  const _Dial(this.time,this.design,this.ink);
  final DateTime time;final String design;final Color ink;
  @override void paint(Canvas canvas,Size size){
    final center=size.center(Offset.zero),r=size.shortestSide*.44;
    final pen=Paint()..color=ink..strokeCap=StrokeCap.round;
    Offset at(double turns,double radius)=>center+Offset(math.sin(turns*2*math.pi),-math.cos(turns*2*math.pi))*radius;
    final orbit=design=='orbit',n=design=='four'?4:12;
    if(orbit){pen..style=PaintingStyle.stroke..color=ink.withAlpha(95);canvas.drawCircle(center,r,pen);canvas.drawCircle(center,r*.68,pen);}
    pen..style=PaintingStyle.fill..color=ink..strokeWidth=orbit?1.3:3.2;
    for(int i=0;i<n;i++){canvas.drawLine(at(i/n,r*.87),at(i/n,r*.98),pen);}
    for(final (turn,length,width) in [((time.hour%12+time.minute/60)/12,orbit ? 0.68 : 0.51,orbit?2.5:6.0),(time.minute/60,orbit?1.0:.80,orbit?1.7:4.0)]){
      final end=at(turn,r*length);pen.strokeWidth=width;canvas.drawLine(center,end,pen);
      if(orbit)canvas.drawCircle(end,r*.058,pen);
    }
    canvas.drawCircle(center,3.5,pen);
  }
  @override bool shouldRepaint(_Dial old)=>old.time.hour!=time.hour||old.time.minute!=time.minute||old.design!=design||old.ink!=ink;
}

/// Dot-matrix digits (5x7) for the pixel face; the colon dots take the
/// point color, everything else stays ink on black.
class _DotDigits extends CustomPainter {
  const _DotDigits(this.time, this.ink, this.accent);
  final String time;
  final Color ink, accent;
  static const _glyphs = {
    '0': ['01110','10001','10011','10101','11001','10001','01110'],
    '1': ['00100','01100','00100','00100','00100','00100','01110'],
    '2': ['01110','10001','00001','00010','00100','01000','11111'],
    '3': ['11111','00010','00100','00010','00001','10001','01110'],
    '4': ['00010','00110','01010','10010','11111','00010','00010'],
    '5': ['11111','10000','11110','00001','00001','10001','01110'],
    '6': ['00110','01000','10000','11110','10001','10001','01110'],
    '7': ['11111','00001','00010','00100','01000','01000','01000'],
    '8': ['01110','10001','10001','01110','10001','10001','01110'],
    '9': ['01110','10001','10001','01111','00001','00010','01100'],
    ':': ['00000','00100','00100','00000','00100','00100','00000'],
  };
  @override
  void paint(Canvas canvas, Size size) {
    final chars = time.split('');
    final cols = chars.length * 6 - 1;
    final cell = size.width / cols;
    final dot = cell * .34;
    final top = (size.height - cell * 7) / 2;
    final pen = Paint()..style = PaintingStyle.fill;
    for (var i = 0; i < chars.length; i++) {
      final glyph = _glyphs[chars[i]] ?? _glyphs['0']!;
      pen.color = chars[i] == ':' ? accent : ink;
      for (var r = 0; r < 7; r++) {
        for (var c = 0; c < 5; c++) {
          if (glyph[r][c] == '1') {
            canvas.drawCircle(
              Offset((i * 6 + c + .5) * cell, top + (r + .5) * cell), dot, pen);
          }
        }
      }
    }
  }
  @override
  bool shouldRepaint(_DotDigits old) =>
      old.time != time || old.ink != ink || old.accent != accent;
}
