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
/// script on the same Wi-Fi pushes values in. No companion app yet:
/// approval itself is display-only here, the decision still happens
/// where the agent runs.

const companionFeedKey = 'companion_feed';
const companionCodeKey = 'webhook_pairing_code';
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
      if (request.method != 'POST' || request.uri.path != '/hook') {
        response.statusCode = HttpStatus.notFound;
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
      final feed = CompanionFeed.parse(prefs.getString(companionFeedKey))
          .applyPayload(Map<String, dynamic>.from(decoded), DateTime.now());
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

Widget _dot(BuildContext context, {bool lit = false}) => Container(
      width: 7,
      height: 7,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: lit
            ? Theme.of(context).colorScheme.primary
            : Theme.of(context).colorScheme.onSurface.withValues(alpha: .35),
      ),
    );

Widget _caption(BuildContext context, String text) => Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: Theme.of(context)
          .textTheme
          .labelSmall
          ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
    );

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

  Widget emptyFace(String label) => tappable(_fitFace(Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _thin(context, label, 28),
          const SizedBox(height: 6),
          _caption(context, '웹훅으로 연결해 주세요 · 눌러서 방법 보기'),
        ],
      )));
}

/// AI status: working / waiting approval / done, sessions, quota.
/// Display only — approving still happens on the PC for now.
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
  @override
  Widget build(BuildContext context) {
    final feed = this.feed;
    if (feed.isEmpty) return emptyFace('AI 상태');
    final accent = Theme.of(context).colorScheme.primary;
    final waiting = feed.waitingApproval;
    Widget face;
    if (widget.design == 'sessions' && feed.sessions.isNotEmpty) {
      face = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final session in feed.sessions.take(4))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(children: [
                _dot(context, lit: session.state == 'waiting'),
                const SizedBox(width: 12),
                Expanded(child: _thin(context, session.name, 22)),
                _caption(context, aiStateLabel(session.state)),
              ]),
            ),
          const SizedBox(height: 6),
          _caption(context, feed.provenance),
        ],
      );
    } else if (widget.design == 'quota') {
      final quota = feed.quotaPercent;
      face = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (quota == null)
            _thin(context, '쿼터 정보 없음', 28)
          else ...[
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(
                  '${quota.round()}',
                  style: const TextStyle(
                      fontFamily: 'DeskLight',
                      fontSize: 64,
                      height: 1,
                      fontWeight: FontWeight.w300),
                ),
                const SizedBox(width: 4),
                Flexible(child: _caption(context, '% 사용 · 보낸 값')),
              ],
            ),
            const SizedBox(height: 10),
            LayoutBuilder(builder: (context, c) {
              return Stack(children: [
                Container(
                    height: 1,
                    color: Theme.of(context)
                        .colorScheme
                        .onSurface
                        .withValues(alpha: .25)),
                Container(
                    height: 1,
                    width: c.maxWidth * (quota / 100),
                    color: accent),
              ]);
            }),
          ],
          const SizedBox(height: 8),
          _caption(
            context,
            feed.resetAt == null
                ? feed.provenance
                : '리셋까지 ${resetCountdown(feed.resetAt!, widget.now)} · ${feed.provenance}',
          ),
        ],
      );
    } else {
      // 'line': one quiet status line; waiting gets the point color.
      face = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            _dot(context, lit: waiting),
            const SizedBox(width: 12),
            Flexible(
              child: _thin(context, aiStateLabel(feed.aiState), 36,
                  color: waiting ? accent : null),
            ),
          ]),
          if (feed.title != null) ...[
            const SizedBox(height: 6),
            _thin(context, feed.title!, 20),
          ],
          if (feed.detail != null) ...[
            const SizedBox(height: 2),
            _caption(context, feed.detail!),
          ],
          const SizedBox(height: 6),
          _caption(context, feed.provenance),
        ],
      );
    }
    return tappable(_fitFace(face));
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
      face = Row(children: [
        _dot(context, lit: feed.waitingApproval),
        const SizedBox(width: 12),
        Expanded(child: _thin(context, headline, 26)),
        const SizedBox(width: 8),
        Flexible(child: _caption(context, feed.provenance)),
      ]);
    } else if (widget.design == 'source') {
      face = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _caption(context, feed.source ?? '보낸 곳 미상'),
          const SizedBox(height: 4),
          _thin(context, headline, 34),
          if (feed.detail != null) ...[
            const SizedBox(height: 4),
            _caption(context, feed.detail!),
          ],
          const SizedBox(height: 6),
          _caption(context, feed.provenance),
        ],
      );
    } else {
      // 'value': the number/word leads, provenance stays small.
      face = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (feed.title != null) _caption(context, feed.title!),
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
    return tappable(_fitFace(face));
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

  Widget _actionRow(CardAction action, double size) {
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
    final suffix = running
        ? ' · ${_two(remain!.inMinutes)}:${_two(remain.inSeconds % 60)}'
        : done
            ? ' · 완료'
            : '';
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
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(children: [
            _dot(context, lit: running),
            const SizedBox(width: 12),
            Expanded(
              child: _thin(context, '${action.label}$suffix', size,
                  color:
                      running ? Theme.of(context).colorScheme.primary : null),
            ),
          ]),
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
              _thin(context, '액션', 28),
              const SizedBox(height: 6),
              _caption(context, '눌러서 URL·앱·타이머 추가'),
            ],
          ),
        ),
      );
    }
    Widget face;
    if (widget.design == 'pair') {
      // Two columns of large words; still words, not a button grid.
      face = Wrap(
        spacing: 28,
        runSpacing: 4,
        children: [
          for (final action in actions)
            SizedBox(width: 150, child: _actionRow(action, 24)),
        ],
      );
    } else if (widget.design == 'single') {
      face = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _actionRow(actions.first, 40),
          for (final action in actions.skip(1)) _actionRow(action, 20),
        ],
      );
    } else {
      face = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final action in actions) _actionRow(action, 28),
        ],
      );
    }
    return Stack(
      children: [
        _fitFace(face),
        if (!widget.editing)
          Positioned(
            top: 0,
            right: 0,
            child: IconButton(
              icon: const Icon(Icons.tune, size: 16),
              tooltip: '액션 편집',
              visualDensity: VisualDensity.compact,
              color: Theme.of(context)
                  .colorScheme
                  .onSurface
                  .withValues(alpha: .45),
              onPressed: _configure,
            ),
          ),
      ],
    );
  }
}
