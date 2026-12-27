import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'phone_cards.dart';

/// Companion cards added 2026-12-26 (PhoneBox benchmark, pattern only):
/// AI status, webhook receiver, and touch actions. The phone stays a
/// quiet panel — thin type, hairlines, one point color — while a PC or
/// script on the same Wi-Fi pushes values in.
///
/// Approvals (same day, second batch): a PC companion process blocked
/// in a Codex/Claude Code `PermissionRequest` hook POSTs the request
/// here; the user taps 승인/거부/PC에서 on the panel and the decision
/// goes back to that companion, which returns it from the hook. Many
/// chats at once means many hook processes — each request carries its
/// own id, session and one-time token, and the phone keeps one FIFO
/// queue across all of them. No "always allow" on the phone, and a
/// request nobody answers expires back to the PC prompt.

const companionFeedKey = 'companion_feed';
const pcStatusKey = 'pc_status';
const companionCodeKey = 'webhook_pairing_code';
const approvalQueueKey = 'approval_queue';
const approvalDoneKey = 'approval_decided';
const webhookPort = 8765;

String _two(int n) => n.toString().padLeft(2, '0');

/// AI session states a sender may report. Unknown values are dropped
/// rather than guessed.
const aiStates = {'working', 'waiting', 'done', 'idle'};

String aiStateLabel(String? state) => switch (state) {
      'working' => '작업 중',
      'waiting' => '승인 대기',
      'done' => '완료',
      _ => '대기',
    };

/// The last values pushed to this phone, with where they came from.
/// Quota/reset are shown exactly as the sender reported them, never
/// presented as an official figure.
class CompanionFeed {
  const CompanionFeed({
    this.source,
    this.receivedAt,
    this.title,
    this.value,
    this.detail,
    this.aiState,
    this.sessions = const [],
    this.quotaPercent,
    this.resetAt,
  });

  final String? source;
  final DateTime? receivedAt;
  final String? title;
  final String? value;
  final String? detail;
  final String? aiState;
  final List<({String name, String? state})> sessions;
  final double? quotaPercent;
  final DateTime? resetAt;

  bool get isEmpty => receivedAt == null;
  bool get waitingApproval => aiState == 'waiting';

  static String? _text(Object? raw, int max) {
    if (raw is! String) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    return trimmed.length <= max ? trimmed : trimmed.substring(0, max);
  }

  static DateTime? _time(Object? raw) {
    if (raw is num) {
      final ms = raw > 100000000000 ? raw.toInt() : (raw * 1000).toInt();
      return DateTime.fromMillisecondsSinceEpoch(ms);
    }
    if (raw is String) return DateTime.tryParse(raw);
    return null;
  }

  /// Merges one webhook payload over the previous feed: fields the
  /// sender omitted keep their last value, explicit null clears.
  CompanionFeed applyPayload(Map<String, dynamic> payload, DateTime now) {
    String? pick(String key, String? previous, int max) =>
        payload.containsKey(key) ? _text(payload[key], max) : previous;
    final rawSessions = payload['sessions'];
    return CompanionFeed(
      source: pick('source', source, 40) ?? source,
      receivedAt: now,
      title: pick('title', title, 80),
      value: payload.containsKey('value')
          ? _text(payload['value']?.toString(), 40)
          : value,
      detail: pick('detail', detail, 160),
      aiState: payload.containsKey('state')
          ? (aiStates.contains(payload['state'])
              ? payload['state'] as String
              : null)
          : aiState,
      sessions: rawSessions is List
          ? [
              for (final row in rawSessions.take(8))
                if (row is Map && _text(row['name'], 40) != null)
                  (
                    name: _text(row['name'], 40)!,
                    state: aiStates.contains(row['state'])
                        ? row['state'] as String
                        : null,
                  ),
            ]
          : sessions,
      quotaPercent: payload.containsKey('quota')
          ? (payload['quota'] is num
              ? (payload['quota'] as num).toDouble().clamp(0, 100)
              : null)
          : quotaPercent,
      resetAt:
          payload.containsKey('resetAt') ? _time(payload['resetAt']) : resetAt,
    );
  }

  String encode() => jsonEncode({
        'source': source,
        'receivedAt': receivedAt?.millisecondsSinceEpoch,
        'title': title,
        'value': value,
        'detail': detail,
        'state': aiState,
        'sessions': [
          for (final s in sessions) {'name': s.name, 'state': s.state},
        ],
        'quota': quotaPercent,
        'resetAt': resetAt?.millisecondsSinceEpoch,
      });

  factory CompanionFeed.parse(String? raw) {
    if (raw == null || raw.isEmpty) return const CompanionFeed();
    try {
      final data = jsonDecode(raw);
      if (data is! Map) return const CompanionFeed();
      final map = Map<String, dynamic>.from(data);
      // Reuse payload validation for every stored field.
      final feed = const CompanionFeed().applyPayload(map, DateTime.now());
      return CompanionFeed(
        source: feed.source,
        receivedAt: _time(map['receivedAt']),
        title: feed.title,
        value: feed.value,
        detail: feed.detail,
        aiState: feed.aiState,
        sessions: feed.sessions,
        quotaPercent: feed.quotaPercent,
        resetAt: feed.resetAt,
      );
    } catch (_) {
      return const CompanionFeed();
    }
  }

  /// 'PC · 18:42 수신' — provenance stays visible on the card.
  String get provenance {
    final at = receivedAt;
    if (at == null) return '아직 받은 값 없음';
    final clock = '${_two(at.hour)}:${_two(at.minute)}';
    return source == null ? '$clock 수신' : '$source · $clock 수신';
  }
}

/// Remaining time until [resetAt], e.g. '2시간 13분', '13분', '곧'.
String resetCountdown(DateTime resetAt, DateTime now) {
  final diff = resetAt.difference(now);
  if (diff.isNegative || diff.inMinutes < 1) return '곧';
  if (diff.inDays >= 1) return '${diff.inDays}일 ${diff.inHours % 24}시간';
  if (diff.inHours >= 1) return '${diff.inHours}시간 ${diff.inMinutes % 60}분';
  return '${diff.inMinutes}분';
}

/// PC state pushed by the companion's `pc` command (2026-12-26,
/// PhoneBox benchmark pattern): CPU/memory/battery/network plus the
/// foreground app and a meeting guess made on the PC. Every field is
/// optional — a platform that cannot read a value omits it and the
/// card shows only what actually arrived, with provenance. The
/// window title never leaves the PC; only the app name is sent.
class PcStatus {
  const PcStatus({
    this.source,
    this.receivedAt,
    this.cpuPercent,
    this.memPercent,
    this.batteryPercent,
    this.charging,
    this.netDownBps,
    this.netUpBps,
    this.app,
    this.meeting = false,
  });

  final String? source;
  final DateTime? receivedAt;
  final double? cpuPercent;
  final double? memPercent;
  final double? batteryPercent;
  final bool? charging;

  /// Bytes per second, as measured by the sender.
  final double? netDownBps;
  final double? netUpBps;

  /// Foreground app name on the PC (never the window title).
  final String? app;

  /// Sender-side guess: a meeting app is in front.
  final bool meeting;

  bool get isEmpty => receivedAt == null;

  /// The companion sends every ~10s in watch mode; older than this
  /// the values must not pose as current (card dims, rules ignore).
  static const freshFor = Duration(seconds: 90);
  bool freshAt(DateTime now) =>
      receivedAt != null && now.difference(receivedAt!) <= freshFor;

  static double? _percent(Object? raw) => raw is num && raw.isFinite
      ? raw.toDouble().clamp(0, 100)
      : null;

  static double? _rate(Object? raw) => raw is num && raw.isFinite
      ? raw.toDouble().clamp(0, 10 * 1024 * 1024 * 1024)
      : null;

