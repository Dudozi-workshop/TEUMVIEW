import 'package:flutter/material.dart';
import 'desk_cards.dart';

class DeskStyleSheet extends StatefulWidget {
  const DeskStyleSheet(
      {super.key,
      required this.kind,
      required this.initial,
      required this.preview,
      this.previewPanel,
      required this.wall});
  final String kind;
  final DeskStyle initial;
  final Widget Function(DeskStyle) preview;
  final Color wall;
  final void Function(DeskStyle style)? previewPanel;
  @override
  State<DeskStyleSheet> createState() => _DeskStyleSheetState();
}

class _DeskStyleSheetState extends State<DeskStyleSheet> {
  late DeskStyle style = widget.initial;
  void change({String? design, int? color, int? opacity}) => setState(() {
        style = style.copyWith(design: design, rgb: color, opacity: opacity);
      });
  @override
  Widget build(BuildContext context) {
    final options = deskDesigns[widget.kind] ?? const {'default': '기본'};
    final groups = widget.kind == 'clock'
        ? {
            '디지털': ['light', 'bold', 'segment'],
            '픽셀': ['dot'],
            '플립': ['flipAmber', 'flipWhite', 'flip', 'deck', 'studio'],
            '아날로그': ['twelve', 'four'],
            '그래픽': ['orbit', 'word']
          }
        : {widget.kind == 'calendar' ? '보기' : '디자인': options.keys.toList()};
    final header = Row(children: [
      const Expanded(
          child: Text('카드 꾸미기',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold))),
      if (widget.previewPanel != null)
        IconButton(
            tooltip: '패널에서 미리보기',
            onPressed: () => widget.previewPanel!(style),
            icon: const Icon(Icons.fullscreen)),
      IconButton(
          tooltip: '취소',
          onPressed: () => Navigator.pop(context),
          icon: const Icon(Icons.close)),
      FilledButton(
          onPressed: () => Navigator.pop(context, style),
          child: const Text('적용'))
    ]);
    final preview = Container(
        height: 108,
        decoration: BoxDecoration(
            color: widget.wall, borderRadius: BorderRadius.circular(14)),
        padding: const EdgeInsets.all(10),
        child: DecoratedBox(
            decoration: BoxDecoration(
                color: style.surfaceOn(Theme.of(context).brightness),
                borderRadius: BorderRadius.circular(12)),
            child: Padding(
                padding: const EdgeInsets.all(7),
                child: widget.preview(style))));
    final controls =
        ListView(padding: const EdgeInsets.symmetric(horizontal: 4), children: [
      for (final group in groups.entries) ...[
        const SizedBox(height: 12),
        Text(group.key),
        Wrap(spacing: 8, runSpacing: 4, children: [
          for (final id in group.value)
            if (widget.kind == 'clock')
              // Star marks a favorite face; two or more favorites make
              // vertical swipes on the clock cycle only those faces.
              InputChip(
                key: ValueKey('face_$id'),
                label: Text(options[id] ?? id),
                selected: style.design == id,
                onSelected: (_) => change(design: id),
                avatar: IconButton(
                  key: ValueKey('favorite_$id'),
                  tooltip: style.favorites.contains(id) ? '즐겨찾기 해제' : '즐겨찾기',
                  visualDensity: VisualDensity.compact,
                  constraints:
                      const BoxConstraints(minWidth: 28, minHeight: 28),
                  padding: EdgeInsets.zero,
                  icon: Icon(
                      style.favorites.contains(id)
                          ? Icons.star
                          : Icons.star_border,
                      size: 16,
                      color: style.favorites.contains(id)
                          ? const Color(0xffe8a33d)
                          : null),
                  onPressed: () =>
                      setState(() => style = style.toggleFavorite(id)),
                ),
              )
            else
              ChoiceChip(
                  label: Text(options[id] ?? id),
                  selected: style.design == id,
                  onSelected: (_) => change(design: id))
        ])
      ],
      if (widget.kind == 'clock')
        const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text('별표 얼굴이 2개 이상이면 시계를 위아래로 쓸어 즐겨찾기만 바꿀 수 있어요.',
                style: TextStyle(fontSize: 12))),
      const SizedBox(height: 12),
      const Text('배경색'),
      Wrap(spacing: 4, children: [
        for (final (i, color) in deskColors.indexed)
          IconButton(
              tooltip: const ['배경 없음', '흰 카드', '짙은 네이비', '앰버', '민트'][i],
              onPressed: () => change(color: color),
              icon: CircleAvatar(
                  backgroundColor: Color(color),
                  child: style.rgb == color
                      ? Icon(Icons.check,
                          color: Color(color).computeLuminance() > .32
                              ? Colors.black
                              : Colors.white)
                      : null)),
        SizedBox(
            width: 115,
            child: TextFormField(
                key: ValueKey(style.rgb),
                initialValue:
                    style.rgb.toRadixString(16).substring(2).toUpperCase(),
                maxLength: 6,
                decoration: const InputDecoration(
                    prefixText: '#', counterText: '', labelText: '직접 입력'),
                onChanged: (text) {
                  if (RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(text))
                    change(color: 0xff000000 | int.parse(text, radix: 16));
                }))
      ]),
      Row(children: [
        const Text('불투명도'),
        Expanded(
            child: Slider(
                value: style.opacity.toDouble(),
                max: 100,
                divisions: 100,
                onChanged: (v) => change(opacity: v.round()))),
        Text('${style.opacity}%')
      ])
    ]);
    return SafeArea(
        child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(children: [
              header,
              const SizedBox(height: 8),
              Expanded(child: LayoutBuilder(builder: (context, c) {
                if (c.maxWidth > 520 && c.maxWidth > c.maxHeight) {
                  return Row(children: [
                    Expanded(child: preview),
                    const SizedBox(width: 16),
                    Expanded(child: controls)
                  ]);
                }
                return Column(children: [
                  preview,
                  const SizedBox(height: 4),
                  Expanded(child: controls)
                ]);
              }))
            ])));
  }
}
