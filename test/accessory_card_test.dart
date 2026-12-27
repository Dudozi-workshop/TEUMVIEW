import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teumview/accessory_card.dart';
import 'package:teumview/desk_cards.dart';

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(accessoryChannel, null));
  Widget view({bool active = true, double width = 200, double height = 130}) =>
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: width,
            height: height,
            child: AccessoryCard(phone: 74, charging: true, active: active),
          ),
        ),
      );
  test('keeps existing battery designs and restores devices', () {
    for (final id in ['bar', 'ring', 'devices']) {
      expect(DeskStyle.read('battery', '{"design":"$id"}').design, id);
    }
  });
  testWidgets('phone remains visible when nearby permission is denied', (
    tester,
  ) async {
    final calls = <String>[];
    messenger.setMockMethodCallHandler(accessoryChannel, (c) async {
      calls.add(c.method);
      return c.method == 'allow' ? false : {'status': 'permission'};
    });
    await tester.pumpWidget(view());
    await tester.pumpAndSettle();
    expect(calls, ['devices']);
    expect(find.text('내 휴대폰'), findsOneWidget);
    expect(find.text('74%'), findsWidgets);
    await tester.tap(find.text('주변 기기 권한 필요'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('권한 허용'));
    await tester.pumpAndSettle();
    expect(calls, contains('allow'));
    expect(find.text('74%'), findsWidgets);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('valid zero, unknown level, audio-only connection and removal', (
    tester,
  ) async {
    final queried = <String>[];
    var items = <Map<String, Object>>[
      {'id': 'a', 'name': '워치', 'readable': true},
      {'id': 'b', 'name': 'AirPods', 'readable': false},
      {'id': 'c', 'name': '이어폰', 'readable': true},
    ];
    messenger.setMockMethodCallHandler(accessoryChannel, (c) async {
      if (c.method == 'devices') return {'status': 'ready', 'items': items};
      queried.add(c.arguments['id']);
      return c.arguments['id'] == 'a' ? 0 : 255;
    });
    await tester.pumpWidget(view());
    await tester.pumpAndSettle();
    expect(queried, unorderedEquals(['a', 'c']));
    expect(find.text('워치'), findsOneWidget);
    expect(find.text('0%'), findsOneWidget);
    expect(find.text('AirPods'), findsOneWidget);
    expect(find.text('이어폰'), findsOneWidget);
    expect(find.text('연결됨'), findsNWidgets(2));
    items = [];
    await tester.pump(const Duration(seconds: 30));
    await tester.pump();
    expect(find.text('연결된 기기 없음'), findsOneWidget);
    expect(find.textContaining('워치'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('compact card opens complete list', (tester) async {
    messenger.setMockMethodCallHandler(
      accessoryChannel,
      (c) async => {
        'status': 'ready',
        'items': [
          {'id': 'a', 'name': 'A'},
          {'id': 'b', 'name': 'B'},
        ],
      },
    );
    await tester.pumpWidget(view(width: 95, height: 50));
    await tester.pumpAndSettle();
    await tester.tap(find.text('외 1개'));
    await tester.pumpAndSettle();
    expect(find.text('B'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('preview and paused app make no requests', (tester) async {
    var count = 0;
    messenger.setMockMethodCallHandler(accessoryChannel, (c) async {
      count++;
      return {'status': 'off'};
    });
    await tester.pumpWidget(view(active: false));
    await tester.pump(const Duration(minutes: 1));
    expect(count, 0);
    await tester.pumpWidget(view());
    await tester.pumpAndSettle();
    expect(count, 1);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(const Duration(minutes: 2));
    expect(count, 1);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(count, 2);
    await tester.pumpWidget(const SizedBox());
  });
}