  /// Same merge contract as the feed: omitted keeps, explicit null
  /// clears. Unknown keys are ignored.
  PcStatus applyPayload(Map<String, dynamic> payload, DateTime now) {
    double? pickPercent(String key, double? previous) =>
        payload.containsKey(key) ? _percent(payload[key]) : previous;
    double? pickRate(String key, double? previous) =>
        payload.containsKey(key) ? _rate(payload[key]) : previous;
    return PcStatus(
      source: payload.containsKey('source')
          ? CompanionFeed._text(payload['source'], 40) ?? source
          : source,
      receivedAt: now,
      cpuPercent: pickPercent('cpu', cpuPercent),
      memPercent: pickPercent('mem', memPercent),
      batteryPercent: pickPercent('battery', batteryPercent),
      charging: payload.containsKey('charging')
          ? (payload['charging'] is bool ? payload['charging'] as bool : null)
          : charging,
      netDownBps: pickRate('netDown', netDownBps),
      netUpBps: pickRate('netUp', netUpBps),
      app: payload.containsKey('app')
          ? CompanionFeed._text(payload['app'], 60)
          : app,
      meeting: payload.containsKey('meeting')
          ? payload['meeting'] == true
          : meeting,
    );
  }

  String encode() => jsonEncode({
        'source': source,
        'receivedAt': receivedAt?.millisecondsSinceEpoch,
        'cpu': cpuPercent,
        'mem': memPercent,
        'battery': batteryPercent,
        'charging': charging,
        'netDown': netDownBps,
        'netUp': netUpBps,
        'app': app,
        'meeting': meeting,
      });

  factory PcStatus.parse(String? raw) {
    if (raw == null || raw.isEmpty) return const PcStatus();
    try {
      final data = jsonDecode(raw);
      if (data is! Map) return const PcStatus();
      final map = Map<String, dynamic>.from(data);
      final status = const PcStatus().applyPayload(map, DateTime.now());
      return PcStatus(
        source: status.source,
        receivedAt: CompanionFeed._time(map['receivedAt']),
        cpuPercent: status.cpuPercent,
        memPercent: status.memPercent,
        batteryPercent: status.batteryPercent,
        charging: status.charging,
        netDownBps: status.netDownBps,
        netUpBps: status.netUpBps,
        app: status.app,
        meeting: status.meeting,
      );
    } catch (_) {
      return const PcStatus();
    }
  }

  String get provenance {
    final at = receivedAt;
    if (at == null) return '아직 받은 값 없음';
    final clock = '${_two(at.hour)}:${_two(at.minute)}';
    return source == null ? '$clock 수신' : '$source · $clock 수신';
  }
}

/// '1.2 MB/s', '300 KB/s', '0 B/s' for a bytes-per-second rate.
String formatRate(double bps) {
  if (bps >= 1024 * 1024) return '${(bps / (1024 * 1024)).toStringAsFixed(1)} MB/s';
  if (bps >= 1024) return '${(bps / 1024).round()} KB/s';
  return '${bps.round()} B/s';
}

/// Decisions the panel can send back. `defer` hands the question back
/// to the PC prompt immediately; expiry does the same by timeout.
const approvalDecisions = {'allow', 'deny', 'defer'};

String approvalDecisionLabel(String decision) => switch (decision) {
      'allow' => '승인했어요',
      'deny' => '거부했어요',
      _ => 'PC에서 결정해요',
    };

/// One approval request from one chat/session. [replyTo] is the PC
/// companion endpoint that waits for the decision; it is only accepted
/// when its host is the sender's own address (checked at receive time),
/// so a payload cannot make the phone POST somewhere else.
class ApprovalRequest {
  const ApprovalRequest({
    required this.id,
    required this.sessionName,
    required this.requestedAt,
    required this.expiresAt,
    required this.replyTo,
    required this.token,
    this.sessionId,
    this.tool,
    this.detail,
    this.cwd,
    this.source,
    this.decision,
    this.decidedAt,
    this.sendFailed = false,
  });

  final String id;
  final String? sessionId;
  final String sessionName;
  final String? tool;

  /// The command / file / question being approved, one or two lines.
  final String? detail;
  final String? cwd;
  final String? source;
  final DateTime requestedAt;
  final DateTime expiresAt;
  final String replyTo;

  /// One-time token the companion checks on the decision callback.
  final String token;

  /// Set once the user taps; kept until the companion acknowledges
  /// (or polls it), so a failed send can be retried, never lost.
  final String? decision;
  final DateTime? decidedAt;
  final bool sendFailed;

  bool get pending => decision == null;
  bool expiredAt(DateTime now) => pending && !now.isBefore(expiresAt);

  ApprovalRequest copyWith(
          {String? decision, DateTime? decidedAt, bool? sendFailed}) =>
      ApprovalRequest(
        id: id,
        sessionId: sessionId,
        sessionName: sessionName,
        tool: tool,
        detail: detail,
        cwd: cwd,
        source: source,
        requestedAt: requestedAt,
        expiresAt: expiresAt,
        replyTo: replyTo,
        token: token,
        decision: decision ?? this.decision,
        decidedAt: decidedAt ?? this.decidedAt,
        sendFailed: sendFailed ?? this.sendFailed,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'sessionId': sessionId,
        'session': sessionName,
        'tool': tool,
        'detail': detail,
        'cwd': cwd,
        'source': source,
        'requestedAt': requestedAt.millisecondsSinceEpoch,
        'expiresAt': expiresAt.millisecondsSinceEpoch,
        'replyTo': replyTo,
        'token': token,
        'decision': decision,
        'decidedAt': decidedAt?.millisecondsSinceEpoch,
        'sendFailed': sendFailed,
      };

  /// Validates an incoming payload. [senderHost] is the TCP peer; the
  /// reply endpoint must live on that same host. Returns null for
  /// anything malformed — a bad request never enters the queue.
  static ApprovalRequest? fromPayload(
      Map<String, dynamic> payload, DateTime now, String senderHost) {
    final id = CompanionFeed._text(payload['id'], 64);
    final token = CompanionFeed._text(payload['token'], 128);
    final replyTo = CompanionFeed._text(payload['replyTo'], 200);
    if (id == null || token == null || replyTo == null) return null;
    final uri = Uri.tryParse(replyTo);
    if (uri == null ||
        uri.scheme != 'http' ||
        uri.host != senderHost ||
        uri.userInfo.isNotEmpty) {
      return null;
    }
    // Expiry is the companion's promise to fall back to the PC prompt;
    // clamp it so a request can neither vanish instantly nor linger.
    var expires = CompanionFeed._time(payload['expiresAt']) ??
        now.add(const Duration(seconds: 110));
    final soonest = now.add(const Duration(seconds: 10));
    final latest = now.add(const Duration(minutes: 10));
    if (expires.isBefore(soonest)) expires = soonest;
    if (expires.isAfter(latest)) expires = latest;
    return ApprovalRequest(
      id: id,
      sessionId: CompanionFeed._text(payload['sessionId'], 64),
      sessionName: CompanionFeed._text(payload['session'], 40) ?? 'AI 세션',
      tool: CompanionFeed._text(payload['tool'], 40),
      detail: CompanionFeed._text(payload['detail'], 240),
      cwd: CompanionFeed._text(payload['cwd'], 120),
      source: CompanionFeed._text(payload['source'], 40),
      requestedAt: now,
      expiresAt: expires,
      replyTo: replyTo,
      token: token,
    );
  }

  static ApprovalRequest? fromStored(Object? raw) {
    if (raw is! Map) return null;
    final map = Map<String, dynamic>.from(raw);
    final requested = CompanionFeed._time(map['requestedAt']);
    if (requested == null) return null;
    final base = fromPayload(
        map, requested, Uri.tryParse('${map['replyTo']}')?.host ?? '');
    if (base == null) return null;
    return ApprovalRequest(
      id: base.id,
      sessionId: base.sessionId,
      sessionName: base.sessionName,
      tool: base.tool,
      detail: base.detail,
      cwd: base.cwd,
      source: base.source,
      requestedAt: requested,
      expiresAt: CompanionFeed._time(map['expiresAt']) ?? base.expiresAt,
      replyTo: base.replyTo,
      token: base.token,
      decision: approvalDecisions.contains(map['decision'])
          ? map['decision'] as String
          : null,
      decidedAt: CompanionFeed._time(map['decidedAt']),
      sendFailed: map['sendFailed'] == true,
    );
  }
}

