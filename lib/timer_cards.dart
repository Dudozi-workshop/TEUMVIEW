import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import 'timer_alert.dart';

/// Quick timer state, persisted in the tile's `content_<id>` string the same
/// way [FocusClock] persists: a running timer stores its absolute end time,
/// a paused one stores the remaining seconds, so panel switches and app
/// restarts keep the state intact.
class QuickTimerState {
  const QuickTimerState({
    this.presets = defaultPresets,
    this.end = 0,
    this.left = 0,
    this.duration = 0,
  });
  static const defaultPresets = [3, 5, 10];
  final List<int> presets;
  final int end;
  final int left;
  final int duration;

  factory QuickTimerState.parse(String raw) {
    try {
      final data = jsonDecode(raw);
      if (data is! Map) return const QuickTimerState();
      final rawPresets = data['presets'];
      final presets = rawPresets is List
          ? [
              for (final p in rawPresets)
                if (p is int && p >= 1 && p <= 180) p,
            ]
          : <int>[];
      int read(String key) => data[key] is int ? data[key] as int : 0;
      return QuickTimerState(
        presets: presets.isEmpty ? defaultPresets : presets.take(3).toList(),
        end: read('end'),
        left: read('left').clamp(0, 180 * 60),
        duration: read('duration').clamp(0, 180 * 60),
      );
    } catch (_) {
      return const QuickTimerState();
    }
  }

  String encode() => jsonEncode({
        'presets': presets,
        if (end > 0) 'end': end,
        if (end == 0 && left > 0) 'left': left,
        if (duration > 0) 'duration': duration,
      });

  bool runningAt(DateTime now) => end > now.millisecondsSinceEpoch;
  bool get running => runningAt(DateTime.now());
  bool get active => duration > 0 && (running || left > 0);

  int secondsLeft(DateTime now) {
    if (end > 0) {
      return ((end - now.millisecondsSinceEpoch) / 1000)
          .ceil()
          .clamp(0, duration == 0 ? 180 * 60 : duration)
          .toInt();
    }
    return left;
  }

  QuickTimerState start(int minutes, DateTime now) => QuickTimerState(
        presets: presets,
        end: now.millisecondsSinceEpoch + minutes * 60 * 1000,
        duration: minutes * 60,
      );

  QuickTimerState toggle(DateTime now) {
    final remaining = secondsLeft(now);
    if (runningAt(now) && remaining > 0) {
      return QuickTimerState(
          presets: presets, left: remaining, duration: duration);
    }
    if (remaining > 0) {
      return QuickTimerState(
        presets: presets,
        end: now.millisecondsSinceEpoch + remaining * 1000,
        duration: duration,
      );
    }
    return start(presets.first, now);
  }

  QuickTimerState reset() => QuickTimerState(presets: presets);

  QuickTimerState withPresets(List<int> next) => QuickTimerState(
        presets: next.take(3).toList(),
        end: end,
        left: left,
        duration: duration,
      );
}

/// Stopwatch state, persisted like the timers: a running stopwatch stores
/// its absolute start time plus accumulated milliseconds from earlier runs.
class StopwatchState {
  const StopwatchState(
      {this.start = 0, this.accumulated = 0, this.laps = const []});
  final int start;
  final int accumulated;
  final List<int> laps;

  factory StopwatchState.parse(String raw) {
    try {
      final data = jsonDecode(raw);
      if (data is! Map) return const StopwatchState();
      final rawLaps = data['laps'];
      return StopwatchState(
        start: data['start'] is int ? data['start'] as int : 0,
        accumulated: data['accumulated'] is int
            ? (data['accumulated'] as int).clamp(0, 24 * 60 * 60 * 1000)
            : 0,
        laps: rawLaps is List
            ? [
                for (final l in rawLaps)
                  if (l is int && l >= 0) l
              ].take(50).toList()
            : const [],
      );
    } catch (_) {
      return const StopwatchState();
    }
  }

  String encode() => jsonEncode({
        if (start > 0) 'start': start,
        if (accumulated > 0) 'accumulated': accumulated,
        if (laps.isNotEmpty) 'laps': laps,
      });

  bool get running => start > 0;

  int elapsedMs(DateTime now) =>
      accumulated +
      (running
          ? (now.millisecondsSinceEpoch - start).clamp(0, 24 * 60 * 60 * 1000)
          : 0);

