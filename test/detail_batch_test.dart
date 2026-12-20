import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:teumview/board_store.dart';
import 'package:teumview/main.dart';
import 'package:teumview/music_card.dart';
import 'package:teumview/onboarding.dart';
import 'package:teumview/panel_display.dart';
import 'package:teumview/panel_stack.dart';
import 'package:teumview/phone_cards.dart';

/// Detail batch 2026-12-20: dock orientation lock, onboarding preview
/// = first screen, card-delete undo, standby music/notification data.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  group('dock orientation lock', () {
    test('landscape/portrait lock, auto and unknown stay free', () {
      expect(dockOrientations('landscape'), [
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
      expect(dockOrientations('portrait'), [
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
      ]);
      expect(dockOrientations('auto'), isEmpty);
      expect(dockOrientations(null), isEmpty);
      expect(dockOrientations('sideways'), isEmpty);
    });

    test('applyDockOrientation reaches SystemChrome', () async {
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        calls.add(call);
        return null;
      });
      addTearDown(() =>
          messenger.setMockMethodCallHandler(SystemChannels.platform, null));
      await applyDockOrientation('portrait');
      final call = calls.singleWhere(
          (c) => c.method == 'SystemChrome.setPreferredOrientations');
      expect(call.arguments, ['DeviceOrientation.portraitUp', 'DeviceOrientation.portraitDown']);
    });

    testWidgets('reopening onboarding preselects the current dock',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      OnboardingResult? result;
      await tester.pumpWidget(MaterialApp(
          home: OnboardingPage(
        prefs: prefs,
        initialAccent: AccentTheme.amber,
        initialMode: SkinMode.dark,
        initialAwake: false,
        initialDock: 'portrait',
        now: DateTime(2026, 12, 20, 14),
        initialBatteryLevel: 80,
        onFinished: (r) => result = r,
      )));
      await tester.pumpAndSettle();
      // Walk through without touching the dock choice.
      await tester.tap(find.text('다음'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('다음'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('건너뛰기'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('다음'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('시작하기'));
      await tester.pumpAndSettle();
      expect(result?.dock, 'portrait');
    });
  });

  group('card delete undo', () {
    test('insertCard restores position and index, ignores duplicates', () {
      const a = PanelCard('a', 'clock');
      const b = PanelCard('b', 'timer');
      const c = PanelCard('c', 'agenda');
      final stacks = const PanelStacks(first: [a, c], second: [b])
          .insertCard(0, 1, const PanelCard('x', 'weather'));
      expect(stacks.first.map((e) => e.id), ['a', 'x', 'c']);
      expect(stacks.firstIndex, 1);
      expect(stacks.insertCard(0, 0, a).first.map((e) => e.id),
          ['a', 'x', 'c']);
      // Index clamps to the end.
      expect(
          const PanelStacks(first: [a])
              .insertCard(0, 9, b)
              .first
              .map((e) => e.id),
          ['a', 'b']);
    });

    testWidgets('delete shows undo; undo keeps edits made after delete',
        (tester) async {
      tester.view.physicalSize = const Size(844, 390);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      var stacks = const PanelStacks(
        first: [PanelCard('a', 'clock'), PanelCard('b', 'timer')],
        second: [PanelCard('c', 'agenda')],
      );
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, update) => PanelStackEditor(
              stacks: stacks,
              labels: const {'clock': '시계', 'timer': '타이머', 'agenda': '일정'},
              onChanged: (value) => update(() => stacks = value),
              onAdd: (panel) async => const PanelCard('d', 'weather'),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('stack_delete_b')));
      await tester.pumpAndSettle();
      expect(stacks.first.map((e) => e.id), ['a']);
      expect(find.text('타이머 카드를 삭제했어요'), findsOneWidget);
      expect(find.text('되돌리기'), findsOneWidget);
      // Another edit while the snackbar is up must survive the undo.
      await tester.tap(find.text('추가').first);
      await tester.pumpAndSettle();
      expect(stacks.first.map((e) => e.id), ['a', 'd']);
      await tester.tap(find.text('되돌리기'));
      await tester.pumpAndSettle();
      expect(stacks.first.map((e) => e.id), ['a', 'b', 'd']);
      expect(tester.takeException(), isNull);
    });
  });

  group('standby live data', () {
    Future<BoardStore> standbyStore({required bool showPrivate}) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final store = BoardStore(prefs);
      await store.initialize();
      await prefs.setBool('standby_enabled', true);
      await prefs.setBool('standby_private', showPrivate);
      await store.saveStacks(
          'default',
          const PanelStacks(
            first: [PanelCard('m1', 'music')],
            second: [PanelCard('n1', 'notifications')],
          ));
      return store;
    }

    void mockChannels({required bool locked}) {
      messenger.setMockMethodCallHandler(standbyChannel, (call) async {
        if (call.method == 'locked') return locked;
        return null;
      });
      messenger.setMockMethodCallHandler(musicChannel, (call) async {
        if (call.method == 'snapshot') {
          return {
            'status': 'ready',
            'app': 'com.example.player',
            'title': '겨울밤의 재즈',
            'artist': '테스트 아티스트',
            'playing': true,
            'toggle': true,
            'previous': true,
            'next': true,
          };
        }
        return null;
      });
      messenger.setMockMethodCallHandler(phoneChannel, (call) async {
        if (call.method == 'alerts') {
          return {
            'status': 'ready',
            'rows': [
              {'app': 'com.example.mail', 'label': '메일', 'text': null},
            ],
          };
        }
        return null;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(standbyChannel, null);
        messenger.setMockMethodCallHandler(musicChannel, null);
        messenger.setMockMethodCallHandler(phoneChannel, null);
      });
    }

    testWidgets('standby surface polls music and notification channels',
        (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      tester.view.physicalSize = const Size(844, 390);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      mockChannels(locked: false);
      final store = await standbyStore(showPrivate: false);
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(body: PanelDisplay(store: store, standby: true))));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('겨울밤의 재즈'), findsOneWidget);
      expect(find.bySemanticsLabel('메일'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('locked standby still masks music and notifications',
        (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      tester.view.physicalSize = const Size(844, 390);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      mockChannels(locked: true);
      final store = await standbyStore(showPrivate: false);
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(body: PanelDisplay(store: store, standby: true))));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('겨울밤의 재즈'), findsNothing);
      expect(find.bySemanticsLabel('메일'), findsNothing);
      expect(find.bySemanticsLabel('잠금 중 숨김'), findsNWidgets(2));
      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    });
  });
}