/// The approval queue: one FIFO across every chat/session, plus a
/// short decided list so a companion that missed the callback can
/// still poll its answer. Stored on-device only, excluded from backup
/// like the feed (see file_backup.dart).
class ApprovalQueue {
  const ApprovalQueue({this.requests = const [], this.decided = const []});

  /// Pending (or decided-but-unacknowledged), oldest first.
  final List<ApprovalRequest> requests;

  /// Acknowledged decisions, newest first, kept briefly for polling.
  final List<ApprovalRequest> decided;

  List<ApprovalRequest> pendingAt(DateTime now) => [
        for (final r in requests)
          if (!r.expiredAt(now)) r
      ];

  ApprovalRequest? byId(String id) {
    for (final r in [...requests, ...decided]) {
      if (r.id == id) return r;
    }
    return null;
  }

  /// Adds a request; a re-sent id replaces the pending copy but never
  /// resurrects one the user already decided.
  ApprovalQueue enqueue(ApprovalRequest request) {
    if (decided.any((r) => r.id == request.id)) return this;
    final kept = [
      for (final r in requests)
        if (r.id != request.id && r.pending) r,
    ];
    return ApprovalQueue(
      requests: [...kept, request].take(20).toList(),
      decided: decided,
    );
  }

  ApprovalQueue remove(String id) => ApprovalQueue(
        requests: [
          for (final r in requests)
            if (r.id != id) r
        ],
        decided: decided,
      );

  ApprovalQueue markDecided(String id, String decision, DateTime now,
      {required bool acknowledged}) {
    ApprovalRequest? hit;
    final rest = <ApprovalRequest>[];
    for (final r in requests) {
      if (r.id == id) {
        hit = r.copyWith(
            decision: decision, decidedAt: now, sendFailed: !acknowledged);
      } else {
        rest.add(r);
      }
    }
    if (hit == null) return this;
    return acknowledged
        ? ApprovalQueue(
            requests: rest, decided: [hit, ...decided].take(20).toList())
        : ApprovalQueue(requests: [...rest, hit], decided: decided);
  }

  /// Drops expired pending requests and stale decided records.
  ApprovalQueue pruned(DateTime now) => ApprovalQueue(
        requests: [
          for (final r in requests)
            if (!r.expiredAt(now)) r
        ],
        decided: [
          for (final r in decided)
            if (r.decidedAt != null &&
                now.difference(r.decidedAt!) < const Duration(minutes: 10))
              r,
        ],
      );

  static ApprovalQueue load(SharedPreferences prefs) {
    List<ApprovalRequest> read(String key) {
      try {
        final raw = prefs.getString(key);
        if (raw == null) return const [];
        final list = jsonDecode(raw);
        if (list is! List) return const [];
        return [
          for (final row in list)
            if (ApprovalRequest.fromStored(row) != null)
              ApprovalRequest.fromStored(row)!,
        ];
      } catch (_) {
        return const [];
      }
    }

    return ApprovalQueue(
        requests: read(approvalQueueKey), decided: read(approvalDoneKey));
  }

  Future<void> save(SharedPreferences prefs) async {
    await prefs.setString(
        approvalQueueKey, jsonEncode([for (final r in requests) r.toJson()]));
    await prefs.setString(
        approvalDoneKey, jsonEncode([for (final r in decided) r.toJson()]));
  }
}

/// Sends one decision back to the waiting companion. Returns true when
/// the companion acknowledged; the caller keeps the decision queued
/// for retry/polling otherwise. First decision wins on the companion,
/// so a retry can never flip an answer.
Future<bool> sendApprovalDecision(
    SharedPreferences prefs, ApprovalRequest request, String decision) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 3);
  try {
    final httpRequest = await client
        .postUrl(Uri.parse(request.replyTo))
        .timeout(const Duration(seconds: 3));
    httpRequest.headers.contentType = ContentType.json;
    httpRequest.headers
        .set('x-teumview-code', WebhookReceiver.pairingCode(prefs));
    httpRequest.write(jsonEncode(
        {'id': request.id, 'decision': decision, 'token': request.token}));
    final response =
        await httpRequest.close().timeout(const Duration(seconds: 3));
    await response.drain<void>();
    return response.statusCode == HttpStatus.ok;
  } catch (_) {
    return false;
  } finally {
    client.close(force: true);
  }
}

/// Local webhook receiver. Runs only while an AI/webhook card is on a
/// live surface; pairing code required, body size capped, values land
/// in SharedPreferences and nowhere else.
class WebhookReceiver {
  WebhookReceiver._();
  static final WebhookReceiver instance = WebhookReceiver._();

  /// Bumped on every accepted payload so cards repaint immediately.
  final ValueNotifier<int> revision = ValueNotifier(0);

  HttpServer? _server;
  SharedPreferences? _prefs;
  int _holders = 0;
  bool _starting = false;

  bool get running => _server != null;

  static String pairingCode(SharedPreferences prefs) {
    final saved = prefs.getString(companionCodeKey);
    if (saved != null && saved.length == 6) return saved;
    final code = (100000 + math.Random.secure().nextInt(900000)).toString();
    prefs.setString(companionCodeKey, code);
    return code;
  }

  static Future<String> rotateCode(SharedPreferences prefs) async {
    final code = (100000 + math.Random.secure().nextInt(900000)).toString();
    await prefs.setString(companionCodeKey, code);
    return code;
  }

  /// First non-loopback IPv4 address, for the setup instructions.
  static Future<String?> localAddress() async {
    try {
      final interfaces = await NetworkInterface.list(
          type: InternetAddressType.IPv4, includeLoopback: false);
      for (final iface in interfaces) {
        for (final address in iface.addresses) {
          if (!address.isLoopback) return address.address;
        }
      }
    } catch (_) {}
    return null;
  }

  void acquire(SharedPreferences prefs) {
    _prefs = prefs;
    _holders++;
    if (_server == null && !_starting) unawaited(_start());
  }

  void release() {
    _holders = math.max(0, _holders - 1);
    if (_holders == 0) {
      final server = _server;
      _server = null;
      unawaited(server?.close(force: true) ?? Future.value());
    }
  }

