import 'dart:convert';

import 'package:flutter/material.dart';

import 'layout.dart';

/// One card in a panel stack. [id] is the existing tile id, so card
/// content (`content_<id>`) and style (`content_style_<id>`) stored by
/// the old grid layout keep working unchanged.
class PanelCard {
  const PanelCard(this.id, this.kind);
  final String id, kind;
  Map<String, dynamic> toJson() => {'id': id, 'kind': kind};
  static PanelCard? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'], kind = raw['kind'];
    if (id is! String || id.isEmpty || kind is! String) return null;
    if (!widgetKinds.contains(kind)) return null;
    return PanelCard(id, kind);
  }

  @override
  bool operator ==(Object other) =>
      other is PanelCard && other.id == id && other.kind == kind;
  @override
  int get hashCode => Object.hash(id, kind);
}

/// Confirmed 2026-12-13 structure: two panels by default, each panel is
/// a stack of cards swapped by sliding up/down; one panel shown large
/// when [single] is on. Which cards go in which stack, and their order,
/// is the customer's choice (see [PanelStackEditor]).
class PanelStacks {
  const PanelStacks({
    this.single = false,
    this.first = const [],
    this.second = const [],
    this.firstIndex = 0,
    this.secondIndex = 0,
  });
  final bool single;
  final List<PanelCard> first, second;
  final int firstIndex, secondIndex;

  List<PanelCard> stack(int panel) => panel == 0 ? first : second;
  int indexOf(int panel) => panel == 0 ? firstIndex : secondIndex;

  PanelStacks copyWith({
    bool? single,
    List<PanelCard>? first,
    List<PanelCard>? second,
    int? firstIndex,
    int? secondIndex,
  }) {
    // A card id may exist once only. Legacy data (grid tile + stack
    // entry for the same id, or a duplicated stored stack) must not
    // render the same panel twice; first occurrence wins.
    final seen = <String>{};
    List<PanelCard> clean(List<PanelCard> cards) => [
          for (final card in cards)
            if (seen.add(card.id)) card,
        ];
    int clampIndex(List<PanelCard> cards, int index) =>
        cards.isEmpty ? 0 : index.clamp(0, cards.length - 1);
    final f = clean(first ?? this.first);
    final s = clean(second ?? this.second);
    return PanelStacks(
      single: single ?? this.single,
      first: List.unmodifiable(f),
      second: List.unmodifiable(s),
      firstIndex: clampIndex(f, firstIndex ?? this.firstIndex),
      secondIndex: clampIndex(s, secondIndex ?? this.secondIndex),
    );
  }

  PanelStacks withIndex(int panel, int index) =>
      panel == 0 ? copyWith(firstIndex: index) : copyWith(secondIndex: index);

  PanelStacks addCard(int panel, PanelCard card) => panel == 0
      ? copyWith(first: [...first, card])
      : copyWith(second: [...second, card]);

  PanelStacks removeCard(int panel, int at) {
    final cards = [...stack(panel)]..removeAt(at);
    return panel == 0 ? copyWith(first: cards) : copyWith(second: cards);
  }

  /// Moves a card within its stack ([delta] -1/+1) or to the other
  /// panel when [toOtherPanel] is true.
  PanelStacks moveCard(int panel, int at, int delta,
      {bool toOtherPanel = false}) {
    final cards = [...stack(panel)];
    if (at < 0 || at >= cards.length) return this;
    final card = cards.removeAt(at);
    if (toOtherPanel) {
      final other = [...stack(1 - panel), card];
      return panel == 0
          ? copyWith(first: cards, second: other)
          : copyWith(first: other, second: cards);
    }
    final to = (at + delta).clamp(0, cards.length);
    cards.insert(to, card);
    return panel == 0 ? copyWith(first: cards) : copyWith(second: cards);
  }

  String encode() => jsonEncode({
        'v': 1,
        'single': single,
        'first': [for (final c in first) c.toJson()],
        'second': [for (final c in second) c.toJson()],
        'firstIndex': firstIndex,
        'secondIndex': secondIndex,
      });

  static PanelStacks? decode(String? raw) {
    if (raw == null) return null;
    try {
      final data = jsonDecode(raw);
      if (data is! Map) return null;
      List<PanelCard> cards(Object? value) => [
            if (value is List)
              for (final item in value)
                if (PanelCard.fromJson(item) case final card?) card,
          ];
      final first = cards(data['first']);
      final second = cards(data['second']);
      if (first.isEmpty && second.isEmpty) return null;
      return PanelStacks(
        single: data['single'] == true,
        first: first,
        second: second,
        firstIndex: data['firstIndex'] is int ? data['firstIndex'] as int : 0,
        secondIndex:
            data['secondIndex'] is int ? data['secondIndex'] as int : 0,
      ).copyWith();
    } catch (_) {
      return null;
    }
  }

