import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:teumview/board_store.dart';
import 'package:teumview/dashboard_content.dart';
import 'package:teumview/main.dart';
import 'package:teumview/panel_display.dart';

void main() {
  testWidgets('desk starter keeps the same geometry in dashboard, preview and standby',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final store = BoardStore(prefs);
    await store.initialize();
    await prefs.setBool('standby_enabled', true);
    await prefs.setBool('standby_private', true);
    const sizes = [Size(320, 568), Size(390, 844), Size(640, 320), Size(580, 290)];
    final surfaces = [
      Dashboard(prefs: prefs, surface: Colors.grey, radius: 8, lowPower: true,
        burnin: false, photo: null, onSettings: () {}),
      PanelDisplay(store: store, id: 'default'),
      PanelDisplay(store: store, standby: true),
    ];
    Map<String, Rect> cardRects() => {
      for (final card in tester.widgetList<DashboardContent>(find.byType(DashboardContent)))
        card.tile.kind: tester.getRect(find.byWidget(card)),
    };
    for (final size in sizes) {
      tester.view.physicalSize = size;
      Map<String, Rect>? baseline;
      for (final surface in surfaces) {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpWidget(MaterialApp(home: Scaffold(body: surface)));
        await tester.pumpAndSettle();
        final rects = cardRects();
        expect(rects.keys, unorderedEquals(['clock', 'weather', 'battery', 'agenda', 'timer']));
        if (baseline == null) {
          baseline = rects;
        } else {
          for (final kind in baseline.keys) {
            final actual = rects[kind]!;
            final reference = baseline[kind]!;
            expect(actual.left, closeTo(reference.left, .01));
            expect(actual.top, closeTo(reference.top, .01));
            expect(actual.width, closeTo(reference.width, .01));
            expect(actual.height, closeTo(reference.height, .01));
          }
          expect(find.text('편집'), findsNothing);
        }
        expect(tester.takeException(), isNull);
      }
    }
    await prefs.setBool('standby_private', false);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(MaterialApp(home: Scaffold(
      body: PanelDisplay(store: store, standby: true),
    )));
    await tester.pumpAndSettle();
    expect(cardRects().keys, unorderedEquals(['clock', 'weather', 'battery', 'timer']));
    expect(find.bySemanticsLabel('잠금 중 숨김'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