  Future<void> _start() async {
    _starting = true;
    try {
      final server =
          await HttpServer.bind(InternetAddress.anyIPv4, webhookPort);
      if (_holders == 0) {
        await server.close(force: true);
        return;
      }
      _server = server;
      server.listen(_handle, onError: (_) {});
    } catch (_) {
      // Port busy or no network: cards keep showing the last feed and
      // the setup sheet says the receiver is off. Never crash a panel.
      _server = null;
    } finally {
      _starting = false;
    }
  }

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    try {
      if (request.method == 'GET' && request.uri.path == '/') {
        response
          ..statusCode = HttpStatus.ok
          ..headers.contentType = ContentType.text
          ..write('teumview webhook receiver');
        return;
      }
      final prefs = _prefs;
      if (prefs == null) {
        response.statusCode = HttpStatus.serviceUnavailable;
        return;
      }
      final code = request.headers.value('x-teumview-code') ??
          request.uri.queryParameters['code'];
      if (code != pairingCode(prefs)) {
        response.statusCode = HttpStatus.unauthorized;
        return;
      }
      // Decision polling fallback: a companion whose callback was
      // blocked by a PC firewall can still read its answer here.
      if (request.method == 'GET' &&
          request.uri.pathSegments.length == 2 &&
          request.uri.pathSegments.first == 'approval') {
        final queue = ApprovalQueue.load(prefs).pruned(DateTime.now());
        final hit = queue.byId(request.uri.pathSegments[1]);
        response
          ..statusCode = hit == null ? HttpStatus.notFound : HttpStatus.ok
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({'decision': hit?.decision}));
        return;
      }
      if (request.method != 'POST' ||
          !{'/hook', '/pc', '/approval', '/approval/cancel'}
              .contains(request.uri.path)) {
        response.statusCode = HttpStatus.notFound;
        return;
      }
      final bytes = <int>[];
      await for (final chunk in request) {
        bytes.addAll(chunk);
        if (bytes.length > 16 * 1024) {
          response.statusCode = HttpStatus.requestEntityTooLarge;
          return;
        }
      }
      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is! Map) {
        response.statusCode = HttpStatus.badRequest;
        return;
      }
      final payload = Map<String, dynamic>.from(decoded);
      final now = DateTime.now();
      if (request.uri.path == '/approval') {
        final sender = request.connectionInfo?.remoteAddress.address ?? '';
        final approval = ApprovalRequest.fromPayload(payload, now, sender);
        if (approval == null) {
          response.statusCode = HttpStatus.badRequest;
          return;
        }
        var queue = ApprovalQueue.load(prefs).pruned(now).enqueue(approval);
        await queue.save(prefs);
        // The feed mirrors the queue so every face agrees someone is
        // blocked on a human, whichever chat asked first.
        final feed = CompanionFeed.parse(prefs.getString(companionFeedKey))
            .applyPayload({
          'source': approval.source,
          'state': 'waiting',
          'title': approval.sessionName,
          'detail': approval.detail,
          'sessions': [
            for (final r in queue.pendingAt(now))
              {'name': r.sessionName, 'state': 'waiting'},
          ],
        }, now);
        await prefs.setString(companionFeedKey, feed.encode());
        revision.value++;
        response
          ..statusCode = HttpStatus.accepted
          ..headers.contentType = ContentType.json
          ..write(jsonEncode(
              {'ok': true, 'position': queue.pendingAt(now).length}));
        return;
      }
      if (request.uri.path == '/approval/cancel') {
        // Companion timed out or the PC prompt was answered first:
        // withdraw quietly, never decide on the user's behalf.
        final id = CompanionFeed._text(payload['id'], 64);
        var queue = ApprovalQueue.load(prefs).pruned(now);
        if (id != null) queue = queue.remove(id);
        await queue.save(prefs);
        await _mirrorQueue(prefs, queue, now);
        revision.value++;
        response
          ..statusCode = HttpStatus.ok
          ..headers.contentType = ContentType.json
          ..write('{"ok":true}');
        return;
      }
      if (request.uri.path == '/pc') {
        final status = PcStatus.parse(prefs.getString(pcStatusKey))
            .applyPayload(payload, now);
        await prefs.setString(pcStatusKey, status.encode());
        revision.value++;
        response
          ..statusCode = HttpStatus.ok
          ..headers.contentType = ContentType.json
          ..write('{"ok":true}');
        return;
      }
      final feed = CompanionFeed.parse(prefs.getString(companionFeedKey))
          .applyPayload(payload, now);
      await prefs.setString(companionFeedKey, feed.encode());
      revision.value++;
      response
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType.json
        ..write('{"ok":true}');
    } catch (_) {
      response.statusCode = HttpStatus.badRequest;
    } finally {
      await response.close().catchError((_) => response);
    }
  }

  /// Keeps the feed's waiting state honest after the queue changes:
  /// waiting while anything is pending, otherwise back to idle.
  static Future<void> _mirrorQueue(
      SharedPreferences prefs, ApprovalQueue queue, DateTime now) async {
    final pending = queue.pendingAt(now).where((r) => r.pending).toList();
    final feed = CompanionFeed.parse(prefs.getString(companionFeedKey));
    final next = feed.applyPayload({
      'state': pending.isEmpty ? 'idle' : 'waiting',
      if (pending.isNotEmpty) 'title': pending.first.sessionName,
      if (pending.isNotEmpty) 'detail': pending.first.detail,
    }, now);
    await prefs.setString(companionFeedKey, next.encode());
  }

  /// Test hook: forget holders/server between cases.
  @visibleForTesting
  Future<void> resetForTest() async {
    _holders = 0;
    final server = _server;
    _server = null;
    await server?.close(force: true);
  }
}

/// Setup sheet shared by the AI and webhook cards: address, pairing
/// code, and the exact payload shape a sender should POST.
Future<void> showWebhookSetup(
    BuildContext context, SharedPreferences prefs) async {
  final address = await WebhookReceiver.localAddress();
  if (!context.mounted) return;
  var code = WebhookReceiver.pairingCode(prefs);
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => SafeArea(
      child: StatefulBuilder(
        builder: (ctx, setSheetState) => Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('같은 Wi-Fi에서 값 받기',
                  style: Theme.of(ctx).textTheme.titleLarge),
              const SizedBox(height: 12),
              SelectableText(
                address == null
                    ? '휴대폰 주소를 확인하지 못했어요. Wi-Fi 연결을 확인해 주세요.'
                    : 'POST http://$address:$webhookPort/hook\n'
                        '헤더 X-Teumview-Code: $code',
              ),
              const SizedBox(height: 12),
              const SelectableText(
                '보낼 JSON 예시\n'
                '{"source":"내 PC","state":"waiting",'
                '"title":"승인 대기","detail":"명령 실행 전 확인",'
                '"value":"42","quota":63,"resetAt":"2026-12-26T21:00:00",'
                '"sessions":[{"name":"작업 1","state":"working"}]}',
              ),
              const SizedBox(height: 8),
              const SelectableText(
                '승인 요청은 PC 컴패니언이 같은 주소의 /approval 로 보냅니다.\n'
                '폰에서 승인·거부를 누르면 결정이 PC로 돌아가고, '
                '답이 없으면 PC 화면에서 다시 물어봅니다.',
              ),
              const SizedBox(height: 8),
              const SelectableText(
                'PC 상태 카드는 컴패니언 pc 명령이 같은 주소의 /pc 로 보냅니다.\n'
                'python teumview_companion.py pc --watch 10',
              ),
              const SizedBox(height: 8),
              Text(
                WebhookReceiver.instance.running
                    ? '수신 대기 중이에요. 받은 값은 이 기기에만 저장됩니다.'
                    : '수신기가 꺼져 있어요. 카드가 화면에 있을 때 켜집니다.',
                style: Theme.of(ctx).textTheme.bodySmall,
              ),
              const SizedBox(height: 8),
              TextButton(
                onPressed: () async {
                  code = await WebhookReceiver.rotateCode(prefs);
                  setSheetState(() {});
                },
                child: const Text('페어링 코드 새로 만들기'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// A안 가시성 (2026-12-26): a desk panel is read from about a metre,
/// so companion faces keep the no-card-background language but raise
/// every secondary line to a size/contrast that survives distance and
/// a snowy backdrop. One point color, hairlines, nothing else added.
Color _ink(BuildContext context, double alpha) =>
    Theme.of(context).colorScheme.onSurface.withValues(alpha: alpha);

Widget _dot(BuildContext context, {bool lit = false}) => Container(
      width: 8,
      height: 8,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: lit ? Theme.of(context).colorScheme.primary : _ink(context, .4),
      ),
    );

/// Waiting dot with one slow ring pulse — the only motion on these
/// faces, and still under reduce-motion.
class _PulseDot extends StatefulWidget {
  const _PulseDot();
  @override
  State<_PulseDot> createState() => _PulseDotState();
}

class _PulseDotState extends State<_PulseDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 1600));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.stop();
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return SizedBox(
      width: 22,
      height: 22,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          final t = _controller.value;
          return Stack(alignment: Alignment.center, children: [
            Container(
              width: 8 + 12 * t,
              height: 8 + 12 * t,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border:
                    Border.all(color: accent.withValues(alpha: .55 * (1 - t))),
              ),
            ),
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(shape: BoxShape.circle, color: accent),
            ),
          ]);
        },
      ),
    );
  }
}

/// Small identity label so the card reads before its content does:
/// 'AI 상태 · 내 PC'.
Widget _eyebrow(BuildContext context, String text) => Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 13,
        height: 1.2,
        letterSpacing: 1.6,
        fontWeight: FontWeight.w500,
        color: _ink(context, .62),
      ),
    );

