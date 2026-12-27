import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'layout.dart';

/// One card in a panel stack. [id] is the existing tile id, so card
/// content (`content_<id>`) and style (`content_style_<id>`) stored by
/// the old grid layout keep working unchanged.
class PanelCard {
  const PanelCard(this.id, this.kind, {this.size = normalSize});
  final String id, kind;

  /// Card size within the panel structure: the visible card's size
  /// sets its panel's share of the screen (compact/normal/large) and
  /// its inner padding. 1 (normal) is the default and is not stored.
  final int size;
  static const compactSize = 0;
  static const normalSize = 1;
  static const largeSize = 2;
  static const sizeLabels = ['작게', '보통', '크게'];

  PanelCard withSize(int value) =>
      PanelCard(id, kind, size: value.clamp(compactSize, largeSize));

  Map<String, dynamic> toJson() =>
      {'id': id, 'kind': kind, if (size != normalSize) 'size': size};
  static PanelCard? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'], kind = raw['kind'];
    if (id is! String || id.isEmpty || kind is! String) return null;
    if (!widgetKinds.contains(kind)) return null;
    final size = raw['size'];
    return PanelCard(id, kind,
        size: size is int
            ? size.clamp(PanelCard.compactSize, PanelCard.largeSize)
            : PanelCard.normalSize);
  }

  @override
  bool operator ==(Object other) =>
      other is PanelCard && other.id == id && other.kind == kind && other.size == size;
  @override
  int get hashCode => Object.hash(id, kind, size);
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
    this.firstRotateSeconds = 0,
    this.secondRotateSeconds = 0,
  });
  final bool single;
  final List<PanelCard> first, second;
  final int firstIndex, secondIndex;

  /// Auto-rotate interval per panel in seconds; 0 is off (default).
  /// Only [rotateOptions] values are kept.
  final int firstRotateSeconds, secondRotateSeconds;
  static const rotateOptions = [0, 10, 30, 60];

  List<PanelCard> stack(int panel) => panel == 0 ? first : second;
  int indexOf(int panel) => panel == 0 ? firstIndex : secondIndex;
  int rotateSeconds(int panel) =>
      panel == 0 ? firstRotateSeconds : secondRotateSeconds;

  PanelStacks copyWith({
    bool? single,
    List<PanelCard>? first,
    List<PanelCard>? second,
    int? firstIndex,
    int? secondIndex,
    int? firstRotateSeconds,
    int? secondRotateSeconds,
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
      firstRotateSeconds:
          _rotate(firstRotateSeconds ?? this.firstRotateSeconds),
      secondRotateSeconds:
          _rotate(secondRotateSeconds ?? this.secondRotateSeconds),
    );
  }

  PanelStacks withIndex(int panel, int index) =>
      panel == 0 ? copyWith(firstIndex: index) : copyWith(secondIndex: index);

  PanelStacks withRotate(int panel, int seconds) => panel == 0
      ? copyWith(firstRotateSeconds: seconds)
      : copyWith(secondRotateSeconds: seconds);

  static int _rotate(int seconds) =>
      rotateOptions.contains(seconds) ? seconds : 0;

  /// Adding shows the new card in the preview right away, so the
  /// editor never looks unchanged after an add.
  PanelStacks addCard(int panel, PanelCard card) => panel == 0
      ? copyWith(first: [...first, card], firstIndex: first.length)
      : copyWith(second: [...second, card], secondIndex: second.length);

  PanelStacks setCardSize(int panel, int at, int size) {
    final cards = [...stack(panel)];
    if (at < 0 || at >= cards.length) return this;
    cards[at] = cards[at].withSize(size);
    return panel == 0 ? copyWith(first: cards) : copyWith(second: cards);
  }

  PanelStacks removeCard(int panel, int at) {
    final cards = [...stack(panel)]..removeAt(at);
    return panel == 0 ? copyWith(first: cards) : copyWith(second: cards);
  }

  /// Reinserts a removed card (delete undo) at its old position and
  /// shows it, so the editor preview confirms the restore. A card
  /// whose id is already present is left alone.
  PanelStacks insertCard(int panel, int at, PanelCard card) {
    if ([...first, ...second].any((c) => c.id == card.id)) return this;
    final cards = [...stack(panel)];
    final index = at.clamp(0, cards.length);
    cards.insert(index, card);
    return panel == 0
        ? copyWith(first: cards, firstIndex: index)
        : copyWith(second: cards, secondIndex: index);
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

  /// Drag-and-drop move: [toIndex] is the insertion point in the
  /// target stack as it looks before the card is removed (dropping on
  /// a chip inserts before it; dropping on the end zone appends).
  PanelStacks moveCardTo(
      int fromPanel, int fromIndex, int toPanel, int toIndex) {
    final source = [...stack(fromPanel)];
    if (fromIndex < 0 || fromIndex >= source.length) return this;
    final card = source.removeAt(fromIndex);
    if (fromPanel == toPanel) {
      var to = toIndex;
      if (to > fromIndex) to--;
      source.insert(to.clamp(0, source.length), card);
      return fromPanel == 0
          ? copyWith(first: source)
          : copyWith(second: source);
    }
    final target = [...stack(toPanel)];
    target.insert(toIndex.clamp(0, target.length), card);
    return fromPanel == 0
        ? copyWith(first: source, second: target)
        : copyWith(first: target, second: source);
  }

  String encode() => jsonEncode({
        'v': 1,
        'single': single,
        'first': [for (final c in first) c.toJson()],
        'second': [for (final c in second) c.toJson()],
        'firstIndex': firstIndex,
        'secondIndex': secondIndex,
        if (firstRotateSeconds != 0) 'firstRotate': firstRotateSeconds,
        if (secondRotateSeconds != 0) 'secondRotate': secondRotateSeconds,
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
        firstRotateSeconds:
            data['firstRotate'] is int ? data['firstRotate'] as int : 0,
        secondRotateSeconds:
            data['secondRotate'] is int ? data['secondRotate'] as int : 0,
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
      final center =
          wide ? (t.x + t.w / 2) / board.cols : (t.y + t.h / 2) / board.rows;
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
/// card stack; a thin divider is the only permanent chrome — no card
/// backgrounds, spacing and hairlines only. The dot indicator beside
/// a panel stays hidden and only flashes briefly when that panel is
/// touched or swiped (2026-12-13), unless [alwaysShowDots] is set for
/// the editor preview.
class PanelStackView extends StatefulWidget {
  const PanelStackView({
    super.key,
    required this.stacks,
    required this.cardBuilder,
    this.onIndexChanged,
    this.interactive = true,
    this.shift = Offset.zero,
    this.autoRotate = true,
    this.alwaysShowDots = false,
    this.rotatePausedPanels = const {},
    this.onUserSwipe,
  });
  final PanelStacks stacks;
  final Widget Function(PanelCard card) cardBuilder;
  final void Function(int panel, int index)? onIndexChanged;
  final bool interactive;

  /// Keep the dot indicators visible (editor preview). On the normal
  /// and standby screens they appear only on touch/swipe, then fade.
  final bool alwaysShowDots;

  /// Honour each panel's auto-rotate interval. Off in the editor
  /// preview so composition stays still while editing.
  final bool autoRotate;

  /// Panels a rule currently holds (see panel_rules.dart):
  /// auto-rotate pauses there so the two never fight.
  final Set<int> rotatePausedPanels;

  /// The user dragged a panel (not a tap, not auto-rotate): rule
  /// switching rests on that panel after a manual swipe.
  final void Function(int panel)? onUserSwipe;

  /// Burn-in pixel shift applied to card padding.
  final Offset shift;

  @override
  State<PanelStackView> createState() => _PanelStackViewState();
}

class _PanelStackViewState extends State<PanelStackView> {
  final controllers = <int, PageController>{};
  final rotateTimers = <int, Timer>{};
  final dotTimers = <int, Timer>{};
  final visibleDotPanels = <int>{};
  final pointerStartY = <int, double>{};

  /// Shows [panel]'s dots briefly, then fades them out again. Called
  /// on pointer down/move/up only, so auto-rotate never flashes them.
  void _flashDots(int panel) {
    if (widget.alwaysShowDots || !mounted) return;
    dotTimers.remove(panel)?.cancel();
    if (!visibleDotPanels.contains(panel)) {
      setState(() => visibleDotPanels.add(panel));
    }
    dotTimers[panel] = Timer(const Duration(milliseconds: 1200), () {
      if (mounted) setState(() => visibleDotPanels.remove(panel));
    });
  }

  PageController controllerFor(int panel) => controllers.putIfAbsent(
      panel, () => PageController(initialPage: widget.stacks.indexOf(panel)));

  @override
  void initState() {
    super.initState();
    _scheduleRotations();
  }

  void _scheduleRotations() {
    for (final panel in [0, 1]) {
      rotateTimers.remove(panel)?.cancel();
      final seconds = widget.stacks.rotateSeconds(panel);
      if (!widget.autoRotate || seconds <= 0) continue;
      if (widget.rotatePausedPanels.contains(panel)) continue;
      if (widget.stacks.stack(panel).length < 2) continue;
      if (widget.stacks.single && panel == 1) continue;
      rotateTimers[panel] =
          Timer(Duration(seconds: seconds), () => _rotate(panel));
    }
  }

  void _rotate(int panel) {
    if (!mounted) return;
    final cards = widget.stacks.stack(panel);
    if (cards.length < 2) return;
    final controller = controllers[panel];
    final current = controller?.positions.length == 1
        ? (controller!.page?.round() ?? widget.stacks.indexOf(panel))
        : widget.stacks.indexOf(panel);
    final next = (current + 1) % cards.length;
    if (controller?.hasClients == true) {
      controller!.animateToPage(next,
          duration: const Duration(milliseconds: 560), curve: Curves.easeInOutCubic);
    } else {
      widget.onIndexChanged?.call(panel, next);
    }
    _scheduleRotations();
  }

  @override
  void didUpdateWidget(PanelStackView old) {
    super.didUpdateWidget(old);
    for (final panel in [0, 1]) {
      final controller = controllers[panel];
      if (controller == null || !controller.hasClients) continue;
      final target = widget.stacks.indexOf(panel);
      // Only follow external index changes. Rebuilds carrying the old
      // index (1s clock tick, standby) must not undo a rotation or a
      // swipe the parent has not stored yet.
      if (target != old.stacks.indexOf(panel) &&
          controller.positions.length == 1 &&
          controller.page?.round() != target) {
        controller.jumpToPage(target);
      }
    }
    if (old.stacks.firstRotateSeconds != widget.stacks.firstRotateSeconds ||
        old.stacks.secondRotateSeconds != widget.stacks.secondRotateSeconds ||
        old.stacks.single != widget.stacks.single ||
        old.autoRotate != widget.autoRotate ||
        old.rotatePausedPanels.length != widget.rotatePausedPanels.length ||
        !old.rotatePausedPanels.containsAll(widget.rotatePausedPanels) ||
        old.stacks.first.length != widget.stacks.first.length ||
        old.stacks.second.length != widget.stacks.second.length) {
      _scheduleRotations();
    }
  }

  @override
  void dispose() {
    for (final t in dotTimers.values) {
      t.cancel();
    }
    for (final t in rotateTimers.values) {
      t.cancel();
    }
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
          child: Text('빈 패널', style: Theme.of(context).textTheme.labelMedium),
        ),
      );
    }
    final index = widget.stacks.indexOf(which);
    return Semantics(
      label: '$label ${index + 1}/${cards.length}',
      // Listener (not a gesture recognizer) so card controls, panel
      // swipes and long-press-to-edit all keep working untouched.
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (e) {
          pointerStartY[which] = e.position.dy;
          _flashDots(which);
        },
        onPointerMove: (_) => _flashDots(which),
        onPointerUp: (e) {
          final start = pointerStartY.remove(which);
          if (start != null && (e.position.dy - start).abs() > 40) {
            HapticFeedback.selectionClick();
            widget.onUserSwipe?.call(which);
          }
          _flashDots(which);
        },
        onPointerCancel: (_) {
          pointerStartY.remove(which);
          _flashDots(which);
        },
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
              onPageChanged: (page) {
                widget.onIndexChanged?.call(which, page);
                _scheduleRotations();
              },
              itemBuilder: (context, i) {
                // Size also breathes inside the panel: compact cards
                // sit in more whitespace, large cards use the edges.
                final inset = switch (cards[i].size) {
                  PanelCard.compactSize => 34.0,
                  PanelCard.largeSize => 10.0,
                  _ => 20.0,
                };
                final vertical = inset * .8;
                final controller = controllerFor(which);
                // Card fade while sliding: the incoming card settles
                // from faint and slightly low, the outgoing one dims.
                // Reduced-motion systems keep the plain slide.
                return AnimatedBuilder(
                  animation: controller,
                  builder: (context, child) {
                    final reduce =
                        MediaQuery.disableAnimationsOf(context);
                    // During a layout flip two PageViews can briefly
                    // share the controller; page is unreadable then.
                    final page = controller.positions.length == 1
                        ? (controller.page ?? index.toDouble())
                        : index.toDouble();
                    final distance = reduce
                        ? 0.0
                        : (page - i).abs().clamp(0.0, 1.0).toDouble();
                    return Opacity(
                      opacity: 1 - 0.55 * distance,
                      child: Transform.translate(
                        offset: Offset(0, 14 * distance),
                        child: child,
                      ),
                    );
                  },
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                        inset + widget.shift.dx,
                        vertical + widget.shift.dy,
                        inset - widget.shift.dx,
                        vertical - widget.shift.dy),
                    child: widget.cardBuilder(cards[i]),
                  ),
                );
              },
            ),
            if (cards.length > 1)
              Align(
                alignment:
                    wide ? Alignment.centerRight : Alignment.bottomCenter,
                child: AnimatedOpacity(
                  key: ValueKey('panel_dots_$which'),
                  opacity:
                      widget.alwaysShowDots || visibleDotPanels.contains(which)
                          ? 1
                          : 0,
                  duration: const Duration(milliseconds: 180),
                  child: IgnorePointer(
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
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      final wide = c.maxWidth > c.maxHeight;
      if (widget.stacks.single) return panel(0, wide);
      final hairline = Theme.of(context).dividerColor;
      // The visible card's size sets its panel's share: a large card
      // takes more of the screen, a compact one leaves room. Both
      // panels at the same size stay equal, as before.
      int flexOf(int which) {
        final cards = widget.stacks.stack(which);
        if (cards.isEmpty) return 3;
        return switch (cards[widget.stacks.indexOf(which)].size) {
          PanelCard.compactSize => 2,
          PanelCard.largeSize => 4,
          _ => 3,
        };
      }

      if (wide) {
        return Row(children: [
          Expanded(flex: flexOf(0), child: panel(0, true)),
          VerticalDivider(width: 1, thickness: 1, color: hairline),
          Expanded(flex: flexOf(1), child: panel(1, true)),
        ]);
      }
      return Column(children: [
        Expanded(flex: flexOf(0), child: panel(0, false)),
        Divider(height: 1, thickness: 1, color: hairline),
        Expanded(flex: flexOf(1), child: panel(1, false)),
      ]);
    });
  }
}

