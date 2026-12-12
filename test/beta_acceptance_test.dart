import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:teumview/board_store.dart';
import 'package:teumview/google_calendar_service.dart';
import 'package:teumview/layout.dart';
import 'package:teumview/panel_display.dart';
import 'package:teumview/tile_frame.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  test('recover stored panels if an older installation has an empty index',
      () async {
    final board = Board.preset(true, 'focus').encode();
    SharedPreferences.setMockInitialValues({
      'intro_seen': true,
      'dashboard_ids': <String>[],
      'active_dashboard': 42,
      'board_old_true': board,
      'content_note': '원본'
    });
    final prefs = await SharedPreferences.getInstance(),
        store = BoardStore(prefs);
    await store.initialize();
    expect(store.ids, ['old']);
    expect(store.active, 'old');
    expect(store.load('old', true).encode(), board);
    expect(prefs.getString('content_note'), '원본');
  });
  for (final size in [const Size(96, 60), const Size(22, 22)]) {
    testWidgets(
        'two holds move the body and an edge drag only resizes at $size',
        (tester) async {
      bool selected = false;
      final changes = <Alignment?>[];
      final offsets = <Offset>[];
      var bodyTaps = 0;
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: Center(
                  child: StatefulBuilder(
                      builder: (context, update) => SizedBox.fromSize(
                          size: size,
                          child: TileFrame(
                            editing: selected,
                            selected: selected,
                            surface: Colors.grey,
                            radius: 6,
                            content: InkWell(
                                onTap: () => bodyTaps++,
                                child: const SizedBox.expand()),
                            select: () => update(() => selected = true),
                            preview: (_, __) {},
                            commit: (offset, edge) {
                              changes.add(edge);
                              offsets.add(offset);
                            },
                          )))))));
      final center = tester.getCenter(find.byType(TileFrame));
      Future<void> holdMove() async {
        final g = await tester.startGesture(center);
        await tester.pump(const Duration(milliseconds: 550));
        await tester.pump();
        await g.moveBy(const Offset(37, 12));
        await g.up();
        await tester.pump();
      }

      await holdMove();
      expect(selected, isTrue);
      expect(changes, isEmpty);
      await holdMove();
      expect(changes, [null]);
      expect(offsets.first, const Offset(37, 12));
      final edge = find.byKey(const ValueKey('resize_1.0_0.0'));
      final g = await tester.startGesture(tester.getCenter(edge));
      await g.moveBy(const Offset(30, 0));
      await tester.pump();
      await g.up();
      await tester.pump();
      expect(changes, [null, Alignment.centerRight]);
      expect(offsets.last.dx, closeTo(30, 1));
      expect(bodyTaps, 0);
      final cancel = await tester.startGesture(tester.getCenter(edge));
      await cancel.moveBy(const Offset(32, 0));
      await cancel.cancel();
      await tester.pump();
      expect(changes.length, 2);
      expect(tester.takeException(), isNull);
    });
  }

  test(
      'device calendar permission, selection, revocation and disconnect ignore late results',
      () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final service = CalendarService.instance;
    final channel = CalendarService.channel;
    bool allowed = false, slow = false;
    final waiting = Completer<List<Object>>();
    final entered = Completer<void>();
    final rows = [
      for (final id in ['7', '8'])
        {
          'id': '1',
          'calendarId': id,
          'title': '검수 일정',
          'begin': 1000,
          'end': 3600000,
          'allDay': false
        }
    ];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'request') return allowed;
      if (!allowed) throw PlatformException(code: 'permission');
      if (call.method == 'list')
        return [
          {'id': '7', 'label': '선택한 일정'}
        ];
      expect(call.method, 'events');
      expect(call.arguments['ids'], ['7']);
      if (slow) {
        entered.complete();
        return waiting.future;
      }
      return rows;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await expectLater(
        service.connectDevice(prefs), throwsA(isA<PlatformException>()));
    expect(service.device(prefs), false);
    allowed = true;
    expect((await service.connectDevice(prefs)).single.id, '7');
    await service.saveSelected(prefs, ['7']);
    expect((await service.refresh(prefs)).single.calendarId, '7');
    expect(service.cached(prefs).single.title, '검수 일정');
    expect(prefs.getString(CalendarService.cacheKey), isNull);
    expect(BoardStore(prefs).export(includePersonal: true),
        isNot(contains('google_calendar')));
    allowed = false;
    await service.refreshDeviceQuietly(prefs);
    expect(service.cached(prefs), isEmpty);
    allowed = true;
    slow = true;
    final request = service.refresh(prefs);
    await entered.future;
    await service.disconnect(prefs);
    waiting.complete(rows);
    expect(await request, isEmpty);
    expect(service.cached(prefs), isEmpty);
  });

  testWidgets(
      'standby hides private content again if lock detection stops responding',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance(),
        store = BoardStore(prefs);
    await store.initialize();
    final Tile memo = store.load('planner', true).tiles.firstWhere((t) => t.kind == 'memo');
    await prefs.setString('content_${memo.id}', '개인 메모');
    await store.saveStacks('planner', store.loadStacks('planner').copyWith(firstIndex: 1));
    bool failed = false;
    messenger.setMockMethodCallHandler(standbyChannel, (call) async {
      if (failed) throw PlatformException(code: 'unknown');
      return false;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(standbyChannel, null));
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: PanelDisplay(store: store, id: 'planner', standby: true))));
    await tester.pumpAndSettle();
    expect(find.text('개인 메모'), findsOneWidget);
    failed = true;
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(find.text('개인 메모'), findsNothing);
    expect(find.byIcon(Icons.lock_outline), findsNWidgets(2));
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
