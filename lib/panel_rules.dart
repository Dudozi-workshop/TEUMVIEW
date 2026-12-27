import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'companion_cards.dart';
import 'panel_stack.dart';

/// Rule-based panel switching (2026-12-26, PhoneBox benchmark
/// pattern): when a condition holds — a meeting on the PC, a chosen
/// app in front, an AI approval waiting, the phone charging — a
/// panel shows a chosen card; when it clears, the panel returns to
/// the card the user left it on. Rules only override the *displayed*
/// index, never the stored one, so restore is automatic and a
/// restart cannot strand a panel on the rule's card.
///
/// Conflict rules, in order:
/// 1. A manual swipe wins: rules rest for [RuleEngine.manualRest]
///    on that panel instead of yanking the card back.
/// 2. While a rule holds a panel, auto-rotate pauses there.
/// 3. A condition that flickers (app switching) keeps its hold for
///    [RuleEngine.grace] after it clears, then releases.
/// 4. List order is priority: the first matching rule per panel wins.
/// 5. Stale PC data matches nothing: old values are not "now".

const panelRulesPrefix = 'panel_rules_';

/// Condition ids a rule may test.
/// Offered conditions for general users: meeting and charging.
/// Developer conditions (pcApp fragment, aiWaiting) and pcBusy
/// (CPU 80%+, not an actionable desk signal) were pruned
/// 2026-12-26; saved rules decode, pcApp/aiWaiting still match,
/// pcBusy never does.
const ruleConditions = ['meeting', 'charging'];
const legacyRuleConditions = ['pcApp', 'aiWaiting', 'pcBusy'];

String ruleConditionLabel(String condition, [String? param]) =>
    switch (condition) {
      'meeting' => 'PC 회의 중일 때',
      'pcApp' => 'PC에서 ${param ?? '이 앱'} 쓸 때',
      'aiWaiting' => 'AI 승인 대기일 때',
      'charging' => '폰 충전 중일 때',
      'pcBusy' => 'PC가 바쁠 때 (CPU 80%+)',
      _ => condition,
    };

/// Whether the condition needs the PC companion feeding values, so
/// the surface knows to keep the webhook receiver open for rules
/// even when no companion card is visible.
bool ruleNeedsPc(String condition) =>
    condition == 'meeting' || condition == 'pcApp';

class PanelRule {
  const PanelRule({
    required this.id,
    required this.condition,
    this.param,
    required this.panel,
    required this.kind,
    this.enabled = true,
  });

  final String id;
  final String condition;

  /// App name fragment for `pcApp`; unused otherwise.
  final String? param;

  /// 0 = first panel, 1 = second panel.
  final int panel;

  /// Card kind to show in that panel (first card of the kind wins).
  final String kind;
  final bool enabled;

  PanelRule copyWith(
          {String? condition,
          String? param,
          int? panel,
          String? kind,
          bool? enabled}) =>
      PanelRule(
        id: id,
        condition: condition ?? this.condition,
        param: param ?? this.param,
        panel: panel ?? this.panel,
        kind: kind ?? this.kind,
        enabled: enabled ?? this.enabled,
      );

  String describe(Map<String, String> labels) =>
      '${ruleConditionLabel(condition, param)} → '
      '${panel == 0 ? '첫 패널' : '둘째 패널'} ${labels[kind] ?? kind}';

  Map<String, dynamic> toJson() => {
        'id': id,
        'condition': condition,
        if (param != null) 'param': param,
        'panel': panel,
        'kind': kind,
        if (!enabled) 'enabled': false,
      };

  static PanelRule? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'], condition = raw['condition'], kind = raw['kind'];
    if (id is! String || id.isEmpty) return null;
    if (!ruleConditions.contains(condition) &&
        !legacyRuleConditions.contains(condition)) return null;
    if (kind is! String || kind.isEmpty) return null;
    final param = raw['param'];
    return PanelRule(
      id: id,
      condition: condition as String,
      param: param is String && param.trim().isNotEmpty
          ? param.trim().substring(0, param.trim().length.clamp(0, 60))
          : null,
      panel: raw['panel'] == 1 ? 1 : 0,
      kind: kind,
      enabled: raw['enabled'] != false,
    );
  }
}