Widget _hairline(BuildContext context) =>
    Container(height: 1, color: _ink(context, .18));

/// Secondary line, raised from labelSmall grey to a distance-safe
/// size/contrast. Provenance and detail live here.
Widget _caption(BuildContext context, String text) => Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: 15, height: 1.25, color: _ink(context, .72)),
    );

/// A whisper of scrim behind the text zone only, so snow/stars in the
/// ambient background never fight the words. Not a card background:
/// it fades out and carries no border or radius.
Widget _scrim(BuildContext context, Widget child) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  final base = dark ? Colors.black : Colors.white;
  return DecoratedBox(
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.centerLeft,
        end: Alignment.centerRight,
        colors: [
          base.withValues(alpha: .12),
          base.withValues(alpha: .04),
          base.withValues(alpha: 0),
        ],
        stops: const [0, .65, 1],
      ),
    ),
    child:
        Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: child),
  );
}

Widget _thin(BuildContext context, String text, double size, {Color? color}) =>
    Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: size,
        height: 1.15,
        fontWeight: FontWeight.w300,
        color: color ?? Theme.of(context).colorScheme.onSurface,
      ),
    );

/// Small panels shrink the whole face instead of overflowing:
/// same words, smaller, nothing clipped.
Widget _fitFace(Widget child) => LayoutBuilder(
      builder: (context, c) => Align(
        alignment: Alignment.centerLeft,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: SizedBox(
              width: c.maxWidth.isFinite ? c.maxWidth : 420, child: child),
        ),
      ),
    );

/// Base for feed cards: keeps the receiver alive on live surfaces and
/// repaints when a payload lands.
abstract class _FeedCard extends StatefulWidget {
  const _FeedCard({
    super.key,
    required this.prefs,
    required this.now,
    required this.design,
    required this.active,
    required this.editing,
  });
  final SharedPreferences prefs;
  final DateTime now;
  final String design;

  /// Live surface (normal or standby): receiver runs, setup tappable
  /// only when not editing.
  final bool active;
  final bool editing;
}

abstract class _FeedCardState<T extends _FeedCard> extends State<T> {
  @override
  void initState() {
    super.initState();
    if (widget.active) WebhookReceiver.instance.acquire(widget.prefs);
    WebhookReceiver.instance.revision.addListener(_onFeed);
  }

  @override
  void didUpdateWidget(T old) {
    super.didUpdateWidget(old);
    if (widget.active && !old.active) {
      WebhookReceiver.instance.acquire(widget.prefs);
    } else if (!widget.active && old.active) {
      WebhookReceiver.instance.release();
    }
  }

  @override
  void dispose() {
    WebhookReceiver.instance.revision.removeListener(_onFeed);
    if (widget.active) WebhookReceiver.instance.release();
    super.dispose();
  }

  void _onFeed() {
    if (mounted) setState(() {});
  }

  CompanionFeed get feed =>
      CompanionFeed.parse(widget.prefs.getString(companionFeedKey));

  Widget tappable(Widget child) => Semantics(
        button: !widget.editing,
        label: '연결 방법 보기',
        child: InkWell(
          onTap: widget.editing
              ? null
              : () => showWebhookSetup(context, widget.prefs),
          child: child,
        ),
      );

  Widget emptyFace(String label) => tappable(_scrim(
        context,
        _fitFace(Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _eyebrow(context, label),
            const SizedBox(height: 8),
            _thin(context, '연결 대기 중', 34),
            const SizedBox(height: 6),
            _caption(context, '눌러서 연결 방법 보기'),
          ],
        )),
      ));
}

/// AI status: working / waiting approval / done, sessions, quota.
/// While approval requests are pending the card becomes the approval
/// panel itself — oldest request first, one queue across every chat,
/// 승인/거부/PC에서 as large hairline rows. Approving takes a second
/// confirming tap; there is no "always allow" here.
class AiStatusCard extends _FeedCard {
  const AiStatusCard({
    super.key,
    required super.prefs,
    required super.now,
    required super.design,
    required super.active,
    required super.editing,
  });
  @override
  State<AiStatusCard> createState() => _AiStatusCardState();
}

class _AiStatusCardState extends _FeedCardState<AiStatusCard> {
  /// Request currently shown; null means the oldest pending one. A new
  /// arrival never steals the view from a request being read.
  String? _currentId;

  /// Approve is two taps: first arms, second sends.
  bool _armingApprove = false;
  bool _sending = false;

  ApprovalQueue get queue =>
      ApprovalQueue.load(widget.prefs).pruned(widget.now);