  StopwatchState toggle(DateTime now) => running
      ? StopwatchState(accumulated: elapsedMs(now), laps: laps)
      : StopwatchState(
          start: now.millisecondsSinceEpoch,
          accumulated: accumulated,
          laps: laps);

  StopwatchState lap(DateTime now) => StopwatchState(
        start: start,
        accumulated: accumulated,
        laps: [...laps, elapsedMs(now)].take(50).toList(),
      );

  StopwatchState reset() => const StopwatchState();
}

/// Content copied when a panel is duplicated: presets travel, live timer
/// state does not (same rule the focus timer already had).
String? copiedTimerContent(String kind, String? value) {
  if (value == null) return null;
  return switch (kind) {
    'timer' => null,
    'quickTimer' => QuickTimerState.parse(value).reset().encode(),
    'stopwatch' => null,
    _ => value,
  };
}

String formatClockSeconds(int seconds) =>
    '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';

String formatStopwatch(int ms) {
  final totalSeconds = ms ~/ 1000;
  final hundredths = (ms % 1000) ~/ 10;
  return '${formatClockSeconds(totalSeconds)}.${hundredths.toString().padLeft(2, '0')}';
}

TextStyle _digits(BuildContext context, double size) => TextStyle(
      fontFamily: 'DeskLight',
      fontWeight: FontWeight.w300,
      fontSize: size,
      height: 1.05,
      color: Theme.of(context).colorScheme.onSurface,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

Widget _cardLabel(BuildContext context, IconData icon, String text) {
  final theme = Theme.of(context);
  return Row(mainAxisSize: MainAxisSize.min, children: [
    Container(
      width: 6,
      height: 6,
      decoration: BoxDecoration(
          shape: BoxShape.circle, color: theme.colorScheme.primary),
    ),
    const SizedBox(width: 7),
    Icon(icon, size: 15, color: theme.colorScheme.onSurfaceVariant),
    const SizedBox(width: 5),
    Flexible(
      child: Text(text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.labelLarge
              ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
    ),
  ]);
}

class QuickTimerFace extends StatefulWidget {
  const QuickTimerFace({
    super.key,
    required this.state,
    required this.now,
    required this.design,
    required this.save,
    this.onFinished,
  });
  final QuickTimerState state;
  final DateTime now;
  final String design;
  final Future<void> Function(String)? save;

  /// Called once when a running timer completes on screen.
  final VoidCallback? onFinished;
  @override
  State<QuickTimerFace> createState() => _QuickTimerFaceState();
}

class _QuickTimerFaceState extends State<QuickTimerFace> {
  final watcher = TimerFinishWatcher();
  QuickTimerState get state => widget.state;
  DateTime get now => widget.now;
  String get design => widget.design;
  Future<void> Function(String)? get save => widget.save;

  Future<void> editPresets(BuildContext context) async {
    final controllers = [
      for (var i = 0; i < 3; i++)
        TextEditingController(
            text:
                '${i < state.presets.length ? state.presets[i] : QuickTimerState.defaultPresets[i]}'),
    ];
    final result = await showDialog<List<int>>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('빠른 타이머 시간'),
        content: Row(children: [
          for (var i = 0; i < 3; i++) ...[
            if (i > 0) const SizedBox(width: 10),
            Expanded(
              child: TextField(
                controller: controllers[i],
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(suffixText: '분'),
              ),
            ),
          ],
        ]),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('취소')),
          FilledButton(
            onPressed: () {
              final values = [
                for (final c in controllers) int.tryParse(c.text.trim()),
              ];
              if (values.any((v) => v == null || v < 1 || v > 180)) return;
              Navigator.pop(ctx, values.cast<int>());
            },
            child: const Text('저장'),
          ),
        ],
      ),
    );
    for (final c in controllers) {
      c.dispose();
    }
    if (result != null) await save?.call(state.withPresets(result).encode());
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final left = state.secondsLeft(now);
    final active = state.active && left > 0;
    final finished = state.end > 0 && state.duration > 0 && left == 0;
    if (watcher.check(state.end, now)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          fireTimerFinish(context, '빠른 타이머');
          widget.onFinished?.call();
        }
      });
    }
    return LayoutBuilder(builder: (context, space) {
      final compact = space.maxWidth < 190 || space.maxHeight < 110;
      final shown = active ? state.presets : state.presets;
      final chips = compact ? shown.take(1) : shown.take(3);
      final face = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Expanded(
                child: _cardLabel(context, Icons.timer_outlined, '빠른 타이머')),
            if (save != null && !compact)
              IconButton(
                tooltip: '시간 변경',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.edit_outlined, size: 17),
                onPressed: () => editPresets(context),
              ),
          ]),
          Expanded(
            child: Center(
              child: design == 'ring'
                  ? AspectRatio(
                      aspectRatio: 1,
                      child: Stack(fit: StackFit.expand, children: [
                        CircularProgressIndicator(
                          value: active && state.duration > 0
                              ? (left / state.duration)
                                  .clamp(0.0, 1.0)
                                  .toDouble()
                              : 0,
                          color: theme.colorScheme.primary,
                          strokeWidth: 5,
                          backgroundColor:
                              theme.colorScheme.onSurface.withAlpha(38),
                        ),
                        Center(
                            child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 18),
                            child: Text(
                              active || finished
                                  ? formatClockSeconds(left)
                                  : '${state.presets.first}:00',
                              maxLines: 1,
                              style: _digits(context, 48),
                            ),
                          ),
                        )),
                      ]),
                    )
                  : FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        active || finished
                            ? formatClockSeconds(left)
                            : '${state.presets.first}:00',
                        maxLines: 1,
                        style: _digits(context, 64),
                      ),
                    ),
            ),
          ),
          if (finished)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text('완료',
                  style: theme.textTheme.labelLarge?.copyWith(
                      color: theme.colorScheme.primary,
                      fontWeight: FontWeight.w700)),
            ),
          if (design != 'ring' &&
              ((active && state.duration > 0) || design == 'bar'))
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  minHeight: design == 'bar' ? 8 : 4,
                  value: state.duration > 0
                      ? (left / state.duration).clamp(0.0, 1.0).toDouble()
                      : 0,
                  color: theme.colorScheme.primary,
                  backgroundColor: theme.colorScheme.onSurface.withAlpha(38),
                ),
              ),
            ),
          // 'digits' stays bare: presets as quiet text when idle,
          // only pause/reset while running. Other faces keep chips.
          if (design == 'digits' && !active && save != null)
            Row(
              children: [
                for (final minutes in chips) ...[
                  if (minutes != chips.first)
                    Text(' · ',
                        style: TextStyle(
                            color: theme.colorScheme.onSurfaceVariant)),
                  InkWell(
                    onTap: () =>
                        save!(state.start(minutes, DateTime.now()).encode()),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 4, vertical: 8),
                      child: Text('$minutes분',
                          style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w300,
                              color: theme.colorScheme.onSurfaceVariant)),
                    ),
                  ),
                ],
              ],
            ),
          if (design == 'digits' && active && save != null)
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              IconButton(
                tooltip: state.running ? '일시정지' : '계속',
                icon: Icon(state.running ? Icons.pause : Icons.play_arrow),
                onPressed: () => save!(state.toggle(DateTime.now()).encode()),
              ),
              IconButton(
                tooltip: '초기화',
                icon: const Icon(Icons.replay),
                onPressed: () => save!(state.reset().encode()),
              ),
            ]),
          if (design != 'digits')
            Row(
              mainAxisAlignment:
                  compact ? MainAxisAlignment.center : MainAxisAlignment.start,
              children: [
                for (final minutes in chips) ...[
                  if (minutes != chips.first) const SizedBox(width: 8),
                  ChoiceChip(
                    label: Text('$minutes분'),
                    // Point color only (amber by default), hairline
                    // outline otherwise; no filled teal chip.
                    selectedColor: theme.colorScheme.primary,
                    backgroundColor: Colors.transparent,
                    side: BorderSide(
                        color: theme.colorScheme.onSurface.withAlpha(70)),
                    showCheckmark: false,
                    labelStyle: TextStyle(
                        color: active && state.duration == minutes * 60
                            ? theme.colorScheme.surface
                            : theme.colorScheme.onSurface),
                    selected: active && state.duration == minutes * 60,
                    onSelected: save == null
                        ? null
                        : (_) => save!(
                            state.start(minutes, DateTime.now()).encode()),
                  ),
                ],
                if (!compact) const Spacer(),
                if (active && save != null) ...[
                  IconButton(
                    tooltip: state.running ? '일시정지' : '계속',
                    icon: Icon(state.running ? Icons.pause : Icons.play_arrow),
                    onPressed: () =>
                        save!(state.toggle(DateTime.now()).encode()),
                  ),
                  IconButton(
                    tooltip: '초기화',
                    icon: const Icon(Icons.replay),
                    onPressed: () => save!(state.reset().encode()),
                  ),
                ],
              ],
            ),
        ],
      );
      if (!compact || save == null) return face;
      return Semantics(
        button: true,
        label: active ? '빠른 타이머 일시정지 또는 계속' : '빠른 타이머 시작',
        child: InkWell(
          onTap: () => save!(state.toggle(DateTime.now()).encode()),
          onLongPress: () => editPresets(context),
          child: face,
        ),
      );
    });
  }
}

