import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:teumview/companion_cards.dart';
import 'package:teumview/desk_cards.dart';
import 'package:teumview/execution_modes.dart';
import 'package:teumview/layout.dart';
import 'package:teumview/panel_rules.dart';
import 'package:teumview/panel_stack.dart';

PanelStacks stacks() => const PanelStacks(
      first: [PanelCard('c1', 'clock'), PanelCard('c2', 'weather')],
      second: [
        PanelCard('c3', 'agenda'),
        PanelCard('c4', 'music'),
        PanelCard('c5', 'aiStatus'),
      ],
      firstIndex: 0,
      secondIndex: 0,
    );

PanelRule rule(String id, String condition, int panel, String kind,
        {String? param, bool enabled = true}) =>
    PanelRule(
        id: id,
        condition: condition,
        param: param,
        panel: panel,
        kind: kind,
        enabled: enabled);

class _RealHttp extends HttpOverrides {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final t0 = DateTime(2026, 12, 26, 19, 0);

  test('pcStatus kind is registered with three expressions, masked locked',
      () {
    expect(widgetKinds, contains('pcStatus'));
    expect(deskDesigns['pcStatus']?.length, greaterThanOrEqualTo(3));
    // Foreground app names are personal: masked while locked.
    expect(isPrivateCard('pcStatus', null), isTrue);
  });

  test('pc status payload merges, clamps and keeps provenance', () {
    final status = const PcStatus().applyPayload({
      'source': '내 PC',
      'cpu': 142,
      'mem': 63.4,
      'battery': 78,
      'charging': true,
      'netDown': 1258291,
      'netUp': -5,
      'app': 'Zoom',
      'meeting': true,
      'title': '비밀 문서 제목',
    }, t0);
    expect(status.cpuPercent, 100);
    expect(status.memPercent, 63.4);
    expect(status.netUpBps, 0);
    expect(status.app, 'Zoom');
    expect(status.meeting, isTrue);
    expect(status.provenance, '내 PC · 19:00 수신');
    expect(status.freshAt(t0.add(const Duration(seconds: 60))), isTrue);
    expect(status.freshAt(t0.add(const Duration(minutes: 5))), isFalse);
    // Round trip; explicit null clears the app.
    final parsed = PcStatus.parse(status.encode());
    expect(parsed.cpuPercent, 100);
    expect(parsed.applyPayload({'app': null}, t0).app, isNull);
    expect(formatRate(1258291), '1.2 MB/s');
    expect(formatRate(307200), '300 KB/s');
  });

  test('meeting rule overrides display only, then releases after grace', () {
    final engine = RuleEngine();
    final rules = [rule('r1', 'meeting', 1, 'music')];
    const meeting = RuleContext(pcFresh: true, meeting: true, pcApp: 'Zoom');
    const idle = RuleContext(pcFresh: true, meeting: false, pcApp: 'Code');

    final held = engine.evaluate(
        rules: rules, stacks: stacks(), context: meeting, now: t0);
    expect(held.overrides, {1: 1}); // music is second card of panel 2
    expect(held.pausedPanels, {1});
    // Stored index untouched: restore is automatic.
    expect(effectiveStacks(stacks(), held).secondIndex, 1);
    expect(stacks().secondIndex, 0);

    // Flicker: still held inside the grace window.
    final flicker = engine.evaluate(
        rules: rules,
        stacks: stacks(),
        context: idle,
        now: t0.add(const Duration(seconds: 5)));
    expect(flicker.overrides, {1: 1});

    // Past grace: released back to the user's card.
    final released = engine.evaluate(
        rules: rules,
        stacks: stacks(),
        context: idle,
        now: t0.add(const Duration(seconds: 30)));
    expect(released.overrides, isEmpty);
    expect(released.pausedPanels, isEmpty);
  });

  test('stale PC data and missing target card match nothing', () {
    final engine = RuleEngine();
    final stale = engine.evaluate(
      rules: [rule('r1', 'meeting', 1, 'music')],
      stacks: stacks(),
      context: const RuleContext(pcFresh: false, meeting: true),
      now: t0,
    );
    expect(stale.overrides, isEmpty);

    final missing = engine.evaluate(
      rules: [rule('r2', 'charging', 0, 'music')], // music not in panel 1
      stacks: stacks(),
      context: const RuleContext(phoneCharging: true),
      now: t0,
    );
    expect(missing.overrides, isEmpty);
  });

  test('priority order, pcApp fragment and disabled rules', () {
    final engine = RuleEngine();
    final outcome = engine.evaluate(
      rules: [
        rule('off', 'charging', 1, 'agenda', enabled: false),
        rule('app', 'pcApp', 1, 'aiStatus', param: 'code'),
        rule('meet', 'meeting', 1, 'music'),
      ],
      stacks: stacks(),
      context: const RuleContext(
          pcFresh: true, meeting: true, pcApp: 'Visual Studio Code'),
      now: t0,
    );
    // First enabled matching rule wins: pcApp before meeting.
    expect(outcome.overrides, {1: 2});
  });

