import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:teumview/companion_cards.dart';
import 'package:teumview/desk_cards.dart';
import 'package:teumview/execution_modes.dart';
import 'package:teumview/layout.dart';

Widget host(Widget child, {Size size = const Size(420, 300)}) => MaterialApp(
      theme: ThemeData.dark(),
      home: Scaffold(
        body: Center(
            child:
                SizedBox(width: size.width, height: size.height, child: child)),
      ),
    );

class _RealHttp extends HttpOverrides {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('new kinds are registered with three expressions each', () {
    for (final kind in ['aiStatus', 'webhook', 'action']) {
      expect(widgetKinds, contains(kind));
      expect(deskDesigns[kind]?.length, greaterThanOrEqualTo(3), reason: kind);
      // Feed/action contents are personal: masked while locked.
      expect(isPrivateCard(kind, null), isTrue, reason: kind);
    }
  });

  test('feed payload merges, validates and keeps provenance', () {
    final now = DateTime(2026, 12, 26, 18, 42);
    final feed = const CompanionFeed().applyPayload({
      'source': '내 PC',
      'state': 'waiting',
      'title': '승인 대기',
      'value': 42,
      'quota': 140,
      'resetAt': '2026-12-26T21:00:00',
      'sessions': [
        {'name': '작업 1', 'state': 'working'},
        {'name': '', 'state': 'working'},
        {'name': '작업 2', 'state': 'bogus'},
      ],
    }, now);
    expect(feed.waitingApproval, isTrue);
    expect(feed.value, '42');
    expect(feed.quotaPercent, 100); // clamped, never over 100
    expect(feed.sessions.length, 2);
    expect(feed.sessions.last.state, isNull); // unknown state dropped
    expect(feed.provenance, '내 PC · 18:42 수신');

    // Omitted fields keep their last value; explicit null clears.
    final next = feed.applyPayload(
        {'state': 'done', 'title': null}, now.add(const Duration(minutes: 5)));
    expect(next.aiState, 'done');
    expect(next.title, isNull);
    expect(next.value, '42');
    expect(next.quotaPercent, 100);

    // Round trip through storage keeps the same reading.
    final restored = CompanionFeed.parse(feed.encode());
    expect(restored.aiState, 'waiting');
    expect(restored.receivedAt, now);
    expect(CompanionFeed.parse('not json').isEmpty, isTrue);
    expect(CompanionFeed.parse(null).isEmpty, isTrue);
  });

  test('reset countdown wording', () {
    final now = DateTime(2026, 12, 26, 18, 42);
    expect(resetCountdown(now.add(const Duration(hours: 2, minutes: 13)), now),
        '2시간 13분');
    expect(resetCountdown(now.add(const Duration(minutes: 13)), now), '13분');
    expect(resetCountdown(now.subtract(const Duration(minutes: 1)), now), '곧');
  });

  test('action config validates url, timer and count', () {
    final config = ActionConfig.parse(jsonEncode({
      'actions': [
        {'label': '문서', 'type': 'url', 'value': 'https://example.com'},
        {'label': '나쁜 주소', 'type': 'url', 'value': 'file:///etc/passwd'},
        {'label': '25분', 'type': 'timer', 'value': '25'},
        {'label': '0분', 'type': 'timer', 'value': '0'},
        {'label': '앱', 'type': 'app', 'value': 'com.example.app'},
        {'label': '다섯째', 'type': 'timer', 'value': '5'},
      ],
    }));
    expect(config.actions.map((a) => a.label), ['문서', '25분', '앱', '다섯째']);
    expect(ActionConfig.parse('junk').actions, isEmpty);
  });

