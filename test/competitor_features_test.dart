import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teumview/desk_cards.dart';
import 'package:teumview/execution_modes.dart';
import 'package:teumview/live_card.dart';
import 'package:teumview/panel_stack.dart';

void main() {
  test('auto-rotate defaults off, persists, rejects unknown intervals', () {
    const stacks = PanelStacks(
      first: [PanelCard('a', 'clock'), PanelCard('b', 'timer')],
      second: [PanelCard('c', 'agenda')],
    );
    expect(stacks.rotateSeconds(0), 0);
    expect(stacks.rotateSeconds(1), 0);
    final set = stacks.withRotate(0, 30).withRotate(1, 60);
    final restored = PanelStacks.decode(set.encode())!;
    expect(restored.rotateSeconds(0), 30);
    expect(restored.rotateSeconds(1), 60);
    expect(stacks.withRotate(0, 7).rotateSeconds(0), 0);
    // Legacy stored stacks without rotate keys decode as off.
    final legacy = PanelStacks.decode(jsonEncode({
      'v': 1,
      'first': [
        {'id': 'a', 'kind': 'clock'}
      ],
      'second': <Object>[],
    }))!;
    expect(legacy.rotateSeconds(0), 0);
  });

  testWidgets('panel auto-rotates on its interval, other panel stays',
      (tester) async {
    var stacks = const PanelStacks(
      first: [PanelCard('a', 'clock'), PanelCard('b', 'timer')],
      second: [PanelCard('c', 'agenda'), PanelCard('d', 'weather')],
    ).withRotate(0, 10);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(
          builder: (context, update) => PanelStackView(
            stacks: stacks,
            onIndexChanged: (panel, index) =>
                update(() => stacks = stacks.withIndex(panel, index)),
            cardBuilder: (card) => Center(child: Text(card.kind)),
          ),
        ),
      ),
    ));
    expect(find.text('clock'), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
    expect(find.text('timer'), findsOneWidget);
    expect(find.text('agenda'), findsOneWidget);
    expect(stacks.firstIndex, 1);
    expect(stacks.secondIndex, 0);
    // Wraps around on the next interval.
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
    expect(find.text('clock'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('editor sets per-panel auto-rotate', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 600);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var stacks = const PanelStacks(
      first: [PanelCard('a', 'clock')],
      second: [PanelCard('c', 'agenda')],
    );
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(
          builder: (context, update) => PanelStackEditor(
            stacks: stacks,
            labels: const {'clock': '시계', 'agenda': '일정'},
            onChanged: (value) => update(() => stacks = value),
            onAdd: (_) async => null,
          ),
        ),
      ),
    ));
    expect(find.text('자동 교체'), findsNWidgets(2));
    await tester.tap(find.byKey(const ValueKey('rotate_1_30')));
    await tester.pumpAndSettle();
    expect(stacks.rotateSeconds(0), 0);
    expect(stacks.rotateSeconds(1), 30);
  });

  test('night tap lifts dimming briefly, then cap returns', () {
    final now = DateTime(2026, 12, 13, 23);
    final until = now.add(nightBrightenFor);
    expect(
        effectiveBrightness(0.8,
            dimming: true, brightenedUntil: until, now: now),
        0.8);
    expect(
        effectiveBrightness(null,
            dimming: true, brightenedUntil: until, now: now),
        0.5);
    expect(
        effectiveBrightness(0.8,
            dimming: true,
            brightenedUntil: until,
            now: until.add(const Duration(seconds: 1))),
        0.12);
    expect(effectiveBrightness(0.8, dimming: true, now: now), 0.12);
  });

  test('clock favorites persist and cycle only favorites', () {
    var style = const DeskStyle('light', deskDefaultSurface, 100);
    expect(style.cycleFavorite(1), isNull);
    style = style.toggleFavorite('light').toggleFavorite('dot');
    expect(style.favorites, ['light', 'dot']);
    final restored = DeskStyle.read('clock', style.encode());
    expect(restored.favorites, ['light', 'dot']);
    expect(restored.cycleFavorite(1)!.design, 'dot');
    expect(restored.cycleFavorite(-1)!.design, 'dot');
    expect(
        restored.copyWith(design: 'dot').cycleFavorite(1)!.design, 'light');
    // Current face not a favorite: swipe lands on a favorite.
    expect(restored.copyWith(design: 'bold').cycleFavorite(1)!.design,
        'light');
    expect(restored.toggleFavorite('dot').favorites, ['light']);
    // Unknown favorite ids in stored data are dropped, never crash.
    final dirty = DeskStyle.read(
        'clock',
        jsonEncode({
          'design': 'light',
          'color': deskDefaultSurface,
          'opacity': 100,
          'favorites': ['dot', 'nope', 3],
        }));
    expect(dirty.favorites, ['dot']);
  });

  test('live card picks earliest, skips visible and dismissed', () {
    final now = DateTime(2026, 12, 13, 12);
    LiveCandidate cand(String id, String kind, int minutes) => LiveCandidate(
          card: PanelCard(id, kind),
          label: kind,
          triggerAt: now.add(Duration(minutes: minutes)),
          key: '$id@$minutes',
        );
    final candidates = [cand('t', 'timer', 20), cand('a', 'agenda', 5)];
    expect(
        pickLiveCard(candidates, visibleCardIds: const {})!.card.id, 'a');
    expect(pickLiveCard(candidates, visibleCardIds: const {'a'})!.card.id,
        't');
    expect(
        pickLiveCard(candidates,
            visibleCardIds: const {}, dismissedKey: 'a@5')!.card.id,
        't');
    expect(
        pickLiveCard(candidates, visibleCardIds: const {'a', 't'}), isNull);
  });

  test('running timer detection from stored content', () {
    final now = DateTime(2026, 12, 13, 12);
    final end = now.add(const Duration(minutes: 10));
    expect(runningTimerEnd('timer', 'end:${end.millisecondsSinceEpoch}', now),
        end);
    expect(runningTimerEnd('timer', 'left:600', now), isNull);
    expect(
        runningTimerEnd(
            'quickTimer',
            jsonEncode({'end': end.millisecondsSinceEpoch}),
            now),
        end);
    expect(runningTimerEnd('clock', 'end:${end.millisecondsSinceEpoch}', now),
        isNull);
    final past = now.subtract(const Duration(minutes: 1));
    expect(
        runningTimerEnd('timer', 'end:${past.millisecondsSinceEpoch}', now),
        isNull);
  });
}
