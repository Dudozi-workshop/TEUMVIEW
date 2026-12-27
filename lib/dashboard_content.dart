import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:battery_plus/battery_plus.dart';
import 'accessory_card.dart';
import 'photo_frame.dart';
import 'music_card.dart';
import 'phone_cards.dart';
import 'world_clock.dart';
import 'layout.dart';
import 'focus_timer.dart';
import 'timer_cards.dart';
import 'reading_card.dart';
import 'weather.dart';
import 'desk_cards.dart';
import 'calendar_widgets.dart';
import 'new_cards.dart';
import 'ambient_cards.dart';
import 'companion_cards.dart';

const widgetLabels = {
  'timer': '집중 타이머',
  'quickTimer': '빠른 타이머',
  'stopwatch': '스톱워치',
  'clock': '시계',
  'date': '날짜',
  'weather': '날씨',
  'calendar': '캘린더',
  'agenda': '일정',
  'tasks': '할 일',
  'memo': '메모',
  'battery': '배터리',
  'dday': '디데이',
  'photo': '사진 액자',
  'music': '음악',
  'favorite': '즐겨찾기 앱',
  'contact': '연락처',
  'notifications': '알림 모음',
  'worldClock': '세계시계',
  'alarm': '다음 알람',
  'sun': '일출·일몰',
  'steps': '걸음수',
  'focusStats': '집중 통계',
  'quote': '한 줄 문장',
  'moon': '달 위상',
  'air': '미세먼지',
  'countdown': '행사 카운트다운',
  'breathing': '호흡',
  'ambientSound': '잔잔한 소리',
  'aiStatus': 'AI 상태',
  'webhook': '웹훅',
  'action': '액션',
  'pcStatus': 'PC 상태'
};

class DashboardContent extends StatefulWidget {
  const DashboardContent(
      {super.key,
      required this.tile,
      required this.prefs,
      required this.now,
      required this.editing,
      this.standby = false,
      this.deskStyle,
      this.deskInk});
  final DeskStyle? deskStyle;
  final Color? deskInk;
  final Tile tile;
  final SharedPreferences prefs;
  final DateTime now;
  final bool editing;

  /// Standby/dream surface: interactions stay off exactly as while
  /// editing (the surface is IgnorePointer), but live-data cards
  /// (music, notifications) keep polling their channels so the
  /// standby panel shows real data instead of a frozen empty state.
  /// Lock masking is decided by the caller (PanelDisplay) and the
  /// native channel gates, not here.
  final bool standby;
  @override
  State<DashboardContent> createState() => _ContentState();
}