List<PanelRule> loadPanelRules(SharedPreferences prefs, String boardId) {
  try {
    final raw = prefs.getString('$panelRulesPrefix$boardId');
    if (raw == null) return const [];
    final list = jsonDecode(raw);
    if (list is! List) return const [];
    return [
      for (final row in list.take(20))
        if (PanelRule.fromJson(row) != null) PanelRule.fromJson(row)!,
    ];
  } catch (_) {
    return const [];
  }
}

Future<void> savePanelRules(
        SharedPreferences prefs, String boardId, List<PanelRule> rules) =>
    prefs.setString('$panelRulesPrefix$boardId',
        jsonEncode([for (final r in rules) r.toJson()]));

/// The signals rules test, gathered by the surface each evaluation.
class RuleContext {
  const RuleContext({
    this.pcApp,
    this.meeting = false,
    this.pcCpuPercent,
    this.pcFresh = false,
    this.aiWaiting = false,
    this.phoneCharging = false,
  });

  final String? pcApp;
  final bool meeting;
  final double? pcCpuPercent;

  /// PC values arrived recently; stale PC signals match nothing.
  final bool pcFresh;
  final bool aiWaiting;
  final bool phoneCharging;

  factory RuleContext.fromPrefs(SharedPreferences prefs,
      {required DateTime now, required bool phoneCharging}) {
    final pc = PcStatus.parse(prefs.getString(pcStatusKey));
    final feed = CompanionFeed.parse(prefs.getString(companionFeedKey));
    final queue = ApprovalQueue.load(prefs).pendingAt(now);
    final feedWaiting = feed.waitingApproval &&
        feed.receivedAt != null &&
        now.difference(feed.receivedAt!) < const Duration(minutes: 10);
    return RuleContext(
      pcApp: pc.app,
      meeting: pc.meeting,
      pcCpuPercent: pc.cpuPercent,
      pcFresh: pc.freshAt(now),
      aiWaiting: queue.isNotEmpty || feedWaiting,
      phoneCharging: phoneCharging,
    );
  }

  bool matches(PanelRule rule) => switch (rule.condition) {
        'meeting' => pcFresh && meeting,
        'pcApp' => pcFresh &&
            rule.param != null &&
            pcApp != null &&
            pcApp!.toLowerCase().contains(rule.param!.toLowerCase()),
        'aiWaiting' => aiWaiting,
        'charging' => phoneCharging,
        'pcBusy' => false, // pruned; saved rules stay inert
        _ => false,
      };
}

class RuleOutcome {
  const RuleOutcome({this.overrides = const {}, this.pausedPanels = const {}});

  /// Panel → card index to display instead of the stored index.
  final Map<int, int> overrides;

  /// Panels a rule currently holds; auto-rotate pauses there.
  final Set<int> pausedPanels;

  bool sameAs(RuleOutcome other) =>
      overrides.length == other.overrides.length &&
      overrides.entries.every((e) => other.overrides[e.key] == e.value) &&
      pausedPanels.length == other.pausedPanels.length &&
      pausedPanels.containsAll(other.pausedPanels);
}

class _Hold {
  _Hold(this.ruleId, this.targetIndex, this.lastMatched);
  final String ruleId;
  int targetIndex;
  DateTime lastMatched;
}

/// Stateful evaluator: holds, grace and manual-swipe rest live here,
/// per surface. Pure Dart so the conflict rules are unit-testable
/// without a widget tree.
class RuleEngine {
  static const grace = Duration(seconds: 15);
  static const manualRest = Duration(minutes: 10);

  final _holds = <int, _Hold>{};
  final _restUntil = <int, DateTime>{};
  final _swipedAt = <int, DateTime>{};

  void reset() {
    _holds.clear();
    _restUntil.clear();
    _swipedAt.clear();
  }

  /// The user dragged [panel]; the next index change on it is theirs.
  void noteUserSwipe(int panel, DateTime now) => _swipedAt[panel] = now;

