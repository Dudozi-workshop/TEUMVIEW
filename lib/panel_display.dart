import 'dart:async';
import 'dart:io';
import 'custom_skin.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'board_store.dart';
import 'panel_appearance.dart';
import 'dashboard_content.dart';
import 'desk_cards.dart';
import 'layout.dart';
import 'execution_modes.dart';
import 'skin.dart';
import 'panel_stack.dart';
import 'panel_rules.dart';
import 'companion_cards.dart';
import 'package:battery_plus/battery_plus.dart';
import 'ambient_background.dart';
export 'ambient_background.dart';

const standbyChannel = MethodChannel('com.dudozi.teumview/standby');
/// Stored wallpaper ids. Sage/paper/forest/moon are legacy panel-set
/// walls kept only so already-applied panels still render; they are not
/// offered as new choices (see wallPicker in main.dart).
const wallpapers = {
  'dusk': ('더스크', Color(0xff14241e)),
  'sage': ('세이지', Color(0xffdce8d6)),
  'paper': ('페이퍼', Color(0xffeee7d6)),
  'forest': ('포레스트', Color(0xff243e35)),
  'moon': ('문라이트', Color(0xff141c31)),
};

/// Seasonal ambient background stored for a board, if any.
AmbientBackground? panelAmbient(BoardStore store, String id) =>
    AmbientBackground.fromStored(PanelAppearance(store, id).wall);

String? panelWall(BoardStore store, String id, bool desk) {
  final saved = PanelAppearance(store, id).wall;
  // Only an explicitly stored wallpaper is used. New panels seed 'none'
  // and fall back to the confirmed theme background; existing panels
  // keep whatever wall they already stored.
  return wallpapers.containsKey(saved) ? saved : null;
}

String? standbyTarget(BoardStore store, int hour) {
  if (store.prefs.getBool('standby_enabled') != true) return null;
  final night = store.prefs.getString('standby_night');
  if ((hour >= 23 || hour < 7) && store.ids.contains(night)) return night;
  final day = store.prefs.getString('standby_day') ?? 'default';
  return store.ids.contains(day) ? day : null;
}

class PanelDisplay extends StatefulWidget {
  const PanelDisplay({
    super.key,
    required this.store,
    this.id,
    this.cardId,
    this.cardStyle,
    this.standby = false,
  });
  final BoardStore store;
  final String? id;
  final String? cardId;
  final DeskStyle? cardStyle;
  final bool standby;
  @override
  State<PanelDisplay> createState() => _PanelDisplayState();
}

class _PanelDisplayState extends State<PanelDisplay> {
  Timer? tick;
  bool locked = true;
  bool checking = false;
  DateTime now = DateTime.now();
  // Rule switching on the standby surface is display-only too: the
  // stored indices stay the user's, exactly like the dashboard.
  final ruleEngine = RuleEngine();
  RuleOutcome ruleOutcome = const RuleOutcome();
  String? ruleBoardId;
  bool rulesReceiverHeld = false;
  bool phoneCharging = false;

  void evaluateRules(String id) {
    final rules = loadPanelRules(widget.store.prefs, id);
    final need = rules.any((r) => r.enabled && ruleNeedsPc(r.condition));
    if (need && !rulesReceiverHeld) {
      rulesReceiverHeld = true;
      WebhookReceiver.instance.acquire(widget.store.prefs);
    } else if (!need && rulesReceiverHeld) {
      rulesReceiverHeld = false;
      WebhookReceiver.instance.release();
    }
    if (ruleBoardId != id) {
      ruleBoardId = id;
      ruleEngine.reset();
      ruleOutcome = const RuleOutcome();
    }
    final outcome = ruleEngine.evaluate(
      rules: rules,
      stacks: widget.store.loadStacks(id),
      context: RuleContext.fromPrefs(widget.store.prefs,
          now: now, phoneCharging: phoneCharging),
      now: now,
    );
    if (!outcome.sameAs(ruleOutcome)) {
      setState(() => ruleOutcome = outcome);
    }
  }
  Future<void> refreshLock() async {
    if (checking || !widget.standby) return;
    checking = true;
    bool result = true;
    try {
      result = await standbyChannel.invokeMethod<bool>('locked') ?? true;
    } catch (_) {}
    checking = false;
    if (mounted && result != locked) setState(() => locked = result);
  }

  @override
  void initState() {
    super.initState();
    refreshLock();
    Battery().batteryState.then((state) {
      phoneCharging = state == BatteryState.charging ||
          state == BatteryState.connectedNotCharging;
    }).catchError((_) {});
    tick = Timer.periodic(const Duration(seconds: 1), (_) {
      refreshLock();
      setState(() => now = DateTime.now());
      if (widget.standby) {
        final id = widget.id ?? standbyTarget(widget.store, now.hour);
        if (id != null) evaluateRules(id);
      }
    });
  }

