import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:teumview/board_store.dart';
import 'package:teumview/dashboard_content.dart';
import 'package:teumview/layout.dart';
import 'package:teumview/new_cards.dart';
import 'package:teumview/panel_stack.dart';
import 'package:teumview/skin.dart';

Widget host(Widget child, {Size size = const Size(420, 300)}) => MaterialApp(
      theme: ThemeData.dark(),
      home: Scaffold(
        body: Center(
            child:
                SizedBox(width: size.width, height: size.height, child: child)),
      ),
    );

void main() {
  test('sun times for Seoul in winter and summer are plausible', () {
    final winter = sunTimes(
        DateTime(2026, 12, 13), 37.57, 126.98, const Duration(hours: 9))!;
    // Seoul mid-December: sunrise about 07:38, sunset about 17:15.
    expect(winter.sunrise, inInclusiveRange(7 * 60 + 30, 7 * 60 + 48));
    expect(winter.sunset, inInclusiveRange(17 * 60 + 5, 17 * 60 + 25));
    final summer = sunTimes(
        DateTime(2026, 6, 21), 37.57, 126.98, const Duration(hours: 9))!;
    expect(summer.sunrise, lessThan(winter.sunrise));
    expect(summer.sunset, greaterThan(winter.sunset));
    expect(sunTimes(DateTime(2026, 12, 21), 89, 0, Duration.zero), isNull);
    expect(parseCoordinates('37.57,126.98'), (37.57, 126.98));
    expect(parseCoordinates('nope'), isNull);
  });

  test('alarm setting rolls to tomorrow and parses defensively', () {
    final now = DateTime(2026, 12, 13, 22, 30);
    expect(
        const AlarmSetting(7, 0).nextFrom(now), DateTime(2026, 12, 14, 7, 0));
    expect(
        const AlarmSetting(23, 0).nextFrom(now), DateTime(2026, 12, 13, 23, 0));
    expect(AlarmSetting.parse('{"hour":7,"minute":30}')?.minute, 30);
    expect(AlarmSetting.parse('{"hour":99,"minute":0}'), isNull);
    expect(AlarmSetting.parse(''), isNull);
    expect(untilText(now, DateTime(2026, 12, 14, 7)), '8시간 30분 뒤');
  });

  test('steps baseline handles first day, counting, and reboot', () {
    final now = DateTime(2026, 12, 13, 12);
    final first = resolveSteps(null, 50000, now);
    expect(first.today, 0);
    final counted = resolveSteps(first.stored, 58240, now);
    expect(counted.today, 8240);
    // Reboot: counter resets below the baseline, today is kept.
    final rebooted = resolveSteps(counted.stored, 120, now);
    expect(rebooted.today, 8240);
    expect(resolveSteps(rebooted.stored, 220, now).today, 8340);
    // Next day starts a fresh baseline.
    final tomorrow =
        resolveSteps(counted.stored, 59000, now.add(const Duration(days: 1)));
    expect(tomorrow.today, 0);
    expect(stepsGoal('{"goal":8000}'), 8000);
    expect(stepsGoal('junk'), 10000);
  });

  test('focus stats record once per completion and sum the week', () {
    final monday = DateTime(2026, 12, 7, 10); // Monday
    var stats = const FocusStats().record(monday, 25, 1000);
    stats = stats.record(monday, 25, 1000); // duplicate end: ignored
    expect(stats.on(monday).minutes, 25);
    expect(stats.on(monday).sessions, 1);
    stats = stats.record(DateTime(2026, 12, 13, 10), 50, 2000); // Sunday
    expect(stats.weekOf(DateTime(2026, 12, 13)).minutes, 75);
    expect(stats.weekOf(DateTime(2026, 12, 14)).minutes, 0);
    final restored = FocusStats.parse(stats.encode());
    expect(restored.on(monday).minutes, 25);
    expect(FocusStats.parse('junk').on(monday).minutes, 0);
    expect(minutesDurationText(100), '1시간 40분');
  });

  test('quote defaults rotate by day and own text wins', () {
    final day = DateTime(2026, 12, 13);
    expect(quoteFor('', day), isIn(defaultQuotes));
    expect(quoteFor('  내 문장  ', day), '내 문장');
    expect(quoteFor('', day.add(const Duration(days: 1))),
        isNot(quoteFor('', day)));
  });

  testWidgets('alarm card prefers the system alarm, else app time',
      (tester) async {
    final now = DateTime(2026, 12, 13, 22, 0);
    await tester.pumpWidget(host(AlarmCard(
      raw: const AlarmSetting(6, 30).encode(),
      now: now,
      design: 'time',
      save: (_) async {},
      systemAlarm: () async => DateTime(2026, 12, 14, 7, 15),
    )));
    await tester.pump();
    expect(find.text('07:15'), findsOneWidget);
    expect(find.textContaining('시스템 알람'), findsOneWidget);

    await tester.pumpWidget(host(AlarmCard(
      key: const ValueKey('app-alarm'),
      raw: const AlarmSetting(6, 30).encode(),
      now: now,
      design: 'remain',
      save: (_) async {},
      systemAlarm: () async => null,
    )));
    await tester.pump();
    expect(find.text('8시간 30분 뒤'), findsOneWidget);
    expect(find.textContaining('앱 내 표시용'), findsOneWidget);
  });

  testWidgets('sun card reuses weather coordinates from another card',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'panel_stacks_default': jsonEncode({
        'first': [
          {'id': 'w1', 'kind': 'weather'},
          {'id': 's1', 'kind': 'sun'},
        ],
        'second': [],
      }),
      'content_w1': '37.57,126.98',
    });
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(host(DashboardContent(
      tile: const Tile('s1', 'sun', 0, 0, 1, 1),
      prefs: prefs,
      now: DateTime(2026, 12, 13, 12),
      editing: false,
    )));
    await tester.pump();
    expect(find.text('일출'), findsOneWidget);
    expect(find.textContaining('낮 '), findsOneWidget);
    expect(find.text('위치 없음'), findsNothing);
  });

  testWidgets('steps card shows honest permission and ok states',
      (tester) async {
    Map<String, dynamic>? baseline;
    await tester.pumpWidget(host(StepsCard(
      raw: '',
      design: 'count',
      save: (_) async {},
      baseline: () => baseline,
      saveBaseline: (value) async => baseline = value,
      loader: () async => (StepsStatus.permission, null),
      requester: () async => true,
    )));
    await tester.pump();
    expect(find.text('권한 필요'), findsOneWidget);

    await tester.pumpWidget(host(StepsCard(
      key: const ValueKey('steps-ok'),
      raw: '{"goal":10000}',
      design: 'count',
      save: (_) async {},
      baseline: () => {
        'date': FocusStats.dayKey(DateTime.now()),
        'base': 50000,
        'today': 0
      },
      saveBaseline: (value) async => baseline = value,
      loader: () async => (StepsStatus.ok, 58240),
    )));
    await tester.pump();
    await tester.pump();
    expect(find.text('8240'), findsOneWidget);
    expect(baseline?['today'], 8240);
  });

  testWidgets('focus stats and quote cards render quietly', (tester) async {
    final now = DateTime(2026, 12, 13, 12);
    final stats = const FocusStats().record(now, 100, 42);
    await tester.pumpWidget(
        host(FocusStatsCard(stats: stats, now: now, design: 'today')));
    expect(find.text('1시간 40분'), findsOneWidget);

    await tester.pumpWidget(host(QuoteCard(
        raw: '천천히, 그러나 멈추지 않고.', now: now, design: 'center', save: null)));
    expect(find.text('천천히, 그러나 멈추지 않고.'), findsOneWidget);
  });

  test('card size persists, clamps, and legacy data defaults to normal', () {
    const stacks = PanelStacks(first: [
      PanelCard('a', 'clock'),
      PanelCard('b', 'weather', size: PanelCard.largeSize),
    ], second: [
      PanelCard('c', 'agenda', size: PanelCard.compactSize),
    ]);
    final restored = PanelStacks.decode(stacks.encode())!;
    expect(restored.first[0].size, PanelCard.normalSize);
    expect(restored.first[1].size, PanelCard.largeSize);
    expect(restored.second[0].size, PanelCard.compactSize);
    // Normal size is not written, so old stored stacks stay identical.
    expect(stacks.encode(), isNot(contains('"id":"a","kind":"clock","size"')));
    final legacy = PanelStacks.decode(
        '{"first":[{"id":"x","kind":"clock","size":99}],"second":[]}')!;
    expect(legacy.first.single.size, PanelCard.largeSize);
    final resized = stacks.setCardSize(0, 0, PanelCard.largeSize);
    expect(resized.first[0].size, PanelCard.largeSize);
    expect(stacks.setCardSize(0, 9, 2), stacks);
  });

  testWidgets('editor chip cycles card size', (tester) async {
    var stacks = const PanelStacks(
      first: [PanelCard('a', 'clock')],
      second: [PanelCard('b', 'agenda')],
    );
    await tester.pumpWidget(host(
      StatefulBuilder(builder: (context, update) {
        return PanelStackEditor(
          stacks: stacks,
          labels: widgetLabels,
          onChanged: (value) => update(() => stacks = value),
          onAdd: (_) async => null,
        );
      }),
      size: const Size(900, 700),
    ));
    await tester.pump();
    expect(find.text('보통'), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('stack_size_a')));
    await tester.pump();
    expect(stacks.first.single.size, PanelCard.largeSize);
    expect(find.text('크게'), findsOneWidget);
  });

  test('theme presets are complete combinations and photo dim clamps', () {
    expect(ThemePreset.presets.length, greaterThanOrEqualTo(5));
    for (final preset in ThemePreset.presets) {
      expect(preset.clockDesign, isNotEmpty);
      expect(ThemePreset.byId(preset.id), preset);
    }
    expect(ThemePreset.byId('nope'), isNull);
    expect(photoDimFromStored(null), photoDimDefault);
    expect(photoDimFromStored(2), 0.85);
    expect(photoDimFromStored(-1), 0);
    expect(photoDimFromStored(double.nan), photoDimDefault);
  });

  test('preset, photo dim, and personal records follow backup rules', () async {
    SharedPreferences.setMockInitialValues({
      'theme_preset': 'mint_dot',
      'photo_dim': 0.6,
      'focus_stats': '{"days":{},"lastEnd":1}',
      'steps_baseline': '{"date":"2026-12-13","base":1,"today":2}',
    });
    final prefs = await SharedPreferences.getInstance();
    final store = BoardStore(prefs);
    await store.initialize();
    final plain = store.export();
    expect(plain, contains('theme_preset'));
    expect(plain, contains('photo_dim'));
    expect(plain, isNot(contains('focus_stats')));
    expect(plain, isNot(contains('steps_baseline')));
    final personal = store.export(includePersonal: true);
    expect(personal, contains('focus_stats'));
    await prefs.clear();
    await store.restore(personal);
    expect(prefs.getString('theme_preset'), 'mint_dot');
    expect(prefs.getDouble('photo_dim'), 0.6);
    expect(prefs.getString('focus_stats'), contains('lastEnd'));
  });
}