  testWidgets('ai and webhook faces render, including small panels',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      companionFeedKey: const CompanionFeed().applyPayload({
        'source': '내 PC',
        'state': 'waiting',
        'title': '명령 실행 전 확인',
        'detail': 'git push',
        'value': '42',
        'quota': 63,
        'resetAt': '2026-12-26T21:00:00',
        'sessions': [
          {'name': '틈뷰 작업', 'state': 'waiting'},
          {'name': '그리글 작업', 'state': 'working'},
        ],
      }, DateTime(2026, 12, 26, 18, 42)).encode(),
    });
    final prefs = await SharedPreferences.getInstance();
    final now = DateTime(2026, 12, 26, 18, 45);
    for (final size in [const Size(420, 300), const Size(180, 84)]) {
      for (final design in ['line', 'sessions', 'quota']) {
        await tester.pumpWidget(host(
            AiStatusCard(
                prefs: prefs,
                now: now,
                design: design,
                active: false,
                editing: true),
            size: size));
        expect(tester.takeException(), isNull, reason: 'ai $design $size');
      }
      for (final design in ['value', 'line', 'source']) {
        await tester.pumpWidget(host(
            WebhookCard(
                prefs: prefs,
                now: now,
                design: design,
                active: false,
                editing: true),
            size: size));
        expect(tester.takeException(), isNull, reason: 'hook $design $size');
      }
    }
    await tester.pumpWidget(host(AiStatusCard(
        prefs: prefs, now: now, design: 'line', active: false, editing: true)));
    expect(find.text('승인 대기'), findsOneWidget);
    // Eyebrow and provenance both carry the source now (A안).
    expect(find.textContaining('내 PC'), findsWidgets);
  });

  testWidgets('empty faces are honest, action faces render', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final now = DateTime(2026, 12, 26, 18, 45);
    await tester.pumpWidget(host(AiStatusCard(
        prefs: prefs, now: now, design: 'line', active: false, editing: true)));
    expect(find.textContaining('연결 대기 중'), findsOneWidget);

    final raw = const ActionConfig(actions: [
      CardAction('문서 열기', 'url', 'https://example.com'),
      CardAction('25분', 'timer', '25'),
      CardAction('메모 앱', 'app', 'com.example.memo'),
    ]).encode();
    for (final size in [const Size(420, 300), const Size(180, 84)]) {
      for (final design in ['list', 'pair', 'single']) {
        await tester.pumpWidget(host(
            ActionCard(
                raw: raw,
                design: design,
                now: now,
                editing: true,
                save: (_) async {}),
            size: size));
        expect(tester.takeException(), isNull, reason: 'action $design $size');
      }
    }
    await tester.pumpWidget(host(ActionCard(
        raw: '', design: 'list', now: now, editing: true, save: (_) async {})));
    expect(find.textContaining('눌러서 추가'), findsOneWidget);
  });

  test('webhook receiver requires the pairing code and stores the feed',
      () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final receiver = WebhookReceiver.instance;
    receiver.acquire(prefs);
    addTearDown(receiver.resetForTest);
    // Wait for the bind to finish.
    for (var i = 0; i < 50 && !receiver.running; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(receiver.running, isTrue);
    final code = WebhookReceiver.pairingCode(prefs);

    Future<int> post(String? headerCode, Object body) async {
      final client = HttpClient();
      try {
        final request = await client.post('127.0.0.1', webhookPort, '/hook');
        if (headerCode != null) {
          request.headers.set('x-teumview-code', headerCode);
        }
        request.headers.contentType = ContentType.json;
        request.write(jsonEncode(body));
        final response = await request.close();
        await response.drain<void>();
        return response.statusCode;
      } finally {
        client.close(force: true);
      }
    }

    // flutter_test mocks HttpClient by default; use the real one so
    // this exercises the actual receiver socket.
    await HttpOverrides.runZoned(() async {
      expect(await post(null, {'state': 'waiting'}), 401);
      expect(await post('000000', {'state': 'waiting'}), 401);
      expect(await post(code, {'source': '테스트 PC', 'state': 'waiting'}), 200);
    }, createHttpClient: _RealHttp().createHttpClient);
    final feed = CompanionFeed.parse(prefs.getString(companionFeedKey));
    expect(feed.waitingApproval, isTrue);
    expect(feed.source, '테스트 PC');
  });
  test('approval queue is FIFO across sessions and never resurrects', () {
    final now = DateTime(2026, 12, 26, 19, 0);
    ApprovalRequest req(String id, String session) =>
        ApprovalRequest.fromPayload({
          'id': id,
          'session': session,
          'tool': 'Bash',
          'detail': 'git push',
          'replyTo': 'http://192.168.0.20:5000/decision',
          'token': 'tok-$id',
          'expiresAt':
              now.add(const Duration(seconds: 110)).millisecondsSinceEpoch,
        }, now, '192.168.0.20')!;
    var queue = const ApprovalQueue()
        .enqueue(req('a', '틈뷰 작업'))
        .enqueue(req('b', '그리글 작업'))
        .enqueue(req('c', '틈뷰 작업'));
    expect(queue.pendingAt(now).map((r) => r.id), ['a', 'b', 'c']);
    queue = queue.markDecided('a', 'allow', now, acknowledged: true);
    expect(queue.pendingAt(now).map((r) => r.id), ['b', 'c']);
    expect(queue.byId('a')?.decision, 'allow');
    // A re-sent decided id does not come back as pending.
    queue = queue.enqueue(req('a', '틈뷰 작업'));
    expect(queue.pendingAt(now).map((r) => r.id), ['b', 'c']);
    // Expiry drops pending requests; decided records linger for polling.
    final later = now.add(const Duration(minutes: 3));
    expect(queue.pruned(later).pendingAt(later), isEmpty);
    expect(queue.pruned(later).byId('a')?.decision, 'allow');
  });

  test('approval payload validation pins the reply host to the sender', () {
    final now = DateTime(2026, 12, 26, 19, 0);
    Map<String, dynamic> payload(String replyTo) => {
          'id': 'x',
          'session': '작업',
          'replyTo': replyTo,
          'token': 'tok',
        };
    expect(
        ApprovalRequest.fromPayload(
            payload('http://192.168.0.20:5000/decision'), now, '192.168.0.20'),
        isNotNull);
    // Another host, https, or userinfo: rejected, never queued.
    expect(
        ApprovalRequest.fromPayload(
            payload('http://10.0.0.9:5000/decision'), now, '192.168.0.20'),
        isNull);
    expect(
        ApprovalRequest.fromPayload(
            payload('https://192.168.0.20/decision'), now, '192.168.0.20'),
        isNull);
    expect(
        ApprovalRequest.fromPayload({'id': 'x'}, now, '192.168.0.20'), isNull);
    // Expiry is clamped into a sane window.
    final clamped = ApprovalRequest.fromPayload(
        {...payload('http://192.168.0.20/decision'), 'expiresAt': 0},
        now,
        '192.168.0.20')!;
    expect(clamped.expiresAt, now.add(const Duration(seconds: 10)));
  });

  testWidgets('approval face shows queue, session and two-tap approve',
      (tester) async {
    final now = DateTime(2026, 12, 26, 19, 0);
    ApprovalRequest req(String id, String session, String detail) =>
        ApprovalRequest(
          id: id,
          sessionName: session,
          tool: 'Bash',
          detail: detail,
          cwd: '~/teumview',
          source: '내 PC',
          requestedAt: now,
          expiresAt: now.add(const Duration(seconds: 95)),
          replyTo: 'http://127.0.0.1:1/decision',
          token: 'tok-$id',
        );
    final queue = ApprovalQueue(requests: [
      req('a', '틈뷰 작업', 'git push origin main'),
      req('b', '그리글 작업', 'rm -rf build'),
    ]);
    SharedPreferences.setMockInitialValues({
      companionFeedKey: const CompanionFeed()
          .applyPayload({'source': '내 PC', 'state': 'waiting'}, now).encode(),
    });
    final prefs = await SharedPreferences.getInstance();
    await queue.save(prefs);
    await tester.pumpWidget(host(AiStatusCard(
        prefs: prefs, now: now, design: 'line', active: true, editing: false)));
    expect(find.text('승인 대기'), findsOneWidget);
    expect(find.textContaining('승인 1/2'), findsOneWidget);
    expect(find.textContaining('틈뷰 작업 · Bash'), findsOneWidget);
    expect(find.textContaining('git push'), findsOneWidget);
    expect(find.textContaining('다음: 그리글 작업'), findsOneWidget);
    expect(find.text('거부'), findsOneWidget);
    expect(find.text('PC에서'), findsOneWidget);
    // First tap only arms; nothing is decided yet.
    await tester.tap(find.text('승인'));
    await tester.pump();
    expect(find.text('정말 승인할까요?'), findsOneWidget);
    expect(ApprovalQueue.load(prefs).byId('a')?.decision, isNull);
    await tester.tap(find.text('취소'));
    await tester.pump();
    expect(find.text('거부'), findsOneWidget);
    // Next request cycles the view without deciding anything.
    await tester.tap(find.text('다음 요청'));
    await tester.pump();
    expect(find.textContaining('그리글 작업 · Bash'), findsOneWidget);
    expect(find.textContaining('승인 2/2'), findsOneWidget);
  });

  test('receiver queues approvals and serves decisions for polling', () async {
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

    Future<int> call(String method, String path, Object? body) async {
      final client = HttpClient();
      try {
        final request =
            await client.open(method, '127.0.0.1', webhookPort, path);
        request.headers.set('x-teumview-code', code);
        if (body != null) {
          request.headers.contentType = ContentType.json;
          request.write(jsonEncode(body));
        }
        final response = await request.close();
        await response.drain<void>();
        return response.statusCode;
      } finally {
        client.close(force: true);
      }
    }

    await HttpOverrides.runZoned(() async {
      // Reply host must be the sender (127.0.0.1 here).
      expect(
          await call('POST', '/approval', {
            'id': 'bad',
            'session': '작업',
            'replyTo': 'http://10.0.0.9/decision',
            'token': 'tok',
          }),
          400);
      expect(
          await call('POST', '/approval', {
            'id': 'ok1',
            'session': '틈뷰 작업',
            'tool': 'Bash',
            'detail': 'git push',
            'source': '내 PC',
            'replyTo': 'http://127.0.0.1:9/decision',
            'token': 'tok1',
          }),
          202);
      expect(
          await call('POST', '/approval', {
            'id': 'ok2',
            'session': '그리글 작업',
            'replyTo': 'http://127.0.0.1:9/decision',
            'token': 'tok2',
          }),
          202);
    }, createHttpClient: _RealHttp().createHttpClient);

    var queue = ApprovalQueue.load(prefs);
    expect(queue.requests.map((r) => r.id), ['ok1', 'ok2']);
    final feed = CompanionFeed.parse(prefs.getString(companionFeedKey));
    expect(feed.waitingApproval, isTrue);

    // Decide ok1 (callback target is dead, so it stays for retry),
    // then the companion can still poll the answer.
    final acknowledged = await HttpOverrides.runZoned(
        () => sendApprovalDecision(prefs, queue.byId('ok1')!, 'allow'),
        createHttpClient: _RealHttp().createHttpClient);
    expect(acknowledged, isFalse);
    queue = queue.markDecided('ok1', 'allow', DateTime.now(),
        acknowledged: acknowledged);
    await queue.save(prefs);
    expect(queue.byId('ok1')?.sendFailed, isTrue);

    await HttpOverrides.runZoned(() async {
      final client = HttpClient();
      try {
        final request =
            await client.get('127.0.0.1', webhookPort, '/approval/ok1');
        request.headers.set('x-teumview-code', code);
        final response = await request.close();
        final body = jsonDecode(await utf8.decodeStream(response));
        expect(body['decision'], 'allow');
      } finally {
        client.close(force: true);
      }
      // Withdrawal removes the other request quietly.
      expect(await call('POST', '/approval/cancel', {'id': 'ok2'}), 200);
    }, createHttpClient: _RealHttp().createHttpClient);
    expect(ApprovalQueue.load(prefs).byId('ok2'), isNull);
  });
}