  @override
  void dispose() {
    tick?.cancel();
    if (rulesReceiverHeld) WebhookReceiver.instance.release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final id = widget.id ?? standbyTarget(store, now.hour);
    if (id == null) return const ColoredBox(color: Colors.black);
    final redact = shouldRedact(
        standby: widget.standby,
        locked: locked,
        showPrivate: store.prefs.getBool('standby_private') == true);
    return IgnorePointer(
      child: LayoutBuilder(
        builder: (context, c) {
          final wide = c.maxWidth > c.maxHeight;
          final b = store.load(id, wide);
          final photo = redact
              ? null
              : store.prefs.getString('board_photo_$id') ??
                  (store.prefs.containsKey('board_wall_$id') ||
                          store.prefs.containsKey('board_set_$id')
                      ? null
                      : CustomSkin.decode(store.prefs.getString('custom_skin'))
                          .photo);
          final wall = panelWall(store, id, b.desk);
          final ambient = photo == null ? panelAmbient(store, id) : null;
          final bg = wallpapers[wall]?.$2 ??
              ambient?.wallColor ??
              Theme.of(context).scaffoldBackgroundColor;
          return ColoredBox(
            color: bg,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (photo != null)
                  Image.file(File(photo),
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => const SizedBox.shrink()),
                if (photo != null) ColoredBox(color: Color.fromRGBO(0, 0, 0, photoDimFromStored(store.prefs.getDouble('photo_dim')))),
                if (photo == null && wall != null)
                  Image.asset('assets/desk/$wall.jpg', fit: BoxFit.cover),
                if (ambient != null)
                  AmbientBackgroundView(background: ambient, now: now),
                PanelStackView(
                  stacks: widget.standby
                      ? effectiveStacks(store.loadStacks(id), ruleOutcome)
                      : store.loadStacks(id),
                  interactive: false,
                  rotatePausedPanels:
                      widget.standby ? ruleOutcome.pausedPanels : const {},
                  // Auto-rotate still runs on the standby surface;
                  // persist the index so the 1s tick rebuild keeps it.
                  // Rule-driven jumps are display-only and never saved.
                  onIndexChanged: (panel, index) {
                    if (widget.standby &&
                        ruleOutcome.overrides[panel] == index) {
                      return;
                    }
                    store.saveStacks(
                        id, store.loadStacks(id).withIndex(panel, index));
                  },
                  shift: ExecutionSettings.fromPrefs(store.prefs)
                          .pixelShift(
                              store.prefs.getBool('burnin') ?? false)
                      ? pixelShiftOffset(now)
                      : Offset.zero,
                  cardBuilder: (card) {
                    final supported = deskDesigns.containsKey(card.kind);
                    final raw = store.prefs.getString('content_style_${card.id}');
                    final style = widget.cardId == card.id
                        ? widget.cardStyle
                        : supported && (b.desk || raw != null ||
                                PanelAppearance(store, id).saved.isNotEmpty)
                            ? PanelAppearance(store, id).face(card.id, card.kind)
                            : null;
                    final baseTheme = Theme.of(context);
                    final ink = style?.inkFor(baseTheme.brightness,
                        photo != null ? const Color(0xff505050) : bg);
                    final theme = ink == null
                        ? baseTheme
                        : baseTheme.copyWith(
                            brightness: ink.computeLuminance() > .5
                                ? Brightness.dark
                                : Brightness.light);
                    return Theme(
                      data: theme,
                      child: redact && isPrivateCard(card.kind, style?.design)
                          ? const Center(child: Icon(Icons.lock_outline, semanticLabel: '잠금 중 숨김'))
                          : deskSurface(style, theme.brightness, DashboardContent(
                              key: ValueKey(card.id),
                              tile: Tile(card.id, card.kind, 0, 0, 1, 1),
                              prefs: store.prefs,
                              now: now,
                              editing: true,
                              standby: widget.standby,
                              deskStyle: style,
                              deskInk: ink,
                            )),
                    );
                  },
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class StandbySettings extends StatefulWidget {
  const StandbySettings({super.key, required this.store, this.onChanged});
  final BoardStore store;

  /// Called after an execution-mode toggle so the app can re-apply
  /// wakelock / brightness / pixel shift immediately.
  final VoidCallback? onChanged;
  @override
  State<StandbySettings> createState() => _StandbySettingsState();
}

class _StandbySettingsState extends State<StandbySettings> {
  @override
  Widget build(BuildContext context) {
    final store = widget.store, p = store.prefs;
    Widget target(String key, String title, String fallback) {
      final selection = p.getString(key) ?? fallback;
      return ListTile(
        title: Text(title),
        trailing: DropdownButton<String>(
          value: store.ids.contains(selection) ? selection : '',
          items: [
            const DropdownMenuItem(value: '', child: Text('선택 안 함')),
            for (final id in store.ids)
              DropdownMenuItem(
                value: id,
                child: Text(store.name(id), overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: (v) async {
            if (v != null) {
              await p.setString(key, v);
              if (mounted) setState(() {});
            }
          },
        ),
      );
    }

    final execution = ExecutionSettings.fromPrefs(p);
    Future<void> saveExecution(String key, bool value) async {
      await p.setBool(key, value);
      widget.onChanged?.call();
      if (mounted) setState(() {});
    }

    return Scaffold(
      appBar: AppBar(title: const Text('충전·대기 화면')),
      body: ListView(
        children: [
          const ListTile(
            title: Text('충전 자동 표시',
                style: TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text(
                '아래 대기 패널을 켜고, Android 화면 보호기로 틈뷰를 선택하면 충전 중 유휴 상태일 때 자동으로 떠요. 둘 중 하나라도 없으면 뜨지 않아요.'),
          ),
          SwitchListTile(
            title: const Text('충전 시작 시 자동 표시'),
            subtitle: const Text('기본 켜짐 · 대기 패널과 화면 보호기 설정이 필요해요'),
            value: execution.chargeAutoShow,
            onChanged: (v) =>
                saveExecution(ExecutionSettings.chargeAutoShowKey, v),
          ),
          SwitchListTile(
            title: const Text('충전 해제 시 자동 종료'),
            subtitle: const Text('기본 켜짐 · 끄면 충전기를 뽑아도 대기 화면이 남아요'),
            value: execution.chargeAutoExit,
            onChanged: (v) =>
                saveExecution(ExecutionSettings.chargeAutoExitKey, v),
          ),
          const ListTile(
            title: Text('안 쓰는 폰 상시 모드',
                style: TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text(
                '화면 켜두기, 번인 방지 픽셀 이동, 야간(22시–07시) 자동 어둡게를 한 번에 켜요.'),
          ),
          SwitchListTile(
            title: const Text('상시 모드'),
            subtitle: const Text('기본 꺼짐 · 거치해둔 폰을 대시보드로 쓸 때'),
            value: execution.alwaysOn,
            onChanged: (v) =>
                saveExecution(ExecutionSettings.alwaysOnKey, v),
          ),
          const Divider(height: 1),
          SwitchListTile(
            title: const Text('대기 패널 사용'),
            value: p.getBool('standby_enabled') ?? false,
            onChanged: (v) async {
              await p.setBool('standby_enabled', v);
              if (mounted) setState(() {});
            },
          ),
          if (p.getBool('standby_enabled') == true) ...[
            target('standby_day', '기본 패널', 'default'),
            target('standby_night', '야간 패널 · 23시–07시', ''),
            ListTile(
              title: const Text('앱을 사용하지 않을 때'),
              trailing: DropdownButton<String>(
                value: p.getString('standby_idle') ?? '5',
                items: [
                  for (final n in ['0', '1', '5', '15'])
                    DropdownMenuItem(
                      value: n,
                      child: Text(n == '0' ? '꺼짐' : '$n분 후'),
                    ),
                ],
                onChanged: (v) async {
                  if (v != null) {
                    await p.setString('standby_idle', v);
                    if (mounted) setState(() {});
                  }
                },
              ),
            ),
            SwitchListTile(
              title: const Text('잠금 화면에 개인 내용 표시'),
              subtitle: const Text('일정·할 일·메모·사진·음악·알림·연락처 등 개인 카드 전부'),
              value: p.getBool('standby_private') ?? false,
              onChanged: (v) async {
                await p.setBool('standby_private', v);
                if (mounted) setState(() {});
              },
            ),
            ListTile(
              leading: const Icon(Icons.charging_station),
              title: const Text('Android 화면 보호기 설정'),
              subtitle: const Text('틈뷰를 선택하고 충전 중 실행을 켜세요.'),
              onTap: () async {
                try {
                  await standbyChannel.invokeMethod('settings');
                } catch (_) {
                  if (context.mounted)
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('기기 설정에서 화면 보호기를 검색해 주세요.')),
                    );
                }
              },
            ),
          ],
        ],
      ),
    );
  }
}