  /// Derives stacks from a legacy grid board without touching stored
  /// data: tiles whose center is in the left/top half go to the first
  /// panel, the rest to the second, reading order preserved.
  static PanelStacks fromBoard(Board board, {required bool wide}) {
    final tiles = [...board.tiles]..sort((a, b) {
        final byRow = wide ? a.x.compareTo(b.x) : a.y.compareTo(b.y);
        if (byRow != 0) return byRow;
        return wide ? a.y.compareTo(b.y) : a.x.compareTo(b.x);
      });
    final first = <PanelCard>[], second = <PanelCard>[];
    for (final t in tiles) {
      final center = wide ? (t.x + t.w / 2) / board.cols : (t.y + t.h / 2) / board.rows;
      (center <= .5 ? first : second).add(PanelCard(t.id, t.kind));
    }
    if (first.isEmpty && second.isNotEmpty) {
      first.add(second.removeAt(0));
    }
    return PanelStacks(first: first, second: second).copyWith();
  }
}

/// Two-panel (or one-panel) surface. Landscape: left/right panels.
/// Portrait: top/bottom panels. Each panel slides up/down through its
/// card stack; a thin divider and dot indicator are the only chrome —
/// no card backgrounds, spacing and hairlines only.
class PanelStackView extends StatefulWidget {
  const PanelStackView({
    super.key,
    required this.stacks,
    required this.cardBuilder,
    this.onIndexChanged,
    this.interactive = true,
    this.shift = Offset.zero,
  });
  final PanelStacks stacks;
  final Widget Function(PanelCard card) cardBuilder;
  final void Function(int panel, int index)? onIndexChanged;
  final bool interactive;
  /// Burn-in pixel shift applied to card padding.
  final Offset shift;

  @override
  State<PanelStackView> createState() => _PanelStackViewState();
}

class _PanelStackViewState extends State<PanelStackView> {
  final controllers = <int, PageController>{};

  PageController controllerFor(int panel) => controllers.putIfAbsent(
      panel, () => PageController(initialPage: widget.stacks.indexOf(panel)));

  @override
  void didUpdateWidget(PanelStackView old) {
    super.didUpdateWidget(old);
    for (final panel in [0, 1]) {
      final controller = controllers[panel];
      if (controller == null || !controller.hasClients) continue;
      final target = widget.stacks.indexOf(panel);
      final page = controller.page?.round();
      if (page != null && page != target) {
        controller.jumpToPage(target);
      }
    }
  }

