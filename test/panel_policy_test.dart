import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:teumview/panel_appearance.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:teumview/board_store.dart';
import 'package:teumview/panel_display.dart';
import 'package:teumview/focus_timer.dart';

void main() {
  test(
    'seeding preserves edits and uses the same card across orientations',
    () async {
      SharedPreferences.setMockInitialValues({});
      final store = BoardStore(await SharedPreferences.getInstance());
      await store.initialize();
      for (final id in store.ids) {
        final board = store.load(id, true);
        expect(board.tiles.every(board.fits), isTrue);
        expect(
          board.tiles.map((t) => t.id),
          store.load(id, false).tiles.map((t) => t.id),
        );
      }
      await store.rename('planner', '학교');
      await store.initialize();
      expect(store.name('planner'), '학교');
    },
  );
  test('standby respects opt in, night override and deletion', () async {
    SharedPreferences.setMockInitialValues({});
    final s = BoardStore(await SharedPreferences.getInstance());
    await s.initialize();
    expect(standbyTarget(s, 23), isNull);
    await s.prefs.setBool('standby_enabled', true);
    expect(standbyTarget(s, 23), 'default');
    await s.prefs.setString('standby_night', 'focus');
    expect(standbyTarget(s, 6), 'focus');
    expect(standbyTarget(s, 7), 'default');
    await s.delete('focus');
    expect(standbyTarget(s, 23), 'default');
    await s.delete('default');
    expect(standbyTarget(s, 13), isNull);
  });
  test('default backup excludes personal records and optional export excludes calendar cache', () async {
    SharedPreferences.setMockInitialValues({});
    final s = BoardStore(await SharedPreferences.getInstance());
    await s.initialize();
    final id = s.load('planner', true).tiles.last.id;
    await s.prefs.setString('content_$id', '비공개');
    await s.prefs.setString('google_calendar_cache', '제목 원문');
    await s.prefs.setString(
      'custom_skin',
      jsonEncode({'photo': '/private/path.png'}),
    );
    final ordinary = s.export();
    expect(ordinary, isNot(contains('비공개')));
    expect(ordinary, isNot(contains('/private/')));
    final personal = s.export(includePersonal: true);
    expect(personal, contains('비공개'));
    expect(personal, isNot(contains('제목 원문')));
  });
  test(
    'legacy panel set data still renders and preserves manual data',
    () async {
      SharedPreferences.setMockInitialValues({});
      final s = BoardStore(await SharedPreferences.getInstance());
      await s.initialize();
      final b = s.load('planner', true);
      final memo = b.tiles.firstWhere((t) => t.kind == 'memo');
      await s.prefs.setString('content_${memo.id}', '주간 회의');
      final view = PanelAppearance(s, 'planner');
      final before = s.export(includePersonal: true);
      expect(s.export(includePersonal: true), before);
      // Simulate a panel that had the legacy moon set applied before the
      // design finalization: it must keep rendering, not break.
      await s.prefs.setString(
        'board_set_planner',
        jsonEncode({
          'wall': 'moon',
          'inputs': {memo.id: s.prefs.getString('content_style_${memo.id}')},
        }),
      );
      expect(view.wall, 'moon');
      expect(view.face(memo.id, 'memo').rgb,
          legacyPanelSets.last.surface.toARGB32());
      expect(s.load('planner', true).encode(), b.encode());
      expect(s.prefs.getString('content_${memo.id}'), '주간 회의');
      await s.prefs.setString(
        'content_style_${memo.id}',
        '{"design":"line","color":4294967295,"opacity":0}',
      );
      expect(view.face(memo.id, 'memo').opacity, 0);
      await s.create(copy: 'planner');
      expect(PanelAppearance(s, s.active).wall, 'moon');
      expect(s.load(s.active, true).tiles.last.id, isNot(memo.id));
    },
  );
  testWidgets('unknown lock state masks private panel contents by default', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final s = BoardStore(await SharedPreferences.getInstance());
    await s.initialize();
    final memo = s.load('planner', true).tiles.firstWhere((t) => t.kind == 'memo');
    await s.prefs.setString('content_${memo.id}', '비공개 일정 제목');
    await s.saveStacks('planner', s.loadStacks('planner').copyWith(firstIndex: 1));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PanelDisplay(store: s, id: 'planner', standby: true),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('비공개 일정 제목'), findsNothing);
    expect(find.byIcon(Icons.lock_outline), findsNWidgets(2));
    await tester.pumpWidget(const SizedBox.shrink());
  });
  test('focus countdown can pause and resume across restarts', () {
    final now = DateTime(2026, 11, 29, 12);
    final running = FocusClock(const FocusClock('').toggle(now));
    final later = now.add(const Duration(minutes: 4));
    expect(running.seconds(later), 1260);
    final paused = FocusClock(running.toggle(later));
    expect(paused.seconds(later.add(const Duration(hours: 1))), 1260);
    expect(
      FocusClock(paused.toggle(later))
          .seconds(later.add(const Duration(seconds: 10))),
      1250,
    );
  });
}
