import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'layout.dart';

/// Shared geometry for the Desk Start surface. Other presets keep their
/// existing preview spacing. Never mutate the stored tile rectangles.
abstract final class DeskStarterGeometry {
  static const double frameMargin = 4;
  static double contentInset(Size size) =>
      (size.shortestSide * .10).clamp(8.0, 20.0).toDouble();

  static EdgeInsets gridInsets({
    required bool starter, required bool wide, required double height,
    bool editing = false, double drift = 0,
  }) {
    // Reserve room for the floating edit button so it never covers cards.
    final footer = starter && wide && !editing ? 44.0 : 0.0;
    return EdgeInsets.fromLTRB(12 + drift, 12, 12, 12 + footer + drift);
  }

  static double cardOffset({
    required bool starter, required bool wide, required String kind,
    required bool studio, bool editing = false,
  }) => starter && !wide && studio && !editing ? switch (kind) {
    'agenda' => 8.0, 'timer' => 4.0, _ => 0.0,
  } : 0;
}

/// Each nonzero axis identifies which edge the user grabbed.
Tile dragTile(Tile tile,Offset delta,double cw,double ch,Alignment? edge){
  final x=(delta.dx/cw).round(),y=(delta.dy/ch).round();
  if(edge==null)return tile.change(x:tile.x+x,y:tile.y+y);
  return tile.change(x:tile.x+(edge.x<0?x:0),y:tile.y+(edge.y<0?y:0),
    w:tile.w+(x*edge.x).round(),h:tile.h+(y*edge.y).round());
}

class TileFrame extends StatefulWidget{
  const TileFrame({super.key,required this.editing,required this.selected,required this.surface,
    required this.radius,required this.content,required this.select,required this.preview,required this.commit});
  final bool editing,selected;
  final Color surface;
  final double radius;
  final Widget content;
  final VoidCallback select;
  final void Function(Offset?,Alignment?) preview;
  final void Function(Offset,Alignment?) commit;
  @override State<TileFrame> createState()=>_TileFrameState();
}
class _TileFrameState extends State<TileFrame>{
  bool moving=false;
  Offset delta=Offset.zero;
  void end(Alignment? edge){
    widget.preview(null,edge);
    if(delta!=Offset.zero)widget.commit(delta,edge);
    delta=Offset.zero;moving=false;
  }
  void cancel(){delta=Offset.zero;moving=false;widget.preview(null,null);}
  @override Widget build(BuildContext context){
    final selected=widget.editing&&widget.selected;
    final accent=Theme.of(context).colorScheme.primary;
    return Padding(padding:const EdgeInsets.all(DeskStarterGeometry.frameMargin),child:GestureDetector(behavior:HitTestBehavior.opaque,
      onTap:widget.editing?widget.select:null,
      onLongPressStart:(_){moving=selected;delta=Offset.zero;widget.select();},
      onLongPressMoveUpdate:(d){if(moving){delta=d.offsetFromOrigin;widget.preview(delta,null);}},
      onLongPressEnd:(_){if(moving)end(null);},
      onLongPressCancel:(){if(moving)cancel();},
      child:Listener(onPointerCancel:(_)=>cancel(),child:DecoratedBox(decoration:BoxDecoration(color:widget.surface,borderRadius:BorderRadius.circular(widget.radius),
        border:selected?Border.all(color:accent,width:2)
            :Border.all(color:Theme.of(context).colorScheme.onSurface.withAlpha(18))),
        child:LayoutBuilder(builder:(context,c){
          final inset=DeskStarterGeometry.contentInset(c.biggest);
          final target=(c.biggest.shortestSide*.28).clamp(0.0,36.0).toDouble();
          return Stack(fit:StackFit.expand,children:[
            Padding(padding:EdgeInsets.all(inset + 1),child:IgnorePointer(ignoring:widget.editing,child:widget.content)),
            if(selected)for(final edge in const [Alignment.topCenter, Alignment.bottomCenter, Alignment.centerLeft, Alignment.centerRight,
              Alignment.topLeft,Alignment.topRight,Alignment.bottomLeft,Alignment.bottomRight])
              Align(alignment:edge,child:GestureDetector(behavior:HitTestBehavior.opaque,
                key:ValueKey('resize_${edge.x}_${edge.y}'),
                dragStartBehavior:DragStartBehavior.down,
                onPanStart:(_)=>delta=Offset.zero,
                onPanUpdate:(d){delta+=d.delta;widget.preview(delta,edge);},
                onPanEnd:(_)=>end(edge),onPanCancel:cancel,
                child:SizedBox(width:edge.x==0?(c.maxWidth-2*target).clamp(0.0,c.maxWidth).toDouble():target,
                  height:edge.y==0?(c.maxHeight-2*target).clamp(0.0,c.maxHeight).toDouble():target,
                  child:edge.x!=0&&edge.y!=0?CustomPaint(painter:_Corner(edge,accent,widget.radius)):null)))
          ]);
        })))));
  }
}
class _Corner extends CustomPainter{
  const _Corner(this.edge,this.color,this.radius);
  final Alignment edge;final Color color;final double radius;
  @override void paint(Canvas c,Size s){
    if(s.shortestSide<4)return;
    c.save();c.translate(edge.x>0?s.width:0,edge.y>0?s.height:0);c.scale(edge.x>0?-1:1,edge.y>0?-1:1);
    final r=radius.clamp(2.0,s.shortestSide*.5).toDouble(),length=(r+3).clamp(r,s.shortestSide).toDouble();
    c.drawPath(Path()..moveTo(1.5,length)..lineTo(1.5,r)..quadraticBezierTo(1.5,1.5,r,1.5)..lineTo(length,1.5),
      Paint()..style=PaintingStyle.stroke..color=color..strokeWidth=2.5..strokeCap=StrokeCap.round);c.restore();
  }
  @override bool shouldRepaint(_Corner old)=>old.color!=color||old.edge!=edge||old.radius!=radius;
}