class _ContentState extends State<DashboardContent> {
  bool get liveData => !widget.editing || widget.standby;
  String get storageKey => 'content_${widget.tile.id}';
  String get saved => widget.prefs.getString(storageKey) ?? '';
  int? level;
  BatteryState? batteryState;
  Timer? poll;
  final battery = Battery();
  WeatherReading? weather;
  bool weatherBusy = false;
  bool weatherError = false;
  Future<void> refreshWeather() async {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle != null && lifecycle != AppLifecycleState.resumed) return;
    final location = saved;
    final parts = location.split(',');
    if (parts.length != 2 || weatherBusy) return;
    final lat = double.tryParse(parts[0]), lon = double.tryParse(parts[1]);
    if (lat == null || lon == null) return;
    setState(() => weatherBusy = true);
    try {
      final result = await fetchWeather(lat, lon);
      if (mounted && saved == location)
        setState(() {
          weather = result;
          weatherError = false;
        });
    } catch (_) {
      if (mounted && saved == location) setState(() => weatherError = true);
    } finally {
      if (mounted) {
        setState(() => weatherBusy = false);
        if (saved != location) unawaited(refreshWeather());
      }
    }
  }

  @override
  void initState() {
    super.initState();
    if (widget.tile.kind == 'battery') {
      refresh();
      poll = Timer.periodic(const Duration(seconds: 30), (_) => refresh());
    } else if (widget.tile.kind == 'weather') {
      refreshWeather();
      poll =
          Timer.periodic(const Duration(minutes: 15), (_) => refreshWeather());
    }
  }

  Future<void> refresh() async {
    try {
      final l = await battery.batteryLevel;
      final s = await battery.batteryState;
      if (mounted)
        setState(() {
          level = l >= 0 && l <= 100 ? l : null;
          batteryState = s;
        });
    } catch (_) {
      if (mounted) setState(() => level = null);
    }
  }

  @override
  void dispose() {
    poll?.cancel();
    super.dispose();
  }

  Future<void> save(String value) async {
    if (!await widget.prefs.setString(storageKey, value))
      throw StateError('Save failed');
    if (mounted) setState(() {});
  }

  Future<String?> prompt(String title, String initial) {
    var value = initial;
    return showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
              title: Text(title),
              content: TextFormField(
                  initialValue: initial,
                  maxLines: 3,
                  autofocus: true,
                  onChanged: (text) => value = text),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('취소')),
                TextButton(
                    onPressed: () => Navigator.pop(ctx, value),
                    child: const Text('저장')),
              ],
            ));
  }

  List<Map<String, dynamic>> get tasks {
    try {
      return (jsonDecode(saved) as List)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
    } catch (_) {
      return [];
    }
  }

  String two(int n) => n.toString().padLeft(2, '0');
  Future<void> setWeatherLocation({String title = '날씨 위치'}) async {
    final picked = await showModalBottomSheet<String>(
        context: context,
        builder: (ctx) => SafeArea(
                child: ListView(shrinkWrap: true, children: [
              ListTile(title: Text(title)),
              for (final (city, coordinates) in const [
                ('서울', '37.57,126.98'),
                ('부산', '35.18,129.08'),
                ('제주', '33.50,126.53')
              ])
                ListTile(
                    leading: const Icon(Icons.place_outlined),
                    title: Text(city),
                    onTap: () => Navigator.pop(ctx, coordinates)),
              ListTile(
                  leading: const Icon(Icons.edit_location_alt_outlined),
                  title: const Text('좌표 직접 입력'),
                  onTap: () => Navigator.pop(ctx, 'manual')),
            ])));
    if (picked == null || !mounted) return;
    final value = picked == 'manual' ? await prompt('위도, 경도', saved) : picked;
    if (value == null || !mounted) return;
    final parts = value.split(',');
    final lat = double.tryParse(parts.first.trim());
    final lon = parts.length == 2 ? double.tryParse(parts.last.trim()) : null;
    if (lat == null ||
        lon == null ||
        !lat.isFinite ||
        !lon.isFinite ||
        lat.abs() > 90 ||
        lon.abs() > 180) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('위도와 경도를 확인해 주세요. 예: 37.57, 126.98')));
      return;
    }
    await save('$lat,$lon');
    if (!mounted) return;
    setState(() {
      weather = null;
      weatherError = false;
    });
    if (widget.tile.kind == 'weather') await refreshWeather();
  }

  Future<void> weatherOptions() async {
    if (saved.isEmpty) {
      await setWeatherLocation();
      return;
    }
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
          child: ListView(shrinkWrap: true, children: [
        ListTile(
            title: const Text('날씨'), subtitle: Text('MET Norway · $saved')),
        if (weather != null)
          for (final d in weather!.days)
            ListTile(
                title: Text(
                    '${d.date.month}/${d.date.day} · ${describeWeather(d.code)}'),
                trailing: Text('${d.low.round()}° / ${d.high.round()}°')),
        const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16),
            child: SelectableText(
                'MET Norway · CC BY 4.0\nhttps://creativecommons.org/licenses/by/4.0/\n휴대폰 시간대 기준. 최저·최고는 제공된 시간대별 예보에서 계산합니다.')),
        ListTile(
            leading: const Icon(Icons.refresh),
            title: const Text('새로고침'),
            enabled: !weatherBusy,
            onTap: () => Navigator.pop(ctx, 'refresh')),
        ListTile(
            leading: const Icon(Icons.place_outlined),
            title: const Text('위치 설정'),
            enabled: !weatherBusy,
            onTap: () => Navigator.pop(ctx, 'location')),
      ])),
    );
    if (!mounted) return;
    if (action == 'location') await setWeatherLocation();
    if (action == 'refresh') await refreshWeather();
  }

  Future<void> editMemo() async {
    final value = await prompt('메모', saved);
    if (value != null) await save(value);
  }

  Future<void> addTask() async {
    final value = await prompt('할 일', '');
    if (value == null || value.trim().isEmpty) return;
    await save(
      jsonEncode([
        ...tasks,
        {'text': value.trim(), 'done': false},
      ]),
    );
  }

  /// Sun card coordinates: its own when set, otherwise reused from any
  /// weather card already placed on a dashboard.
  String? get sunCoordinates {
    if (parseCoordinates(saved) != null) return saved;
    for (final key in widget.prefs.getKeys()) {
      if (!key.startsWith('panel_stacks_')) continue;
      try {
        final data = jsonDecode(widget.prefs.getString(key) ?? '');
        if (data is! Map) continue;
        for (final side in ['first', 'second']) {
          final cards = data[side];
          if (cards is! List) continue;
          for (final card in cards) {
            if (card is Map && card['kind'] == 'weather') {
              final coords =
                  widget.prefs.getString('content_${card['id']}') ?? '';
              if (parseCoordinates(coords) != null) return coords;
            }
          }
        }
      } catch (_) {}
    }
    return null;
  }

  void recordFocus(int minutes, int endMillis) {
    final stats = FocusStats.parse(widget.prefs.getString('focus_stats'));
    final next = stats.record(DateTime.now(), minutes, endMillis);
    if (!identical(next, stats)) {
      widget.prefs.setString('focus_stats', next.encode());
    }
  }

  Map<String, dynamic>? stepsBaseline() {
    try {
      final data = jsonDecode(widget.prefs.getString('steps_baseline') ?? '');
      return data is Map ? Map<String, dynamic>.from(data) : null;
    } catch (_) {
      return null;
    }
  }

  Widget notesCard(bool isTask, String? design) {
    final items = isTask ? tasks : <Map<String, dynamic>>[];
    final done = items.where((e) => e['done'] == true).length;
    final first = items.indexWhere((e) => e['done'] != true);
    final title = isTask ? '할 일 $done/${items.length}' : '메모';
    final description = isTask
        ? (first >= 0
            ? items[first]['text'].toString()
            : items.isEmpty
                ? '할 일 없음'
                : '모두 완료')
        : (saved.isEmpty ? '메모 없음' : saved);
    final label = isTask ? '할 일 추가' : '메모 수정';
    final single = design == 'single';
    final indices = single
        ? [if (first >= 0) first]
        : List.generate(items.length, (i) => i);
    void toggle(int i) {
      items[i]['done'] = items[i]['done'] != true;
      save(jsonEncode(items));
    }

    Future<void> openCard() async {
      if (!isTask) {
        await editMemo();
        return;
      }
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (ctx) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: SizedBox(
              height: MediaQuery.sizeOf(ctx).height * .62,
              child: DashboardContent(
                tile: widget.tile,
                prefs: widget.prefs,
                now: widget.now,
                editing: false,
              ),
            ),
          ),
        ),
      );
      if (mounted) setState(() {});
    }

    return LayoutBuilder(
      builder: (context, c) {
        final theme = Theme.of(context).textTheme;
        final accent = Theme.of(context).colorScheme.primary;
        if (!isTask && (design == 'big' || design == 'quote')) {
          final text = Text(
            description,
            maxLines: design == 'big' ? 4 : 6,
            overflow: TextOverflow.ellipsis,
            style: design == 'big'
                ? theme.headlineMedium
                    ?.copyWith(fontWeight: FontWeight.w300, height: 1.3)
                : theme.titleLarge
                    ?.copyWith(fontWeight: FontWeight.w300, height: 1.45),
          );
          return Semantics(
            button: !widget.editing,
            label: widget.editing ? null : '메모 수정',
            child: InkWell(
              onTap: widget.editing ? null : openCard,
              child: Align(
                alignment: Alignment.centerLeft,
                child: design == 'quote'
                    ? IntrinsicHeight(
                        child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Container(width: 3, color: accent),
                          const SizedBox(width: 16),
                          Expanded(child: text),
                        ],
                      ))
                    : text,
              ),
            ),
          );
        }
        if (isTask && design == 'count') {
          final remaining = items.length - done;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Expanded(child: Text('남은 할 일', style: theme.labelLarge?.copyWith(letterSpacing: 1.1))),
                if (!widget.editing)
                  IconButton(
                    tooltip: label,
                    icon: const Icon(Icons.add, size: 21),
                    onPressed: addTask,
                  ),
              ]),
              Expanded(
                  child: Semantics(
                button: !widget.editing,
                label: widget.editing ? null : '할 일 펼치기',
                child: InkWell(
                  onTap: widget.editing ? null : openCard,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Text('$remaining',
                            style: TextStyle(
                                fontFamily: 'DeskLight',
                                fontSize: 84,
                                height: 1,
                                fontWeight: FontWeight.w300,
                                color: remaining == 0 ? accent : null)),
                        const SizedBox(width: 10),
                        Flexible(
                            child: Text(
                                items.isEmpty
                                    ? '할 일 없음'
                                    : remaining == 0
                                        ? '모두 완료'
                                        : description,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontSize: 21,
                                    fontWeight: FontWeight.w300,
                                    height: 1.25))),
                      ],
                    ),
                  ),
                ),
              )),
              LinearProgressIndicator(
                value: items.isEmpty ? 0 : done / items.length,
                color: accent,
                backgroundColor:
                    Theme.of(context).colorScheme.onSurface.withAlpha(38),
              ),
            ],
          );
        }
        if (isTask && design == 'dots') {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Expanded(child: Text(title, style: theme.labelLarge?.copyWith(letterSpacing: 1.1))),
                if (!widget.editing)
                  IconButton(
                    tooltip: label,
                    icon: const Icon(Icons.add, size: 21),
                    onPressed: addTask,
                  ),
              ]),
              Expanded(
                  child: ListView(
                padding: EdgeInsets.zero,
                children: [
                  if (items.isEmpty) Text(description, style: theme.bodyLarge),
                  for (final i in indices)
                    InkWell(
                      onTap: widget.editing ? null : () => toggle(i),
                      onLongPress: widget.editing
                          ? null
                          : () {
                              items.removeAt(i);
                              save(jsonEncode(items));
                            },
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 42),
                        child: Row(children: [
                          Container(
                            width: 10,
                            height: 10,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: items[i]['done'] == true
                                  ? accent
                                  : Theme.of(context)
                                      .colorScheme
                                      .onSurface
                                      .withValues(alpha: .3),
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                              child: Semantics(
                            checked: items[i]['done'] == true,
                            child: Text(
                              items[i]['text'].toString(),
                              style: TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w300,
                                height: 1.25,
                                decoration: items[i]['done'] == true
                                    ? TextDecoration.lineThrough
                                    : null,
                              ),
                            ),
                          )),
                        ]),
                      ),
                    ),
                ],
              )),
            ],
          );
        }
        if (c.maxWidth < 146 || c.maxHeight < 88) {
          return Semantics(
            button: !widget.editing,
            label: widget.editing ? null : title,
            child: InkWell(
              onTap: widget.editing ? null : openCard,
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  description,
                  maxLines: c.maxHeight >= 46 ? 2 : 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.titleMedium,
                ),
              ),
            ),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              height: widget.editing ? 28 : 48,
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.labelMedium,
                    ),
                  ),
                  if (!widget.editing && isTask)
                    IconButton(
                      tooltip: label,
                      icon: const Icon(Icons.add, size: 21),
                      onPressed: addTask,
                    ),
                ],
              ),
            ),
            if (isTask && design == 'progress')
              LinearProgressIndicator(
                value: items.isEmpty ? 0 : done / items.length,
                color: Theme.of(context).colorScheme.primary,
                backgroundColor:
                    Theme.of(context).colorScheme.onSurface.withAlpha(38),
              ),
            Expanded(
              child: ListView(
                padding: EdgeInsets.zero,
                children: [
                  if (!isTask || indices.isEmpty)
                    Text(
                      description,
                      maxLines: design == 'line' ? 1 : null,
                      overflow: design == 'line' ? TextOverflow.ellipsis : null,
                      style: TextStyle(
                          fontSize: design == 'line' ? 27 : 22,
                          fontWeight: FontWeight.w300,
                          height: 1.35,
                          letterSpacing: -.3),
                    ),
                  for (final i in indices)
                    Row(
                      children: [
                        Expanded(
                          child: InkWell(
                            onTap: widget.editing ? null : () => toggle(i),
                            onLongPress: widget.editing
                                ? null
                                : () {
                                    items.removeAt(i);
                                    save(jsonEncode(items));
                                  },
                            child: ConstrainedBox(
                              constraints: BoxConstraints(minHeight: single ? 64 : 52),
                              child: Row(
                                children: [
                                  ExcludeSemantics(
                                    child: Icon(
                                      items[i]['done'] == true
                                          ? Icons.check_box
                                          : Icons.check_box_outline_blank,
                                      size: 24,
                                      color: items[i]['done'] == true
                                          ? Theme.of(context)
                                              .colorScheme
                                              .primary
                                          : null,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Semantics(
                                      checked: items[i]['done'] == true,
                                      child: Text(
                                        items[i]['text'].toString(),
                                        style: TextStyle(
                                              fontSize: single ? 31 : 20,
                                              fontWeight: single
                                                  ? FontWeight.w500
                                                  : FontWeight.w300,
                                              height: 1.25,
                                              letterSpacing: -.3)
                                          .copyWith(
                                          decoration: items[i]['done'] == true
                                              ? TextDecoration.lineThrough
                                              : null,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget panel(String title, List<Widget> children) =>
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w500)),
        const SizedBox(height: 8),
        Expanded(child: ListView(padding: EdgeInsets.zero, children: children))
      ]);
  Widget action(String text, VoidCallback callback) => Align(
      alignment: Alignment.centerLeft,
      child: TextButton(
          style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
              minimumSize: const Size(48, 48)),
          onPressed: widget.editing ? null : callback,
          child: Text(text)));
  @override
  Widget build(BuildContext context) {
    final now = widget.now;
    final style = widget.deskStyle;
    if (widget.tile.kind == 'battery' && style?.design == 'devices') {
      return AccessoryCard(
          phone: level,
          charging: batteryState == BatteryState.charging,
          active: !widget.editing);
    }
    if (style != null &&
        ['clock', 'calendar', 'battery', 'weather']
            .contains(widget.tile.kind)) {
      return DeskFace(
          kind: widget.tile.kind,
          style: style,
          now: now,
          ink: widget.deskInk ?? Theme.of(context).colorScheme.onSurface,
          accent: Theme.of(context).colorScheme.primary,
          weather: weather,
          weatherStatus: weatherBusy
              ? '기온 확인 중'
              : weatherError
                  ? '다시 시도'
                  : '위치 설정',
          weatherDetail: weatherError && weather != null
              ? '${two(weather!.fetchedAt.hour)}:${two(weather!.fetchedAt.minute)} 기준'
              : null,
          battery: level,
          charging: batteryState == BatteryState.charging,
          onWeatherTap: widget.editing ? null : weatherOptions);
    }
    switch (widget.tile.kind) {
      case 'clock':
        return ReadingCard(
            label: '현재 시각',
            value: '${two(now.hour)}:${two(now.minute)}',
            large: true);
      case 'date':
        final day = const ['월', '화', '수', '목', '금', '토', '일'][now.weekday - 1];
        if (style?.design == 'big') {
          return FittedBox(
              fit: BoxFit.scaleDown,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text('${now.month}월',
                    style: Theme.of(context).textTheme.titleMedium),
                Text('${now.day}',
                    style: const TextStyle(
                        fontFamily: 'DeskLight',
                        fontSize: 96,
                        height: 1,
                        fontWeight: FontWeight.w300)),
                Text('$day요일',
                    style: TextStyle(
                        color: Theme.of(context).colorScheme.primary,
                        fontWeight: FontWeight.w600)),
              ]));
        }
        if (style?.design == 'line') {
          return Align(
              alignment: Alignment.centerLeft,
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Container(
                    width: 9,
                    height: 9,
                    decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Theme.of(context).colorScheme.primary)),
                const SizedBox(width: 14),
                Flexible(
                    child: Text('${now.month}월 ${now.day}일 $day요일',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 40,
                            height: 1.1,
                            letterSpacing: -0.8,
                            fontWeight: FontWeight.w300))),
              ]));
        }
        return ReadingCard(
            label: '$day요일',
            icon: Icons.calendar_today_outlined,
            value: '${now.month}월 ${now.day}일');
      case 'weather':
        final reading = weather;
        final state = weatherBusy
            ? '갱신 중'
            : weatherError
                ? '갱신 실패'
                : '위치 설정';
        final detail = reading == null
            ? 'MET Norway'
            : '${reading.description} · ${weatherError ? '갱신 실패' : "${two(reading.fetchedAt.hour)}:${two(reading.fetchedAt.minute)} 갱신"} · MET Norway';
        return ReadingCard(
            label: '날씨',
            icon: Icons.thermostat_outlined,
            value: reading == null ? state : '${reading.temperature.round()} °',
            detail: detail,
            onTap: widget.editing ? null : weatherOptions);
      case 'timer':
        final clock = FocusClock(saved);
        return FocusFace(
            clock: clock,
            now: now,
            design: style?.design ?? 'digits',
            save: widget.editing ? null : save,
            onFinished: widget.editing
                ? null
                : () => recordFocus(FocusClock.duration ~/ 60, clock.end));
      case 'quickTimer':
        final state = QuickTimerState.parse(saved);
        return QuickTimerFace(
            state: state,
            now: now,
            design: style?.design ?? 'chips',
            save: widget.editing ? null : save,
            onFinished: widget.editing
                ? null
                : () => recordFocus(state.duration ~/ 60, state.end));
      case 'stopwatch':
        return StopwatchFace(
            state: StopwatchState.parse(saved),
            design: style?.design ?? 'laps',
            save: widget.editing ? null : save);
      case 'agenda':
        return AgendaPanel(
            prefs: widget.prefs,
            editing: widget.editing,
            design: style?.design ?? 'agenda');
      case 'calendar':
        final first = DateTime(now.year, now.month, 1);
        final count = DateTime(now.year, now.month + 1, 0).day;
        return panel('${now.year}년 ${now.month}월', [
          for (var row = 0; row < (count + first.weekday - 1 + 6) ~/ 7; row++)
            Row(children: [
              for (var col = 0; col < 7; col++)
                Expanded(child: Builder(builder: (_) {
                  final day = row * 7 + col - first.weekday + 2;
                  return Center(
                      child: Text(day < 1 || day > count ? '' : '$day',
                          style: TextStyle(
                              fontSize: 12,
                              color: day == now.day
                                  ? Theme.of(context).colorScheme.primary
                                  : null,
                              fontWeight: day == now.day
                                  ? FontWeight.w600
                                  : FontWeight.w300)));
                }))
            ])
        ]);
      case 'memo':
        return notesCard(false, style?.design);
      case 'tasks':
        return notesCard(true, style?.design);
      case 'battery':
        final charging = batteryState == BatteryState.charging;
        return ReadingCard(
            label: charging ? '배터리 · 충전 중' : '배터리',
            icon: charging ? Icons.battery_charging_full : Icons.battery_std,
            value: level == null ? '확인 불가' : '$level%',
            fraction: level == null
                ? null
                : (level! / 100).clamp(0.0, 1.0).toDouble());
      case 'dday':
        final target = DateTime.tryParse(saved);
        final days = target == null
            ? null
            : DateTime.utc(target.year, target.month, target.day)
                .difference(DateTime.utc(now.year, now.month, now.day))
                .inDays;
        final value = days == null
            ? '목표일 미설정'
            : days == 0
                ? 'D-Day'
                : days > 0
                    ? 'D-$days'
                    : 'D+${-days}';
        Future<void> pickTarget() async {
          final d = await showDatePicker(
              context: context,
              initialDate: target ?? now,
              firstDate: DateTime(1900),
              lastDate: DateTime(2100));
          if (d != null) await save(d.toIso8601String());
        }
        if (style?.design == 'big') {
          return Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(value,
                    style: TextStyle(
                        // '목표일 미설정' is Korean: DeskLight has no
                        // Hangul, so it would fall back mismatched.
                        fontFamily:
                            value.runes.any((r) => r >= 0xAC00 && r <= 0xD7A3)
                                ? null
                                : 'DeskLight',
                        fontSize: 84,
                        height: 1,
                        letterSpacing: -1,
                        fontWeight: FontWeight.w300,
                        color: Theme.of(context).colorScheme.primary))),
            if (target != null)
              Text('${target.year}.${target.month}.${target.day}',
                  style: Theme.of(context).textTheme.labelMedium),
            action('목표일 설정', pickTarget),
          ]);
        }
        if (style?.design == 'line') {
          return Align(
              alignment: Alignment.centerLeft,
              child: Row(children: [
                Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Theme.of(context).colorScheme.primary)),
                const SizedBox(width: 14),
                Expanded(
                    child: Text(
                        target == null
                            ? value
                            : '$value · ${target.month}월 ${target.day}일',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 38,
                            height: 1.1,
                            letterSpacing: -0.6,
                            fontWeight: FontWeight.w300))),
                action('설정', pickTarget),
              ]));
        }
        return panel('디데이', [
          FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(value,
                  maxLines: 1,
                  style: TextStyle(
                      fontFamily:
                          value.runes.any((r) => r >= 0xAC00 && r <= 0xD7A3)
                              ? null
                              : 'DeskLight',
                      fontSize: 64,
                      height: 1.05,
                      letterSpacing: -0.8,
                      fontWeight: FontWeight.w300,
                      color: Theme.of(context).colorScheme.primary))),
          action('목표일 설정', pickTarget),
        ]);
      case 'photo':
        return PhotoFrame(
            raw: saved,
            now: now,
            design: style?.design ?? 'full',
            editing: widget.editing,
            save: save);
      case 'favorite':
      case 'contact':
        return ShortcutCard(
            contact: widget.tile.kind == 'contact',
            raw: saved,
            design: style?.design ??
                (widget.tile.kind == 'contact' ? 'name' : 'icon'),
            save: save,
            editing: widget.editing);
      case 'worldClock':
        return WorldClock(
            raw: saved,
            now: now,
            design: style?.design ?? 'city',
            save: save,
            editing: widget.editing);
      case 'notifications':
        return NotificationCard(
            active: liveData, design: style?.design ?? 'icons');
      case 'music':
        return MusicCard(
            active: liveData, design: style?.design ?? 'minimal');
      case 'alarm':
        return AlarmCard(
            raw: saved,
            now: now,
            design: style?.design ?? 'time',
            save: widget.editing ? null : save);
      case 'sun':
        return SunCard(
            coordinates: sunCoordinates,
            now: now,
            design: style?.design ?? 'both',
            onSetLocation: widget.editing
                ? null
                : () => setWeatherLocation(title: '일출·일몰 위치'));
      case 'steps':
        return StepsCard(
            raw: saved,
            design: style?.design ?? 'count',
            save: widget.editing ? null : save,
            baseline: stepsBaseline,
            saveBaseline: (value) =>
                widget.prefs.setString('steps_baseline', jsonEncode(value)));
      case 'focusStats':
        return FocusStatsCard(
            stats: FocusStats.parse(widget.prefs.getString('focus_stats')),
            now: now,
            design: style?.design ?? 'today');
      case 'quote':
        return QuoteCard(
            raw: saved,
            now: now,
            design: style?.design ?? 'line',
            save: widget.editing ? null : save);
      case 'moon':
        return MoonCard(now: now, design: style?.design ?? 'phase');
      case 'air':
        return AirCard(
            coordinates: sunCoordinates,
            design: style?.design ?? 'grade',
            onSetLocation: widget.editing
                ? null
                : () => setWeatherLocation(title: '미세먼지 위치'));
      case 'countdown':
        return CountdownCard(
            raw: saved,
            now: now,
            design: style?.design ?? 'dday',
            save: widget.editing ? null : save);
      case 'breathing':
        return BreathingCard(
            design: style?.design ?? 'circle', active: !widget.editing);
      case 'ambientSound':
        return AmbientSoundCard(
            design: style?.design ?? 'rain', active: !widget.editing);
      case 'aiStatus':
        return AiStatusCard(
            prefs: widget.prefs,
            now: now,
            design: style?.design ?? 'line',
            active: liveData,
            editing: widget.editing);
      case 'webhook':
        return WebhookCard(
            prefs: widget.prefs,
            now: now,
            design: style?.design ?? 'value',
            active: liveData,
            editing: widget.editing);
      case 'action':
        return ActionCard(
            raw: saved,
            design: style?.design ?? 'list',
            now: now,
            editing: widget.editing,
            save: save);
      case 'pcStatus':
        return PcStatusCard(
            prefs: widget.prefs,
            now: now,
            design: style?.design ?? 'bars',
            active: liveData,
            editing: widget.editing);
      default:
        return const SizedBox.shrink();
    }
  }
}