/// Customer-chosen stack composition, made to be obvious at a glance:
/// a live preview of the actual two panels on top, then one chip list
/// per panel (left/right in landscape, top/bottom in portrait). Chips
/// are dragged to reorder or move between panels, tapped for design
/// settings, and removed with their × icon; + adds a card. No
/// up/down/move buttons. Hairlines and spacing only, matching the
/// confirmed design.
class PanelStackEditor extends StatefulWidget {
  const PanelStackEditor({
    super.key,
    required this.stacks,
    required this.labels,
    required this.onChanged,
    required this.onAdd,
    this.selectedId,
    this.onCardTap,
    this.previewBuilder,
    this.onRules,
  });
  final PanelStacks stacks;
  final Map<String, String> labels;
  final ValueChanged<PanelStacks> onChanged;
  final String? selectedId;

  /// Tapping a chip opens its design settings (when it has any).
  final ValueChanged<PanelCard>? onCardTap;

  /// Renders a card exactly as the normal screen does, for the live
  /// preview. Falls back to the card label when not supplied.
  final Widget Function(PanelCard card)? previewBuilder;

  /// Returns a new card for the panel, or null when cancelled. The
  /// caller owns id creation and any content seeding.
  final Future<PanelCard?> Function(int panel) onAdd;

  /// Opens the auto-switch rules editor, when supplied.
  final VoidCallback? onRules;