  Future<void> _decide(ApprovalRequest request, String decision) async {
    if (_sending || widget.editing || !widget.active) return;
    setState(() {
      _sending = true;
      _armingApprove = false;
    });
    final acknowledged =
        await sendApprovalDecision(widget.prefs, request, decision);
    var next = ApprovalQueue.load(widget.prefs)
        .pruned(DateTime.now())
        .markDecided(request.id, decision, DateTime.now(),
            acknowledged: acknowledged);
    await next.save(widget.prefs);
    await WebhookReceiver._mirrorQueue(widget.prefs, next, DateTime.now());
    WebhookReceiver.instance.revision.value++;
    if (mounted) {
      setState(() {
        _sending = false;
        _currentId = null; // advance to the next oldest request
      });
      if (!acknowledged) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('결정을 PC에 전하지 못했어요. 다시 눌러 주세요.')));
      }
    }
  }

  Widget _decisionRow(String label, VoidCallback? onTap,
      {Color? color, bool strong = false}) {
    return Semantics(
      button: onTap != null,
      label: label,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Text(
            label,
            maxLines: 1,
            style: TextStyle(
              fontSize: 26,
              height: 1.15,
              fontWeight: strong ? FontWeight.w500 : FontWeight.w300,
              color: color ?? Theme.of(context).colorScheme.onSurface,
            ),
          ),
        ),
      ),
    );
  }

  /// The approval panel: who is asking, what exactly, how long is
  /// left, and the three answers. Queue position stays visible so
  /// several chats never blur into one anonymous prompt.
  Widget _approvalFace(List<ApprovalRequest> pending, CompanionFeed feed) {
    final accent = Theme.of(context).colorScheme.primary;
    final index = pending.indexWhere((r) => r.id == _currentId);
    final current = index >= 0 ? pending[index] : pending.first;
    final position = pending.indexOf(current) + 1;
    final remain = current.expiresAt.difference(widget.now);
    final remainText = remain.isNegative
        ? '시간 초과'
        : '남은 ${_two(remain.inMinutes)}:${_two(remain.inSeconds % 60)}';
    final failed = current.decision != null && current.sendFailed;
    final canDecide = widget.active && !widget.editing && !_sending;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(children: [
          const _PulseDot(),
          const SizedBox(width: 8),
          Flexible(
            child: _eyebrow(
                context,
                'AI 상태${feed.source == null ? '' : ' · ${feed.source}'}'
                '${pending.length > 1 ? ' · 승인 $position/${pending.length}' : ''}'),
          ),
        ]),
        const SizedBox(height: 6),
        _thin(context, '승인 대기', 46, color: accent),
        const SizedBox(height: 4),
        _thin(
            context,
            current.tool == null
                ? current.sessionName
                : '${current.sessionName} · ${current.tool}',
            24),
        if (current.detail != null) ...[
          const SizedBox(height: 2),
          Text(
            current.detail!,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style:
                TextStyle(fontSize: 17, height: 1.3, color: _ink(context, .85)),
          ),
        ],
        const SizedBox(height: 4),
        _caption(
            context,
            [
              if (current.cwd != null) current.cwd!,
              remainText,
              if (pending.length > 1)
                '다음: ${pending[position % pending.length].sessionName}',
            ].join(' · ')),
        const SizedBox(height: 10),
        _hairline(context),
        if (failed)
          Row(children: [
            Expanded(
              child: _decisionRow(
                  '${approvalDecisionLabel(current.decision!)} · 다시 보내기',
                  canDecide ? () => _decide(current, current.decision!) : null,
                  color: accent),
            ),
          ])
        else if (_armingApprove)
          Row(children: [
            Expanded(
              child: _decisionRow('정말 승인할까요?', null, color: _ink(context, .72)),
            ),
            _decisionRow(
                '취소',
                canDecide
                    ? () => setState(() => _armingApprove = false)
                    : null),
            const SizedBox(width: 28),
            _decisionRow(
                '승인', canDecide ? () => _decide(current, 'allow') : null,
                color: accent, strong: true),
          ])
        else
          Row(children: [
            _decisionRow(
                '거부', canDecide ? () => _decide(current, 'deny') : null),
            const SizedBox(width: 28),
            _decisionRow('승인',
                canDecide ? () => setState(() => _armingApprove = true) : null,
                color: accent, strong: true),
            const Spacer(),
            if (pending.length > 1)
              _decisionRow('다음 요청', () {
                setState(() {
                  _armingApprove = false;
                  _currentId = pending[position % pending.length].id;
                });
              }, color: _ink(context, .72)),
            const SizedBox(width: 20),
            _decisionRow(
                'PC에서', canDecide ? () => _decide(current, 'defer') : null,
                color: _ink(context, .72)),
          ]),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final feed = this.feed;
    final pending = queue.pendingAt(widget.now);
    if (pending.isNotEmpty) {
      // A blocked chat outranks the chosen expression; the face
      // returns to it once the queue drains. Not tappable as a whole:
      // taps here are decisions, setup lives on the empty face.
      return _scrim(context, _fitFace(_approvalFace(pending, feed)));
    }
    if (feed.isEmpty) return emptyFace('AI 상태');
    final accent = Theme.of(context).colorScheme.primary;
    final waiting = feed.waitingApproval;
    // A stale waiting value must not pose as current.
    final stale = feed.receivedAt != null &&
        widget.now.difference(feed.receivedAt!) > const Duration(minutes: 10);
    final eyebrow = 'AI 상태${feed.source == null ? '' : ' · ${feed.source}'}';
    Widget face;
    if (widget.design == 'sessions' && feed.sessions.isNotEmpty) {
      face = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _eyebrow(context, eyebrow),
          const SizedBox(height: 8),
          for (final session in feed.sessions.take(4)) ...[
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 7),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  if (session.state == 'waiting')
                    const _PulseDot()
                  else
                    _dot(context),
                  const SizedBox(width: 10),
                  Expanded(child: _thin(context, session.name, 24)),
                  Text(
                    aiStateLabel(session.state),
                    style: TextStyle(
                      fontSize: 16,
                      color: session.state == 'waiting'
                          ? accent
                          : _ink(context, .72),
                    ),
                  ),
                ],
              ),
            ),
            _hairline(context),
          ],
          const SizedBox(height: 8),
          _caption(
              context, stale ? '${feed.provenance} · 오래된 값' : feed.provenance),
        ],
      );
    } else if (widget.design == 'quota') {
      final quota = feed.quotaPercent;
      face = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _eyebrow(context, eyebrow),
          const SizedBox(height: 6),
          if (quota == null)
            _thin(context, '쿼터 정보 없음', 30)
          else ...[
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(
                  '${quota.round()}',
                  style: const TextStyle(
                      fontFamily: 'DeskLight',
                      fontSize: 72,
                      height: 1,
                      fontWeight: FontWeight.w300),
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text('% 사용 · 보낸 값',
                      style: TextStyle(fontSize: 17, color: _ink(context, .8))),
                ),
              ],
            ),
            const SizedBox(height: 12),
            LayoutBuilder(builder: (context, c) {
              return Stack(children: [
                Container(height: 3, color: _ink(context, .22)),
                Container(
                    height: 3,
                    width: c.maxWidth * (quota / 100),
                    color: accent),
              ]);
            }),
          ],
          const SizedBox(height: 10),
          Text(
            feed.resetAt == null
                ? feed.provenance
                : '리셋까지 ${resetCountdown(feed.resetAt!, widget.now)} · ${feed.provenance}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 16, color: _ink(context, .88)),
          ),
        ],
      );
    } else {
      // 'line': one quiet status line; waiting gets the point color
      // and the pulse, sized to lead the panel from a metre away.
      face = Opacity(
        opacity: stale ? .55 : 1,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _eyebrow(context, eyebrow),
            const SizedBox(height: 8),
            Row(children: [
              if (waiting) const _PulseDot() else _dot(context),
              const SizedBox(width: 10),
              Flexible(
                child: _thin(context, aiStateLabel(feed.aiState), 46,
                    color: waiting ? accent : null),
              ),
            ]),
            if (feed.title != null) ...[
              const SizedBox(height: 6),
              _thin(context, feed.title!, 24),
            ],
            if (feed.detail != null) ...[
              const SizedBox(height: 3),
              Text(
                feed.detail!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 17, color: _ink(context, .85)),
              ),
            ],
            const SizedBox(height: 8),
            _caption(context,
                stale ? '${feed.provenance} · 오래된 값' : feed.provenance),
          ],
        ),
      );
    }
    return tappable(_scrim(context, _fitFace(face)));
  }
}

/// Generic webhook value: whatever the last sender pushed.
class WebhookCard extends _FeedCard {
  const WebhookCard({
    super.key,
    required super.prefs,
    required super.now,
    required super.design,
    required super.active,
    required super.editing,
  });
  @override
  State<WebhookCard> createState() => _WebhookCardState();
}

class _WebhookCardState extends _FeedCardState<WebhookCard> {
  @override
  Widget build(BuildContext context) {
    final feed = this.feed;
    if (feed.isEmpty) return emptyFace('웹훅');
    final headline = feed.value ?? feed.title ?? '받은 값 없음';
    Widget face;
    if (widget.design == 'line') {
      face = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _eyebrow(
              context, '웹훅${feed.source == null ? '' : ' · ${feed.source}'}'),
          const SizedBox(height: 8),
          Row(children: [
            if (feed.waitingApproval) const _PulseDot() else _dot(context),
            const SizedBox(width: 10),
            Expanded(child: _thin(context, headline, 32)),
          ]),
          const SizedBox(height: 6),
          _caption(context, feed.provenance),
        ],
      );
    } else if (widget.design == 'source') {
      face = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _eyebrow(context, feed.source ?? '보낸 곳 미상'),
          const SizedBox(height: 6),
          _thin(context, headline, 40),
          if (feed.detail != null) ...[
            const SizedBox(height: 4),
            Text(feed.detail!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 17, color: _ink(context, .85))),
          ],
          const SizedBox(height: 8),
          _caption(context, feed.provenance),
        ],
      );
    } else {
      // 'value': the number/word leads, provenance stays small.
      face = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _eyebrow(
              context,
              feed.title ??
                  '웹훅${feed.source == null ? '' : ' · ${feed.source}'}'),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              headline,
              maxLines: 1,
              style: const TextStyle(
                  fontFamily: 'DeskLight',
                  fontSize: 72,
                  height: 1.05,
                  fontWeight: FontWeight.w300),
            ),
          ),
          _caption(context, feed.provenance),
        ],
      );
    }
    return tappable(_scrim(context, _fitFace(face)));
  }
}

/// PC status: CPU/memory/battery/network and the foreground app,
/// pushed by the companion. Big thin numbers and hairline bars only;
/// a metric the PC could not read simply does not appear.
class PcStatusCard extends _FeedCard {
  const PcStatusCard({
    super.key,
    required super.prefs,
    required super.now,
    required super.design,
    required super.active,
    required super.editing,
  });
  @override
  State<PcStatusCard> createState() => _PcStatusCardState();
}

class _PcStatusCardState extends _FeedCardState<PcStatusCard> {
  PcStatus get status =>
      PcStatus.parse(widget.prefs.getString(pcStatusKey));

