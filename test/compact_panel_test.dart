import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:teumview/dashboard_content.dart';
import 'package:teumview/calendar_widgets.dart';
import 'package:teumview/google_calendar_service.dart';
import 'package:teumview/focus_timer.dart';
import 'package:teumview/layout.dart';

void main() {
  Widget card(Widget content, Size size) => MaterialApp(
      home: Scaffold(
          body: Center(child: SizedBox.fromSize(size: size, child: content))));
  testWidgets(
      'compact agenda reveals the full cached title and calendar controls',
      (tester) async {
    final now = DateTime.now();
    const title = '다음 주 프로젝트 일정 조율과 담당자별 준비 사항 검토';
    final event = CalendarEvent(
        id: 'sample',
        calendarId: 'test',
        title: title,
        start: now,
        end: now.add(const Duration(hours: 1)),
        allDay: false);
    SharedPreferences.setMockInitialValues({
      CalendarService.cacheKey: jsonEncode([event.toJson()])
    });
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
        card(AgendaPanel(prefs: prefs, editing: false), const Size(112, 60)));
    await tester.tap(find.bySemanticsLabel(RegExp('일정 펼치기')));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.text(title)).maxLines, isNull);
    expect(tester.getRect(find.byTooltip('일정 옵션')).height,
        greaterThanOrEqualTo(48));
    expect(tester.takeException(), isNull);
  });
  for (final design in ['digits', 'ring', 'track']) {
    testWidgets('compact $design timer opens full size playback controls',
        (tester) async {
      String value = '';
      await tester.pumpWidget(card(
          FocusFace(
              clock: const FocusClock(''),
              now: DateTime.now(),
              design: design,
              save: (v) => value = v),
          const Size(92, 60)));
      expect(find.byType(IconButton), findsNothing);
      await tester.tap(find.text('25:00'));
      await tester.pumpAndSettle();
      final action = find.widgetWithText(ListTile, '시작');
      expect(tester.getRect(action).height, greaterThanOrEqualTo(48));
      await tester.tap(action);
      await tester.pumpAndSettle();
      expect(value, startsWith('end:'));
      await tester.pumpWidget(card(
          FocusFace(
              clock: FocusClock(value),
              now: DateTime.now(),
              design: design,
              save: (v) => value = v),
          const Size(240, 140)));
      final pause = find.byTooltip('일시정지');
      expect(tester.getRect(pause).height, greaterThanOrEqualTo(48));
      await tester.tap(pause);
      await tester.pump();
      expect(value, startsWith('left:'));
      await tester.tap(find.byTooltip('25분으로 초기화'));
      expect(value, '');
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets('small task and memo keep editable content accessible',
      (tester) async {
    SharedPreferences.setMockInitialValues(
        {'content_t': '[{"text":"준비","done":false}]', 'content_m': '이전 메모'});
    final prefs = await SharedPreferences.getInstance();
    Widget body(String id, String kind) => card(
        DashboardContent(
            key: ValueKey(id),
            tile: Tile(id, kind, 0, 0, 1, 1),
            prefs: prefs,
            now: DateTime.now(),
            editing: false),
        const Size(92, 60));
    await tester.pumpWidget(body('t', 'tasks'));
    await tester.tap(find.text('준비'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('준비').last);
    await tester.pump();
    expect((jsonDecode(prefs.getString('content_t')!) as List).first['done'],
        true);
    await tester.tap(find.byTooltip('할 일 추가'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), '새 할 일');
    await tester.tap(find.text('저장'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('새 할 일'), findsOneWidget);
    await tester.pumpWidget(body('m', 'memo'));
    await tester.tap(find.text('이전 메모'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), '수정 완료');
    await tester.tap(find.text('저장'));
    await tester.pumpAndSettle();
    expect(prefs.getString('content_m'), '수정 완료');
    expect(find.text('수정 완료'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
