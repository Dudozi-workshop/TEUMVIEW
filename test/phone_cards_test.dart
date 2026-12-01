import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teumview/phone_cards.dart';
import 'package:teumview/world_clock.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final bus = binding.defaultBinaryMessenger;
  tearDown(() => bus.setMockMethodCallHandler(phoneChannel, null));
  test('world clock handles daylight saving and a different calendar date', () {
    expect(cityTime('America/New_York', DateTime.utc(2026, 7, 1, 12)).hour, 8);
    expect(cityTime('America/New_York', DateTime.utc(2026, 1, 1, 12)).hour, 7);
    expect(cityTime('Asia/Seoul', DateTime.utc(2026, 12, 31, 18)).year, 2027);
  });
  testWidgets(
    'favorite launches the assigned package when the tile is tapped',
    (tester) async {
      String? launched;
      bus.setMockMethodCallHandler(phoneChannel, (c) async {
        if (c.method == 'launch') launched = c.arguments['app'];
        return null;
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 200,
                height: 120,
                child: ShortcutCard(
                  contact: false,
                  raw: '{"app":"test.music","label":"음악 앱"}',
                  save: (_) async {},
                  editing: false,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('음악 앱'));
      await tester.pumpAndSettle();
      expect(launched, 'test.music');
    },
  );
  testWidgets(
    'icon mode never requests notification text and preview is opt-in',
    (tester) async {
      final requests = <bool>[];
      bus.setMockMethodCallHandler(phoneChannel, (c) async {
        if (c.method == 'alerts') {
          final preview = c.arguments['preview'] as bool;
          requests.add(preview);
          return {
            'status': 'ready',
            'rows': [
              {'app': 'mail', 'label': '메일', 'text': preview ? '새 메시지' : null},
            ],
          };
        }
        return null;
      });
      Widget card(bool preview) => MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 240,
            height: 120,
            child: NotificationCard(active: true, preview: preview),
          ),
        ),
      );
      await tester.pumpWidget(card(false));
      await tester.pumpAndSettle();
      expect(find.text('새 메시지'), findsNothing);
      await tester.pumpWidget(card(true));
      await tester.pumpAndSettle();
      expect(find.text('새 메시지'), findsOneWidget);
      expect(requests, [false, true]);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