  Widget _metricRow(String label, double percent) {
    final accent = Theme.of(context).colorScheme.primary;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(children: [
        SizedBox(
          width: 86,
          child: Text(label,
              maxLines: 1,
              style: TextStyle(fontSize: 15, color: _ink(context, .78))),
        ),
        Expanded(
          child: LayoutBuilder(builder: (context, c) {
            return Stack(children: [
              Container(height: 3, color: _ink(context, .22)),
              Container(
                  height: 3,
                  width: c.maxWidth * (percent / 100),
                  color: percent >= 90 ? accent : _ink(context, .85)),
            ]);
          }),
        ),
        const SizedBox(width: 14),
        SizedBox(
          width: 76,
          child: Text('${percent.round()}%',
              textAlign: TextAlign.right,
              style: const TextStyle(
                  fontFamily: 'DeskLight',
                  fontSize: 30,
                  height: 1,
                  fontWeight: FontWeight.w300)),
        ),
      ]),
    );
  }

  String _captionLine(PcStatus status, bool stale) {
    final parts = <String>[
      if (status.netDownBps != null || status.netUpBps != null)
        '↓ ${formatRate(status.netDownBps ?? 0)}  ↑ ${formatRate(status.netUpBps ?? 0)}',
      stale ? '${status.provenance} · 오래된 값' : status.provenance,
    ];
    return parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final status = this.status;
    if (status.isEmpty) return emptyFace('PC 상태');
    final accent = Theme.of(context).colorScheme.primary;
    final stale = !status.freshAt(widget.now);
    final eyebrow =
        'PC 상태${status.source == null ? '' : ' · ${status.source}'}';
    Widget face;
    if (widget.design == 'big') {
      final cpu = status.cpuPercent;
      face = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _eyebrow(context, eyebrow),
          const SizedBox(height: 6),
          if (cpu == null)
            _thin(context, 'CPU 정보 없음', 30)
          else
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text('${cpu.round()}',
                    style: const TextStyle(
                        fontFamily: 'DeskLight',
                        fontSize: 84,
                        height: 1,
                        fontWeight: FontWeight.w300)),
                const SizedBox(width: 6),
                Flexible(
                  child: Text('% CPU',
                      style:
                          TextStyle(fontSize: 17, color: _ink(context, .8))),
                ),
              ],
            ),
          const SizedBox(height: 8),
          Text(
            [
              if (status.memPercent != null)
                '메모리 ${status.memPercent!.round()}%',
              if (status.batteryPercent != null)
                '배터리 ${status.batteryPercent!.round()}%'
                    '${status.charging == true ? ' 충전 중' : ''}',
              if (status.app != null) status.app!,
            ].join(' · '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 17, color: _ink(context, .88)),
          ),
          const SizedBox(height: 6),
          _caption(context, _captionLine(status, stale)),
        ],
      );
    } else if (widget.design == 'app') {
      face = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _eyebrow(context, eyebrow),
          const SizedBox(height: 8),
          Row(children: [
            if (status.meeting) const _PulseDot() else _dot(context),
            const SizedBox(width: 10),
            Flexible(
              child: _thin(context, status.app ?? '앱 정보 없음', 40,
                  color: status.meeting ? accent : null),
            ),
          ]),
          const SizedBox(height: 6),
          Text(
            [
              if (status.meeting) '회의 중으로 보여요',
              if (status.cpuPercent != null)
                'CPU ${status.cpuPercent!.round()}%',
              if (status.memPercent != null)
                '메모리 ${status.memPercent!.round()}%',
            ].join(' · '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 17, color: _ink(context, .88)),
          ),
          const SizedBox(height: 6),
          _caption(context, _captionLine(status, stale)),
        ],
      );
    } else {
      // 'bars': every metric that arrived, hairline bars, no chart.
      final rows = <Widget>[
        if (status.cpuPercent != null) _metricRow('CPU', status.cpuPercent!),
        if (status.memPercent != null)
          _metricRow('메모리', status.memPercent!),
        if (status.batteryPercent != null)
          _metricRow(status.charging == true ? '배터리 충전' : '배터리',
              status.batteryPercent!),
      ];
      face = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _eyebrow(context, eyebrow),
          const SizedBox(height: 4),
          if (rows.isEmpty)
            _thin(context, '받은 수치 없음', 30)
          else
            for (final row in rows) ...[row, _hairline(context)],
          const SizedBox(height: 8),
          _caption(
              context,
              [
                if (status.app != null)
                  status.meeting ? '${status.app} · 회의 중' : status.app!,
                _captionLine(status, stale),
              ].join(' · ')),
        ],
      );
    }
    return tappable(_scrim(
        context, _fitFace(Opacity(opacity: stale ? .55 : 1, child: face))));
  }
}

// ------------------------------------------------------------ actions

/// One touch action: open a URL, launch an app, or start a timer.
class CardAction {
  const CardAction(this.label, this.type, this.value);
  final String label;

  /// 'url' | 'app' | 'timer' (value = minutes as text)
  final String type;
  final String value;

  Map<String, dynamic> toJson() =>
      {'label': label, 'type': type, 'value': value};

  static CardAction? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final label = CompanionFeed._text(raw['label'], 24);
    final type = raw['type'];
    final value = raw['value'];
    if (label == null || value is! String || value.isEmpty) return null;
    if (type == 'url') {
      final uri = Uri.tryParse(value);
      if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
        return null;
      }
    } else if (type == 'timer') {
      final minutes = int.tryParse(value);
      if (minutes == null || minutes < 1 || minutes > 600) return null;
    } else if (type != 'app') {
      return null;
    }
    return CardAction(label, type as String, value);
  }
}

class ActionConfig {
  const ActionConfig({this.actions = const [], this.timerEnd, this.timerLabel});
  final List<CardAction> actions;
  final DateTime? timerEnd;
  final String? timerLabel;

  String encode() => jsonEncode({
        'actions': [for (final a in actions) a.toJson()],
        'timerEnd': timerEnd?.millisecondsSinceEpoch,
        'timerLabel': timerLabel,
      });

  factory ActionConfig.parse(String raw) {
    try {
      final data = jsonDecode(raw);
      if (data is! Map) return const ActionConfig();
      final rows = data['actions'];
      return ActionConfig(
        actions: rows is List
            ? [
                for (final row in rows)
                  if (CardAction.fromJson(row) != null)
                    CardAction.fromJson(row)!,
              ].take(4).toList()
            : const [],
        timerEnd: CompanionFeed._time(data['timerEnd']),
        timerLabel: CompanionFeed._text(data['timerLabel'], 24),
      );
    } catch (_) {
      return const ActionConfig();
    }
  }

  ActionConfig copyWith({
    List<CardAction>? actions,
    DateTime? timerEnd,
    String? timerLabel,
    bool clearTimer = false,
  }) =>
      ActionConfig(
        actions: actions ?? this.actions,
        timerEnd: clearTimer ? null : timerEnd ?? this.timerEnd,
        timerLabel: clearTimer ? null : timerLabel ?? this.timerLabel,
      );
}

/// Touch actions as large thin words, never a button grid.
class ActionCard extends StatefulWidget {
  const ActionCard({
    super.key,
    required this.raw,
    required this.design,
    required this.now,
    required this.editing,
    required this.save,
  });
  final String raw;
  final String design;
  final DateTime now;
  final bool editing;
  final Future<void> Function(String) save;
  @override
  State<ActionCard> createState() => _ActionCardState();
}

class _ActionCardState extends State<ActionCard> {
  bool _announced = false;

  ActionConfig get config => ActionConfig.parse(widget.raw);

  @override
  void didUpdateWidget(ActionCard old) {
    super.didUpdateWidget(old);
    final end = config.timerEnd;
    if (end != null && !widget.now.isBefore(end) && !_announced) {
      _announced = true;
      HapticFeedback.mediumImpact();
      SystemSound.play(SystemSoundType.alert);
    }
    if (end == null || widget.now.isBefore(end)) _announced = false;
  }