  /// A panel's displayed page changed. Returns true when this was
  /// the user's swipe landing (caller persists the new index and the
  /// rule rests); false for rule-driven jumps and auto-rotate, which
  /// must not overwrite the stored index.
  bool noteIndexChanged(int panel, int index, DateTime now) {
    final swiped = _swipedAt.remove(panel);
    if (swiped == null || now.difference(swiped) > const Duration(seconds: 3)) {
      return false;
    }
    if (_holds[panel]?.targetIndex == index) return false;
    _holds.remove(panel);
    _restUntil[panel] = now.add(manualRest);
    return true;
  }

  RuleOutcome evaluate({
    required List<PanelRule> rules,
    required PanelStacks stacks,
    required RuleContext context,
    required DateTime now,
  }) {
    final overrides = <int, int>{};
    final paused = <int>{};
    for (final panel in [0, 1]) {
      if (stacks.single && panel == 1) {
        _holds.remove(panel);
        continue;
      }
      final cards = stacks.stack(panel);
      PanelRule? winner;
      var target = -1;
      final resting =
          _restUntil[panel] != null && now.isBefore(_restUntil[panel]!);
      if (!resting && cards.length > 1) {
        for (final rule in rules) {
          if (!rule.enabled || rule.panel != panel) continue;
          if (!context.matches(rule)) continue;
          final at = cards.indexWhere((c) => c.kind == rule.kind);
          if (at < 0) continue; // target card not in this panel: skip
          winner = rule;
          target = at;
          break;
        }
      }
      if (winner != null) {
        final hold = _holds[panel];
        if (hold != null && hold.ruleId == winner.id) {
          hold.targetIndex = target;
          hold.lastMatched = now;
        } else {
          _holds[panel] = _Hold(winner.id, target, now);
        }
        overrides[panel] = target;
        paused.add(panel);
      } else {
        final hold = _holds[panel];
        if (hold != null && !resting) {
          if (now.difference(hold.lastMatched) < grace &&
              hold.targetIndex < cards.length) {
            // Condition flickered off; keep showing the card a
            // little longer instead of bouncing between cards.
            overrides[panel] = hold.targetIndex;
            paused.add(panel);
          } else {
            _holds.remove(panel);
          }
        } else if (resting) {
          _holds.remove(panel);
        }
      }
    }
    return RuleOutcome(overrides: overrides, pausedPanels: paused);
  }
}

/// Applies [outcome] to [stacks] for display only; the stored
/// stacks keep the user's own indices.
PanelStacks effectiveStacks(PanelStacks stacks, RuleOutcome outcome) {
  var result = stacks;
  for (final entry in outcome.overrides.entries) {
    result = result.withIndex(entry.key, entry.value);
  }
  return result;
}