  @override
  State<PanelStackEditor> createState() => _PanelStackEditorState();
}

class _PanelStackEditorState extends State<PanelStackEditor> {
  /// Deletes a card and offers undo in a snackbar, editor-only: the
  /// normal screen keeps no edit chrome. Undo reinserts into the
  /// *current* stacks (read through [widget] at tap time), so edits
  /// made after the delete are not rolled back with it.
  void _deleteCard(int panel, int index, PanelCard card) {
    final messenger = ScaffoldMessenger.of(context);
    widget.onChanged(widget.stacks.removeCard(panel, index));
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(SnackBar(
      content: Text('${widget.labels[card.kind] ?? card.kind} 카드를 삭제했어요'),
      action: SnackBarAction(
        label: '되돌리기',
        onPressed: () =>
            widget.onChanged(widget.stacks.insertCard(panel, index, card)),
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final stacks = widget.stacks;
    final labels = widget.labels;
    final onChanged = widget.onChanged;
    final onAdd = widget.onAdd;
    final onCardTap = widget.onCardTap;
    final selectedId = widget.selectedId;
    final previewBuilder = widget.previewBuilder;
    final onRules = widget.onRules;
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final accent = theme.colorScheme.primary;
    final hairline = theme.dividerColor;

    Widget chip(int panel, int i, PanelCard card) {
      final selected = card.id == selectedId;
      final body = Container(
        key: ValueKey('stack_card_${card.id}'),
        margin: const EdgeInsets.only(bottom: 8),
        decoration: BoxDecoration(
          border: Border.all(color: selected ? accent : hairline),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(999),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () {
              // Preview follows the tapped chip before the design
              // sheet opens, so both show the same card.
              onChanged(stacks.withIndex(panel, i));
              onCardTap?.call(card);
            },
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 2, 2, 2),
              child: Row(children: [
                Icon(Icons.drag_indicator, size: 16, color: muted),
                const SizedBox(width: 6),
                if (selected) ...[
                  Container(
                    width: 6,
                    height: 6,
                    decoration:
                        BoxDecoration(shape: BoxShape.circle, color: accent),
                  ),
                  const SizedBox(width: 6),
                ],
                Expanded(
                  child: Text(labels[card.kind] ?? card.kind,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontWeight:
                              selected ? FontWeight.w600 : FontWeight.w400)),
                ),
                TextButton(
                  key: ValueKey('stack_size_${card.id}'),
                  style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      minimumSize: const Size(0, 36),
                      padding: const EdgeInsets.symmetric(horizontal: 6)),
                  onPressed: () => onChanged(stacks.setCardSize(panel, i,
                      (card.size + 1) % PanelCard.sizeLabels.length)),
                  child: Text(PanelCard.sizeLabels[card.size],
                      style: TextStyle(color: muted, fontSize: 12)),
                ),
                IconButton(
                  key: ValueKey('stack_delete_${card.id}'),
                  tooltip: '삭제',
                  visualDensity: VisualDensity.compact,
                  constraints:
                      const BoxConstraints(minWidth: 36, minHeight: 36),
                  padding: EdgeInsets.zero,
                  icon: Icon(Icons.close, size: 16, color: muted),
                  onPressed: () => _deleteCard(panel, i, card),
                ),
              ]),
            ),
          ),
        ),
      );
      return DragTarget<_DraggedCard>(
        onAcceptWithDetails: (d) =>
            onChanged(stacks.moveCardTo(d.data.panel, d.data.index, panel, i)),
        builder: (context, candidates, _) => Container(
          decoration: BoxDecoration(
            border: Border(
              top: BorderSide(
                  color: candidates.isEmpty ? Colors.transparent : accent,
                  width: 2),
            ),
          ),
          child: LongPressDraggable<_DraggedCard>(
            data: _DraggedCard(panel, i, card.id),
            feedback: Material(
              color: theme.colorScheme.surface,
              elevation: 6,
              borderRadius: BorderRadius.circular(999),
              child: Container(
                width: 180,
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                decoration: BoxDecoration(
                  border: Border.all(color: accent),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(labels[card.kind] ?? card.kind,
                    maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
            ),
            childWhenDragging: Opacity(opacity: .3, child: body),
            child: body,
          ),
        ),
      );
    }

    Widget section(int panel, String title) {
      final cards = stacks.stack(panel);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 8, 0),
            child: Row(children: [
              Expanded(
                child: Text(title,
                    style: theme.textTheme.labelMedium
                        ?.copyWith(letterSpacing: 1.2)),
              ),
              TextButton.icon(
                style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    minimumSize: const Size(0, 36)),
                onPressed: () async {
                  final card = await onAdd(panel);
                  if (card != null) onChanged(stacks.addCard(panel, card));
                },
                icon: const Icon(Icons.add, size: 16),
                label: const Text('추가'),
              ),
            ]),
          ),
          // Auto-rotate per panel, off by default.
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 16, 2),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                Text('자동 교체', style: TextStyle(color: muted, fontSize: 12)),
                const SizedBox(width: 8),
                for (final seconds in PanelStacks.rotateOptions)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      key: ValueKey('rotate_${panel}_$seconds'),
                      label: Text(seconds == 0
                          ? '꺼짐'
                          : seconds < 60
                              ? '$seconds초'
                              : '1분'),
                      labelStyle: const TextStyle(fontSize: 12),
                      visualDensity: VisualDensity.compact,
                      selected: stacks.rotateSeconds(panel) == seconds,
                      onSelected: (_) =>
                          onChanged(stacks.withRotate(panel, seconds)),
                    ),
                  ),
              ]),
            ),
          ),
          Expanded(
            child: ListView(
              key: ValueKey('stack_list_$panel'),
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              children: [
                for (var i = 0; i < cards.length; i++) chip(panel, i, cards[i]),
                // End drop zone: dropping here appends to this panel.
                DragTarget<_DraggedCard>(
                  onAcceptWithDetails: (d) => onChanged(stacks.moveCardTo(
                      d.data.panel, d.data.index, panel, cards.length)),
                  builder: (context, candidates, _) => Container(
                    key: ValueKey('stack_end_$panel'),
                    height: cards.isEmpty ? 72 : 40,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      border: Border.all(
                          color: candidates.isEmpty ? hairline : accent),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      cards.isEmpty ? '카드 없음 · 여기로 끌어다 놓기' : '여기에 놓으면 맨 뒤로',
                      style: TextStyle(
                          color: candidates.isEmpty ? muted : accent,
                          fontSize: 12),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      );
    }

    return SafeArea(
      child: LayoutBuilder(builder: (context, c) {
        final wide = c.maxWidth > c.maxHeight;
        final compact = c.maxHeight < 460;
        final previewHeight =
            (c.maxHeight * .3).clamp(compact ? 72.0 : 150.0, 260.0);
        return Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 12, 0),
            child: Row(children: [
              const Expanded(
                child: Text('패널 구성',
                    style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w300,
                        letterSpacing: -.4)),
              ),
              Text('1패널로 크게 보기', style: TextStyle(color: muted, fontSize: 13)),
              Switch(
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                value: stacks.single,
                onChanged: (v) => onChanged(stacks.copyWith(single: v)),
              ),
            ]),
          ),
          if (!compact)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 2, 20, 8),
              child: Row(children: [
                Expanded(
                  child: Text('칩을 끌어 순서와 패널을 바꾸세요. 칩을 누르면 디자인을 고를 수 있어요.',
                      style: TextStyle(color: muted, height: 1.4)),
                ),
                if (onRules != null)
                  TextButton.icon(
                    key: const ValueKey('panel_rules_button'),
                    onPressed: onRules,
                    icon: const Icon(Icons.swap_horiz, size: 18),
                    label: const Text('자동 전환 규칙'),
                  ),
              ]),
            ),
          // Live preview: the actual panels, rendered at double size
          // and scaled down so it reads as a miniature of the screen.
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
            child: Container(
              key: const ValueKey('panel_preview'),
              height: previewHeight,
              decoration: BoxDecoration(
                border: Border.all(color: hairline),
                borderRadius: BorderRadius.circular(16),
              ),
              clipBehavior: Clip.antiAlias,
              child: IgnorePointer(
                child: FittedBox(
                  fit: BoxFit.fill,
                  child: SizedBox(
                    width: (c.maxWidth - 32) * 2,
                    height: previewHeight * 2,
                    child: PanelStackView(
                      stacks: stacks,
                      interactive: false,
                      autoRotate: false,
                      // Edit mode: dots may stay visible in the preview.
                      alwaysShowDots: true,
                      cardBuilder: previewBuilder ??
                          (card) => Center(
                                child: Text(labels[card.kind] ?? card.kind,
                                    style: const TextStyle(
                                        fontSize: 28,
                                        fontWeight: FontWeight.w300)),
                              ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: wide
                ? Row(children: [
                    Expanded(child: section(0, '왼쪽 패널')),
                    VerticalDivider(width: 1, thickness: 1, color: hairline),
                    Expanded(child: section(1, '오른쪽 패널')),
                  ])
                : Column(children: [
                    Expanded(child: section(0, '위쪽 패널')),
                    Divider(height: 1, thickness: 1, color: hairline),
                    Expanded(child: section(1, '아래쪽 패널')),
                  ]),
          ),
        ]);
      }),
    );
  }
}

class _DraggedCard {
  const _DraggedCard(this.panel, this.index, this.id);
  final int panel, index;
  final String id;
}