  @override
  void dispose() {
    for (final c in controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  Widget panel(int which, bool wide) {
    final cards = widget.stacks.stack(which);
    final label = wide
        ? (which == 0 ? '왼쪽 패널' : '오른쪽 패널')
        : (which == 0 ? '위쪽 패널' : '아래쪽 패널');
    if (cards.isEmpty) {
      return Semantics(
        label: '$label 비어 있음',
        child: Center(
          child: Text('빈 패널',
              style: Theme.of(context).textTheme.labelMedium),
        ),
      );
    }
    final index = widget.stacks.indexOf(which);
    return Semantics(
      label: '$label ${index + 1}/${cards.length}',
      child: Stack(
        fit: StackFit.expand,
        children: [
          PageView.builder(
            key: ValueKey('panel_stack_$which'),
            controller: controllerFor(which),
            scrollDirection: Axis.vertical,
            physics: widget.interactive
                ? const PageScrollPhysics()
                : const NeverScrollableScrollPhysics(),
            itemCount: cards.length,
            onPageChanged: (page) => widget.onIndexChanged?.call(which, page),
            itemBuilder: (context, i) => Padding(
              padding: EdgeInsets.fromLTRB(20 + widget.shift.dx,
                  16 + widget.shift.dy, 20 - widget.shift.dx,
                  16 - widget.shift.dy),
              child: widget.cardBuilder(cards[i]),
            ),
          ),
          if (cards.length > 1)
            Align(
              alignment: wide ? Alignment.centerRight : Alignment.bottomCenter,
              child: Padding(
                padding: EdgeInsets.only(
                    right: wide ? 6 : 0, bottom: wide ? 0 : 6),
                child: Flex(
                  direction: wide ? Axis.vertical : Axis.horizontal,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < cards.length; i++)
                      Container(
                        width: 5,
                        height: 5,
                        margin: const EdgeInsets.all(2.5),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: i == index
                              ? Theme.of(context).colorScheme.primary
                              : Theme.of(context)
                                  .colorScheme
                                  .onSurface
                                  .withAlpha(70),
                        ),
                      ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      final wide = c.maxWidth > c.maxHeight;
      if (widget.stacks.single) return panel(0, wide);
      final hairline = Theme.of(context).dividerColor;
      if (wide) {
        return Row(children: [
          Expanded(child: panel(0, true)),
          VerticalDivider(width: 1, thickness: 1, color: hairline),
          Expanded(child: panel(1, true)),
        ]);
      }
      return Column(children: [
        Expanded(child: panel(0, false)),
        Divider(height: 1, thickness: 1, color: hairline),
        Expanded(child: panel(1, false)),
      ]);
    });
  }
}

/// Customer-chosen stack composition: per panel add / delete / reorder
/// cards and move them between panels; single-panel toggle on top.
/// This is the only editing surface — hairlines and spacing, no card
/// backgrounds, matching the confirmed design.
class PanelStackEditor extends StatelessWidget {
  const PanelStackEditor({
    super.key,
    required this.stacks,
    required this.labels,
    required this.onChanged,
    required this.onAdd,
    this.selectedId,
    this.onCardTap,
  });
  final PanelStacks stacks;
  final Map<String, String> labels;
  final ValueChanged<PanelStacks> onChanged;
  final String? selectedId;

  /// Tapping a card opens its design settings (when it has any).
  final ValueChanged<PanelCard>? onCardTap;

  /// Returns a new card for the panel, or null when cancelled. The
  /// caller owns id creation and any content seeding.
  final Future<PanelCard?> Function(int panel) onAdd;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    Widget section(int panel, String title) {
      final cards = stacks.stack(panel);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 12, 2),
            child: Row(children: [
              Expanded(
                  child: Text(title,
                      style: theme.textTheme.labelMedium
                          ?.copyWith(letterSpacing: 1.2))),
              TextButton.icon(
                onPressed: () async {
                  final card = await onAdd(panel);
                  if (card != null) onChanged(stacks.addCard(panel, card));
                },
                icon: const Icon(Icons.add, size: 16),
                label: const Text('카드 추가'),
              ),
            ]),
          ),
          if (cards.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 6, 20, 10),
              child: Text('카드 없음', style: TextStyle(color: muted)),
            ),
          for (var i = 0; i < cards.length; i++) ...[
            ListTile(
              key: ValueKey('stack_card_${cards[i].id}'),
              contentPadding: const EdgeInsets.only(left: 20, right: 4),
              leading: Text('${i + 1}',
                  style: TextStyle(
                      fontFamily: 'DeskLight',
                      fontSize: 17,
                      fontWeight: FontWeight.w300,
                      color: cards[i].id == selectedId
                          ? theme.colorScheme.primary
                          : muted)),
              title: Text(labels[cards[i].kind] ?? cards[i].kind,
                  style: TextStyle(
                      fontWeight: cards[i].id == selectedId
                          ? FontWeight.w600
                          : FontWeight.w400)),
              subtitle: onCardTap == null
                  ? null
                  : const Text('눌러서 디자인 고르기'),
              onTap: onCardTap == null ? null : () => onCardTap!(cards[i]),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                IconButton(
                  tooltip: '위로',
                  icon: const Icon(Icons.arrow_upward, size: 17),
                  onPressed: i == 0
                      ? null
                      : () => onChanged(stacks.moveCard(panel, i, -1)),
                ),
                IconButton(
                  tooltip: '아래로',
                  icon: const Icon(Icons.arrow_downward, size: 17),
                  onPressed: i == cards.length - 1
                      ? null
                      : () => onChanged(stacks.moveCard(panel, i, 1)),
                ),
                IconButton(
                  tooltip: panel == 0 ? '오른쪽 패널로' : '왼쪽 패널로',
                  icon: Icon(
                      panel == 0 ? Icons.arrow_forward : Icons.arrow_back,
                      size: 17),
                  onPressed: () => onChanged(
                      stacks.moveCard(panel, i, 0, toOtherPanel: true)),
                ),
                IconButton(
                  tooltip: '삭제',
                  icon: const Icon(Icons.delete_outline, size: 17),
                  onPressed: () => onChanged(stacks.removeCard(panel, i)),
                ),
              ]),
            ),
            const Divider(height: 1, indent: 20),
          ],
        ],
      );
    }

    return SafeArea(
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 18, 20, 0),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text('패널 구성',
                  style: TextStyle(
                      fontSize: 22, fontWeight: FontWeight.w300, letterSpacing: -.4)),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 6),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text('각 패널을 위아래로 슬라이드하면 카드가 바뀌어요.',
                  style: TextStyle(color: muted, height: 1.4)),
            ),
          ),
          SwitchListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 20),
            title: const Text('1패널로 크게 보기'),
            subtitle: const Text('첫 번째 패널만 전체 화면으로'),
            value: stacks.single,
            onChanged: (v) => onChanged(stacks.copyWith(single: v)),
          ),
          const Divider(height: 1, indent: 20),
          section(0, '첫 번째 패널'),
          section(1, '두 번째 패널'),
          const SizedBox(height: 20),
        ]),
      ),
    );
  }
}