class StopwatchFace extends StatefulWidget {
  const StopwatchFace({
    super.key,
    required this.state,
    required this.design,
    required this.save,
  });
  final StopwatchState state;
  final String design;
  final Future<void> Function(String)? save;
  @override
  State<StopwatchFace> createState() => _StopwatchFaceState();
}

class _StopwatchFaceState extends State<StopwatchFace> {
  Timer? ticker;

  void syncTicker() {
    ticker?.cancel();
    ticker = null;
    if (widget.state.running) {
      ticker = Timer.periodic(const Duration(milliseconds: 50), (_) {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  void initState() {
    super.initState();
    syncTicker();
  }

  @override
  void didUpdateWidget(StopwatchFace old) {
    super.didUpdateWidget(old);
    if (old.state.running != widget.state.running) syncTicker();
  }

  @override
  void dispose() {
    ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final state = widget.state;
    final elapsed = state.elapsedMs(DateTime.now());
    final save = widget.save;
    return LayoutBuilder(builder: (context, space) {
      final compact = space.maxWidth < 190 || space.maxHeight < 110;
      final showLaps = widget.design == 'laps' &&
          state.laps.isNotEmpty &&
          space.maxHeight >= 150;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _cardLabel(context, Icons.timer_outlined, '스톱워치'),
          Expanded(
            child: Center(
              child: widget.design == 'ring'
                  ? AspectRatio(
                      aspectRatio: 1,
                      child: Stack(fit: StackFit.expand, children: [
                        CircularProgressIndicator(
                          value: (elapsed % 60000) / 60000,
                          color: theme.colorScheme.primary,
                          strokeWidth: 5,
                          backgroundColor:
                              theme.colorScheme.onSurface.withAlpha(38),
                        ),
                        Center(
                            child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            child: Text(formatStopwatch(elapsed),
                                maxLines: 1, style: _digits(context, 42)),
                          ),
                        )),
                      ]),
                    )
                  : FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(formatStopwatch(elapsed),
                          maxLines: 1, style: _digits(context, 56)),
                    ),
            ),
          ),
          if (showLaps)
            for (var i = state.laps.length - 1;
                i >= 0 && i >= state.laps.length - 3;
                i--)
              Padding(
                padding: const EdgeInsets.only(bottom: 2),
                child: Row(children: [
                  Text('랩 ${i + 1}',
                      style: theme.textTheme.labelMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant)),
                  const Spacer(),
                  Text(formatStopwatch(state.laps[i]),
                      style: _digits(context, 15)),
                ]),
              ),
          if (save != null)
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton.filled(
                  tooltip: state.running ? '정지' : '시작',
                  style: IconButton.styleFrom(
                    backgroundColor: theme.colorScheme.primary,
                    foregroundColor: theme.colorScheme.surface,
                  ),
                  icon: Icon(state.running ? Icons.pause : Icons.play_arrow),
                  onPressed: () => save(state.toggle(DateTime.now()).encode()),
                ),
                if (!compact) ...[
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: '랩',
                    icon: const Icon(Icons.flag_outlined),
                    onPressed: elapsed == 0
                        ? null
                        : () => save(state.lap(DateTime.now()).encode()),
                  ),
                  IconButton(
                    tooltip: '초기화',
                    icon: const Icon(Icons.replay),
                    onPressed: elapsed == 0 && state.laps.isEmpty
                        ? null
                        : () => save(state.reset().encode()),
                  ),
                ],
              ],
            ),
        ],
      );
    });
  }
}