  test('manual swipe rests the rule instead of fighting the user', () {
    final engine = RuleEngine();
    final rules = [rule('r1', 'meeting', 1, 'music')];
    const meeting = RuleContext(pcFresh: true, meeting: true);
    engine.evaluate(rules: rules, stacks: stacks(), context: meeting, now: t0);

    // Rule-driven jump to the target is not a manual swipe.
    expect(engine.noteIndexChanged(1, 1, t0), isFalse);
    // User drags away: landing elsewhere is manual and rests rules.
    engine.noteUserSwipe(1, t0);
    expect(engine.noteIndexChanged(1, 2, t0), isTrue);
    final resting = engine.evaluate(
        rules: rules,
        stacks: stacks(),
        context: meeting,
        now: t0.add(const Duration(minutes: 5)));
    expect(resting.overrides, isEmpty);
    // After the rest, the still-true condition takes over again.
    final resumed = engine.evaluate(
        rules: rules,
        stacks: stacks(),
        context: meeting,
        now: t0.add(const Duration(minutes: 11)));
    expect(resumed.overrides, {1: 1});
  });

  test('rules persist per board and reject malformed rows', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await savePanelRules(prefs, 'default', [
      rule('r1', 'pcApp', 1, 'music', param: 'Zoom'),
      rule('r2', 'charging', 0, 'weather', enabled: false),
    ]);
    final loaded = loadPanelRules(prefs, 'default');
    expect(loaded.length, 2);
    expect(loaded.first.param, 'Zoom');
    expect(loaded.last.enabled, isFalse);
    expect(loadPanelRules(prefs, 'other'), isEmpty);

    await prefs.setString('panel_rules_default',
        '[{"id":"x","condition":"bogus","panel":0,"kind":"clock"},'
        '{"id":"y","condition":"meeting","panel":9,"kind":"music"}]');
    final cleaned = loadPanelRules(prefs, 'default');
    expect(cleaned.length, 1);
    expect(cleaned.single.panel, 0); // unknown panel falls back to first
  });

  testWidgets('pc status faces render at small panel size', (tester) async {
    SharedPreferences.setMockInitialValues({
      pcStatusKey: const PcStatus(
        source: '내 PC',
        cpuPercent: 42,
        memPercent: 63,
        batteryPercent: 78,
        charging: true,
        netDownBps: 1258291,
        netUpBps: 307200,
        app: 'Zoom',
        meeting: true,
      ).applyPayload({}, t0).encode(),
    });
    final prefs = await SharedPreferences.getInstance();
    for (final design in ['bars', 'big', 'app']) {
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 180,
              height: 84,
              child: PcStatusCard(
                  prefs: prefs,
                  now: t0,
                  design: design,
                  active: false,
                  editing: false),
            ),
          ),
        ),
      ));
      expect(tester.takeException(), isNull, reason: design);
    }
    expect(find.text('Zoom'), findsWidgets);
  });

  test('receiver stores pc status on /pc with pairing code', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final receiver = WebhookReceiver.instance;
    receiver.acquire(prefs);
    addTearDown(receiver.resetForTest);
    for (var i = 0; i < 50 && !receiver.running; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(receiver.running, isTrue);
    final code = WebhookReceiver.pairingCode(prefs);
    await HttpOverrides.runZoned(() async {
      final client = HttpClient();
      try {
        final request = await client.post('127.0.0.1', webhookPort, '/pc');
        request.headers.set('x-teumview-code', code);
        request.headers.contentType = ContentType.json;
        request.write(jsonEncode(
            {'source': '내 PC', 'cpu': 42, 'app': 'Zoom', 'meeting': true}));
        final response = await request.close();
        await response.drain<void>();
        expect(response.statusCode, 200);
      } finally {
        client.close(force: true);
      }
    }, createHttpClient: _RealHttp().createHttpClient);
    final status = PcStatus.parse(prefs.getString(pcStatusKey));
    expect(status.cpuPercent, 42);
    expect(status.meeting, isTrue);
    expect(status.app, 'Zoom');
  });

  testWidgets('rules editor adds a rule through the dialog', (tester) async {
    List<PanelRule>? saved;
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData.dark(),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showPanelRules(
              context,
              rules: const [],
              stacks: stacks(),
              labels: const {'music': '음악', 'agenda': '일정'},
              onChanged: (rules) => saved = rules,
            ),
            child: const Text('열기'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('열기'));
    await tester.pumpAndSettle();
    expect(find.text('자동 전환 규칙'), findsOneWidget);
    await tester.tap(find.text('규칙 추가'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('저장'));
    await tester.pumpAndSettle();
    expect(saved, isNotNull);
    expect(saved!.length, 1);
    expect(saved!.single.condition, 'meeting');
    expect(saved!.single.panel, 1);
  });
}