  Future<void> _run(CardAction action) async {
    if (widget.editing) return;
    try {
      switch (action.type) {
        case 'url':
          await phoneChannel.invokeMethod('openUrl', {'url': action.value});
        case 'app':
          await phoneChannel.invokeMethod('launch', {'app': action.value});
        case 'timer':
          final minutes = int.parse(action.value);
          await widget.save(config
              .copyWith(
                timerEnd: widget.now.add(Duration(minutes: minutes)),
                timerLabel: action.label,
              )
              .encode());
      }
    } on PlatformException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message ?? '열 수 없어요.')));
      }
    } on MissingPluginException {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Android에서 사용 가능해요.')));
      }
    }
  }

  Future<void> _configure() async {
    var current = config;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: StatefulBuilder(
          builder: (ctx, setSheetState) {
            Future<void> update(ActionConfig next) async {
              current = next;
              await widget.save(next.encode());
              setSheetState(() {});
            }

            Future<void> addUrl() async {
              final label = await _prompt(ctx, '이름', '');
              if (label == null || label.trim().isEmpty || !ctx.mounted) {
                return;
              }
              final url = await _prompt(ctx, '주소 (https://…)', 'https://');
              final action = url == null
                  ? null
                  : CardAction.fromJson(
                      {'label': label, 'type': 'url', 'value': url.trim()});
              if (action == null) {
                if (ctx.mounted) {
                  ScaffoldMessenger.of(ctx).showSnackBar(
                      const SnackBar(content: Text('http/https 주소만 열 수 있어요.')));
                }
                return;
              }
              await update(
                  current.copyWith(actions: [...current.actions, action]));
            }

            Future<void> addApp() async {
              List rows;
              try {
                rows = await phoneChannel.invokeListMethod('apps') ?? [];
              } catch (_) {
                rows = [];
              }
              if (!ctx.mounted) return;
              final picked = await showModalBottomSheet<Map>(
                context: ctx,
                isScrollControlled: true,
                builder: (sheetCtx) => SafeArea(
                  child: FractionallySizedBox(
                    heightFactor: .7,
                    child: ListView(
                      children: [
                        const ListTile(title: Text('앱 선택')),
                        for (final row in rows)
                          if (row is Map)
                            ListTile(
                              title: Text('${row['label']}'),
                              onTap: () => Navigator.pop(sheetCtx, row),
                            ),
                      ],
                    ),
                  ),
                ),
              );
              if (picked == null) return;
              final action = CardAction.fromJson({
                'label': picked['label'],
                'type': 'app',
                'value': picked['app'],
              });
              if (action != null) {
                await update(
                    current.copyWith(actions: [...current.actions, action]));
              }
            }

            return Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('액션 카드', style: Theme.of(ctx).textTheme.titleLarge),
                  const SizedBox(height: 8),
                  for (var i = 0; i < current.actions.length; i++)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(current.actions[i].label),
                      subtitle: Text(switch (current.actions[i].type) {
                        'url' => current.actions[i].value,
                        'timer' => '${current.actions[i].value}분 타이머',
                        _ => '앱 열기',
                      }),
                      trailing: IconButton(
                        icon: const Icon(Icons.close, size: 18),
                        tooltip: '삭제',
                        onPressed: () => update(current.copyWith(actions: [
                          for (var j = 0; j < current.actions.length; j++)
                            if (j != i) current.actions[j],
                        ])),
                      ),
                    ),
                  if (current.actions.length < 4) ...[
                    Wrap(spacing: 8, children: [
                      ActionChip(
                          label: const Text('URL 추가'), onPressed: addUrl),
                      ActionChip(label: const Text('앱 추가'), onPressed: addApp),
                      for (final minutes in [5, 10, 25, 50])
                        ActionChip(
                          label: Text('$minutes분 타이머'),
                          onPressed: () => update(current.copyWith(actions: [
                            ...current.actions,
                            CardAction('$minutes분', 'timer', '$minutes'),
                          ])),
                        ),
                    ]),
                  ] else
                    _caption(ctx, '액션은 최대 4개까지 둘 수 있어요.'),
                ],
              ),
            );
          },
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<String?> _prompt(BuildContext ctx, String title, String initial) {
    var value = initial;
    return showDialog<String>(
      context: ctx,
      builder: (dialogCtx) => AlertDialog(
        title: Text(title),
        content: TextFormField(
          initialValue: initial,
          autofocus: true,
          onChanged: (text) => value = text,
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialogCtx),
              child: const Text('취소')),
          TextButton(
              onPressed: () => Navigator.pop(dialogCtx, value),
              child: const Text('저장')),
        ],
      ),
    );
  }

  Widget _actionRow(CardAction action, double size,
      {int index = 0, bool compact = false}) {
    final end = config.timerEnd;
    final running = action.type == 'timer' &&
        end != null &&
        widget.now.isBefore(end) &&
        config.timerLabel == action.label;
    final done = action.type == 'timer' &&
        end != null &&
        !widget.now.isBefore(end) &&
        config.timerLabel == action.label;
    final remain = running ? end.difference(widget.now) : null;
    // A안: numbered hairline rows with a right-hand affordance —
    // ↗ opens, a running timer counts down in place. No button grid.
    final trailing = running
        ? '${_two(remain!.inMinutes)}:${_two(remain.inSeconds % 60)}'
        : done
            ? '완료'
            : action.type == 'timer'
                ? '${action.value}:00'
                : '↗';
    return Semantics(
      button: !widget.editing,
      label: action.label,
      child: InkWell(
        onTap: widget.editing
            ? null
            : () async {
                if (running || done) {
                  await widget.save(config.copyWith(clearTimer: true).encode());
                } else {
                  await _run(action);
                }
              },
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 9),
              child: Row(children: [
                if (!compact) ...[
                  Text(
                    _two(index + 1),
                    style: TextStyle(
                        fontSize: 14,
                        letterSpacing: 1.2,
                        color: running
                            ? Theme.of(context).colorScheme.primary
                            : _ink(context, .5)),
                  ),
                  const SizedBox(width: 14),
                ],
                Expanded(
                  child: _thin(context, action.label, size,
                      color: running
                          ? Theme.of(context).colorScheme.primary
                          : null),
                ),
                SizedBox(width: compact ? 6 : 10),
                Text(
                  trailing,
                  style: TextStyle(
                      fontSize: compact ? 13 : 16,
                      color: running
                          ? Theme.of(context).colorScheme.primary
                          : _ink(context, .62)),
                ),
              ]),
            ),
            _hairline(context),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final actions = config.actions;
    if (actions.isEmpty) {
      return Semantics(
        button: !widget.editing,
        label: '액션 추가',
        child: InkWell(
          onTap: widget.editing ? null : _configure,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _eyebrow(context, '액션'),
              const SizedBox(height: 8),
              _thin(context, '눌러서 추가', 34),
              const SizedBox(height: 6),
              _caption(context, 'URL·앱·타이머를 큰 글자로'),
            ],
          ),
        ),
      );
    }
    Widget face;
    if (widget.design == 'pair') {
      // Two columns sized to the panel (fixed 170px columns overflowed
      // narrow panels and shrank/clipped); still words, not a grid.
      // 144px columns fit a typical panel side by side; narrower
      // panels shrink the whole face via _fitFace instead of clipping.
      face = Wrap(
        spacing: 20,
        runSpacing: 4,
        children: [
          for (var i = 0; i < actions.length; i++)
            SizedBox(
                width: 144, child: _actionRow(actions[i], 20, index: i, compact: true)),
        ],
      );
    } else if (widget.design == 'single') {
      face = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _actionRow(actions.first, 42),
          for (var i = 1; i < actions.length; i++)
            _actionRow(actions[i], 24, index: i),
        ],
      );
    } else {
      face = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < actions.length; i++)
            _actionRow(actions[i], 30, index: i),
        ],
      );
    }
    // No edit chrome on the normal screen (A안): long-press opens
    // the action editor, taps run the actions.
    return GestureDetector(
      onLongPress: widget.editing ? null : _configure,
      child: _scrim(context, _fitFace(face)),
    );
  }
}