/// Rules editor: list with priority order, on/off, delete, and an
/// add/edit dialog. Target kinds are limited to cards actually in
/// the chosen panel, so a rule can never point at nothing.
Future<void> showPanelRules(
  BuildContext context, {
  required List<PanelRule> rules,
  required PanelStacks stacks,
  required Map<String, String> labels,
  required ValueChanged<List<PanelRule>> onChanged,
}) async {
  var current = [...rules];
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSheetState) {
        void update(List<PanelRule> next) {
          current = next;
          onChanged(next);
          setSheetState(() {});
        }

        Future<void> edit([PanelRule? existing]) async {
          final result = await showDialog<PanelRule>(
            context: ctx,
            builder: (_) => _RuleDialog(
                existing: existing, stacks: stacks, labels: labels),
          );
          if (result == null) return;
          update(existing == null
              ? [...current, result]
              : [
                  for (final r in current)
                    if (r.id == result.id) result else r,
                ]);
        }

        final theme = Theme.of(ctx);
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('자동 전환 규칙', style: theme.textTheme.titleLarge),
                const SizedBox(height: 8),
                Text(
                  '조건이 맞으면 패널이 정한 카드로 바뀌고, 끝나면 원래 카드로 돌아와요. '
                  '직접 넘기면 그 패널은 10분간 규칙이 쉬고, 규칙이 잡고 있는 동안 자동 교체는 멈춰요. '
                  '위 규칙부터 먼저 적용됩니다.',
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: 12),
                if (current.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: Text('아직 규칙이 없어요.'),
                  ),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (var i = 0; i < current.length; i++)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: Switch(
                            value: current[i].enabled,
                            onChanged: (v) => update([
                              for (final r in current)
                                if (r.id == current[i].id)
                                  r.copyWith(enabled: v)
                                else
                                  r,
                            ]),
                          ),
                          title: Text(current[i].describe(labels)),
                          onTap: () => edit(current[i]),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                tooltip: '위로',
                                icon: const Icon(Icons.arrow_upward, size: 18),
                                onPressed: i == 0
                                    ? null
                                    : () {
                                        final next = [...current];
                                        next.insert(i - 1, next.removeAt(i));
                                        update(next);
                                      },
                              ),
                              IconButton(
                                tooltip: '삭제',
                                icon: const Icon(Icons.close, size: 18),
                                onPressed: () => update([
                                  for (final r in current)
                                    if (r.id != current[i].id) r,
                                ]),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                FilledButton.icon(
                  onPressed: () => edit(),
                  icon: const Icon(Icons.add),
                  label: const Text('규칙 추가'),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

class _RuleDialog extends StatefulWidget {
  const _RuleDialog({this.existing, required this.stacks, required this.labels});
  final PanelRule? existing;
  final PanelStacks stacks;
  final Map<String, String> labels;
  @override
  State<_RuleDialog> createState() => _RuleDialogState();
}

class _RuleDialogState extends State<_RuleDialog> {
  late String condition = widget.existing?.condition ?? 'meeting';
  late int panel = widget.existing?.panel ?? 1;
  late String? kind = widget.existing?.kind;
  late final paramController =
      TextEditingController(text: widget.existing?.param ?? '');

  List<String> kindsIn(int panel) {
    final seen = <String>{};
    return [
      for (final card in widget.stacks.stack(panel))
        if (seen.add(card.kind)) card.kind,
    ];
  }

  @override
  void dispose() {
    paramController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final kinds = kindsIn(panel);
    if (kind == null || !kinds.contains(kind)) {
      kind = kinds.isEmpty ? null : kinds.first;
    }
    final paramOk =
        condition != 'pcApp' || paramController.text.trim().isNotEmpty;
    return AlertDialog(
      title: Text(widget.existing == null ? '규칙 추가' : '규칙 수정'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            DropdownButtonFormField<String>(
              initialValue: condition,
              decoration: const InputDecoration(labelText: '조건'),
              items: [
                for (final c in ruleConditions)
                  DropdownMenuItem(
                      value: c, child: Text(ruleConditionLabel(c, '앱 이름'))),
              ],
              onChanged: (v) => setState(() => condition = v ?? condition),
            ),
            if (condition == 'pcApp')
              TextField(
                controller: paramController,
                decoration: const InputDecoration(
                    labelText: '앱 이름에 포함된 글자', hintText: '예: Code'),
                onChanged: (_) => setState(() {}),
              ),
            const SizedBox(height: 12),
            SegmentedButton<int>(
              segments: const [
                ButtonSegment(value: 0, label: Text('첫 패널')),
                ButtonSegment(value: 1, label: Text('둘째 패널')),
              ],
              selected: {panel},
              onSelectionChanged: (v) => setState(() => panel = v.first),
            ),
            const SizedBox(height: 12),
            if (kinds.isEmpty)
              const Text('이 패널에 카드가 없어요. 먼저 카드를 추가해 주세요.')
            else
              DropdownButtonFormField<String>(
                initialValue: kind,
                decoration: const InputDecoration(labelText: '보여줄 카드'),
                items: [
                  for (final k in kinds)
                    DropdownMenuItem(
                        value: k, child: Text(widget.labels[k] ?? k)),
                ],
                onChanged: (v) => setState(() => kind = v),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('취소')),
        FilledButton(
          onPressed: kind == null || !paramOk
              ? null
              : () => Navigator.pop(
                    context,
                    PanelRule(
                      id: widget.existing?.id ??
                          DateTime.now().microsecondsSinceEpoch.toString(),
                      condition: condition,
                      param: condition == 'pcApp'
                          ? paramController.text.trim()
                          : null,
                      panel: panel,
                      kind: kind!,
                      enabled: widget.existing?.enabled ?? true,
                    ),
                  ),
          child: const Text('저장'),
        ),
      ],
    );
  }
}
