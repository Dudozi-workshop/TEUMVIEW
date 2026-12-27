import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Cards added 2026-12-13: next alarm, sunrise/sunset, steps, focus
/// stats, and a one-line quote. Same face rules as the rest of the
/// library: pure black, spacing and hairlines only, thin numerals,
/// one point color, no permanent chrome on the normal screen.

const alarmChannel = MethodChannel('com.dudozi.teumview/alarm');
const stepsChannel = MethodChannel('com.dudozi.teumview/steps');

String _two(int n) => n.toString().padLeft(2, '0');

/// DeskLight (OpenSans Light) carries no Hangul glyphs, so a large
/// Korean value set in it falls back to a mismatched system weight
/// (and renders as tofu in captures). Korean values use the system
/// font at the same thin weight instead; pure numerals keep DeskLight.
bool containsHangul(String text) =>
    text.runes.any((r) => r >= 0xAC00 && r <= 0xD7A3);

TextStyle quietValueStyle(String value, Color color) {
  final hangul = containsHangul(value);
  return TextStyle(
    fontFamily: hangul ? null : 'DeskLight',
    fontFamilyFallback: const ['sans-serif'],
    fontWeight: FontWeight.w300,
    fontSize: hangul ? 60 : 72,
    height: 1.05,
    letterSpacing: hangul ? -1.2 : 0,
    color: color,
    fontFeatures: const [FontFeature.tabularFigures()],
  );
}
String clockText(DateTime t) => '${_two(t.hour)}:${_two(t.minute)}';

/// Shared quiet card face: small muted label, large thin value,
/// optional muted detail. No background of its own.
class QuietCard extends StatelessWidget {
  const QuietCard({
    super.key,
    required this.label,
    required this.value,
    this.detail,
    this.icon,
    this.onTap,
    this.fraction,
    this.center = false,
  });
  final String label, value;
  final String? detail;
  final IconData? icon;
  final VoidCallback? onTap;
  final double? fraction;
  final bool center;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final align = center ? CrossAxisAlignment.center : CrossAxisAlignment.start;
    return Semantics(
      label: [label, value, if (detail != null) detail!].join(', '),
      button: onTap != null,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        child: LayoutBuilder(builder: (context, c) {
          final compact = c.maxHeight < 92;
          return Column(
            crossAxisAlignment: align,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (!compact)
                Row(mainAxisSize: MainAxisSize.min, children: [
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: theme.colorScheme.primary),
                  ),
                  const SizedBox(width: 7),
                  if (icon != null) ...[
                    Icon(icon, size: 15, color: muted),
                    const SizedBox(width: 5),
                  ],
                  Flexible(
                    child: Text(label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelMedium),
                  ),
                ]),
              const SizedBox(height: 6),
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: center ? Alignment.center : Alignment.centerLeft,
                  child: Text(value,
                      maxLines: 1,
                      style: quietValueStyle(
                          value, theme.colorScheme.onSurface)),
                ),
              ),
              if (fraction != null) ...[
                const SizedBox(height: 10),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    minHeight: 3,
                    value: fraction!.clamp(0.0, 1.0).toDouble(),
                    color: theme.colorScheme.primary,
                    backgroundColor: theme.colorScheme.onSurface.withAlpha(38),
                  ),
                ),
              ],
              if (detail != null && c.maxHeight >= 76) ...[
                const SizedBox(height: 8),
                Text(detail!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textAlign: center ? TextAlign.center : TextAlign.start,
                    style: theme.textTheme.bodySmall),
              ],
            ],
          );
        }),
      ),
    );
  }
}

// ---------------------------------------------------------------- alarm

/// App-side alarm time stored in the card content. Display only: the
/// card shows when the next alarm is, it does not ring. The system
/// alarm clock (when one is set) takes precedence and is read through
/// [alarmChannel]; no permission is needed for that.
class AlarmSetting {
  const AlarmSetting(this.hour, this.minute);
  final int hour, minute;

  static AlarmSetting? parse(String raw) {
    try {
      final data = jsonDecode(raw);
      if (data is! Map) return null;
      final h = data['hour'], m = data['minute'];
      if (h is int && m is int && h >= 0 && h < 24 && m >= 0 && m < 60) {
        return AlarmSetting(h, m);
      }
    } catch (_) {}
    return null;
  }

  String encode() => jsonEncode({'hour': hour, 'minute': minute});

  DateTime nextFrom(DateTime now) {
    var next = DateTime(now.year, now.month, now.day, hour, minute);
    if (!next.isAfter(now)) next = next.add(const Duration(days: 1));
    return next;
  }
}

String untilText(DateTime now, DateTime target) {
  final diff = target.difference(now);
  if (diff.inMinutes < 1) return '곧';
  if (diff.inHours < 1) return '${diff.inMinutes}분 뒤';
  final rest = diff.inMinutes % 60;
  return rest == 0 ? '${diff.inHours}시간 뒤' : '${diff.inHours}시간 $rest분 뒤';
}

class AlarmCard extends StatefulWidget {
  const AlarmCard({
    super.key,
    required this.raw,
    required this.now,
    required this.design,
    required this.save,
    this.systemAlarm,
  });
  final String raw;
  final DateTime now;
  final String design;

  /// Null while editing / on the standby surface: display only.
  final Future<void> Function(String)? save;

  /// Injectable for tests; defaults to the platform channel.
  final Future<DateTime?> Function()? systemAlarm;

  @override
  State<AlarmCard> createState() => _AlarmCardState();
}

class _AlarmCardState extends State<AlarmCard> {
  DateTime? systemNext;
  bool checked = false;

  Future<DateTime?> _loadSystem() async {
    if (widget.systemAlarm != null) return widget.systemAlarm!();
    try {
      final millis = await alarmChannel.invokeMethod<int>('nextAlarm');
      return millis == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(millis);
    } catch (_) {
      return null;
    }
  }

  @override
  void initState() {
    super.initState();
    _loadSystem().then((value) {
      if (mounted) {
        setState(() {
          systemNext = value;
          checked = true;
        });
      }
    });
  }

  Future<void> _edit() async {
    final setting = AlarmSetting.parse(widget.raw);
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          const ListTile(
            title: Text('다음 알람'),
            subtitle: Text('시스템 알람이 있으면 그걸 보여줘요. 앱 내 시간은 표시용이라 소리가 나지 않아요.'),
          ),
          ListTile(
            leading: const Icon(Icons.alarm),
            title: const Text('앱 내 알람 시간 설정'),
            onTap: () => Navigator.pop(ctx, 'set'),
          ),
          if (setting != null)
            ListTile(
              leading: const Icon(Icons.alarm_off_outlined),
              title: const Text('앱 내 알람 끄기'),
              onTap: () => Navigator.pop(ctx, 'clear'),
            ),
        ]),
      ),
    );
    if (!mounted || action == null) return;
    if (action == 'clear') {
      await widget.save?.call('');
      return;
    }
    final picked = await showTimePicker(
      context: context,
      initialTime: setting == null
          ? const TimeOfDay(hour: 7, minute: 0)
          : TimeOfDay(hour: setting.hour, minute: setting.minute),
    );
    if (picked != null && mounted) {
      await widget.save
          ?.call(AlarmSetting(picked.hour, picked.minute).encode());
    }
  }

  @override
  Widget build(BuildContext context) {
    final now = widget.now;
    final setting = AlarmSetting.parse(widget.raw);
    final system =
        systemNext != null && systemNext!.isAfter(now) ? systemNext : null;
    final target = system ?? setting?.nextFrom(now);
    if (target == null) {
      return QuietCard(
        label: '다음 알람',
        value: checked ? '없음' : '—',
        detail: widget.save == null ? null : '눌러서 알람 시간 설정',
        icon: Icons.alarm,
        onTap: widget.save == null ? null : _edit,
      );
    }
    final tomorrow = target.day != now.day;
    if (widget.design == 'line') {
      final theme = Theme.of(context);
      return Semantics(
        label: '다음 알람 ${clockText(target)}, ${untilText(now, target)}',
        button: widget.save != null,
        excludeSemantics: true,
        child: InkWell(
          onTap: widget.save == null ? null : _edit,
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.alarm, size: 22, color: theme.colorScheme.primary),
                const SizedBox(width: 12),
                Text(clockText(target),
                    style: TextStyle(
                      fontFamily: 'DeskLight',
                      fontWeight: FontWeight.w300,
                      fontSize: 54,
                      height: 1.05,
                      color: theme.colorScheme.onSurface,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    )),
                const SizedBox(width: 14),
                Text('${tomorrow ? '내일 · ' : ''}${untilText(now, target)}',
                    style: theme.textTheme.bodyMedium),
              ]),
            ),
          ),
        ),
      );
    }
    final remain = widget.design == 'remain';
    return QuietCard(
      label: '다음 알람',
      value: remain ? untilText(now, target) : clockText(target),
      detail:
          '${tomorrow ? '내일 ' : ''}${remain ? clockText(target) : untilText(now, target)}'
          ' · ${system != null ? '시스템 알람' : '앱 내 표시용'}',
      icon: Icons.alarm,
      onTap: widget.save == null ? null : _edit,
    );
  }
}

// ------------------------------------------------------------------ sun

/// Sunrise/sunset from coordinates (NOAA approximation, accurate to a
/// couple of minutes). Returns local minutes-from-midnight, or null
/// during polar day/night.
({int sunrise, int sunset})? sunTimes(
    DateTime date, double lat, double lon, Duration utcOffset) {
  if (!lat.isFinite || !lon.isFinite || lat.abs() > 90 || lon.abs() > 180) {
    return null;
  }
  final start = DateTime(date.year);
  final doy = date.difference(start).inDays + 1;
  final gamma = 2 * math.pi / 365 * (doy - 1);
  final eqtime = 229.18 *
      (0.000075 +
          0.001868 * math.cos(gamma) -
          0.032077 * math.sin(gamma) -
          0.014615 * math.cos(2 * gamma) -
          0.040849 * math.sin(2 * gamma));
  final decl = 0.006918 -
      0.399912 * math.cos(gamma) +
      0.070257 * math.sin(gamma) -
      0.006758 * math.cos(2 * gamma) +
      0.000907 * math.sin(2 * gamma) -
      0.002697 * math.cos(3 * gamma) +
      0.00148 * math.sin(3 * gamma);
  final latRad = lat * math.pi / 180;
  final cosHa =
      math.cos(90.833 * math.pi / 180) / (math.cos(latRad) * math.cos(decl)) -
          math.tan(latRad) * math.tan(decl);
  if (cosHa < -1 || cosHa > 1) return null;
  final ha = math.acos(cosHa) * 180 / math.pi;
  int local(double utcMinutes) =>
      (utcMinutes + utcOffset.inMinutes).round() % 1440;
  return (
    sunrise: local(720 - 4 * (lon + ha) - eqtime),
    sunset: local(720 - 4 * (lon - ha) - eqtime),
  );
}

String minutesText(int minutes) =>
    '${_two(minutes ~/ 60)}:${_two(minutes % 60)}';

/// Coordinates are stored like the weather card's (`lat,lon`) so the
/// sun card can reuse a weather card's location verbatim.
(double, double)? parseCoordinates(String raw) {
  final parts = raw.split(',');
  if (parts.length != 2) return null;
  final lat = double.tryParse(parts[0].trim());
  final lon = double.tryParse(parts[1].trim());
  if (lat == null || lon == null || lat.abs() > 90 || lon.abs() > 180) {
    return null;
  }
  return (lat, lon);
}

class SunCard extends StatelessWidget {
  const SunCard({
    super.key,
    required this.coordinates,
    required this.now,
    required this.design,
    required this.onSetLocation,
  });

  /// Own coordinates, or a weather card's reused ones; null = unset.
  final String? coordinates;
  final DateTime now;
  final String design;
  final VoidCallback? onSetLocation;

  @override
  Widget build(BuildContext context) {
    final parsed = coordinates == null ? null : parseCoordinates(coordinates!);
    final times = parsed == null
        ? null
        : sunTimes(now, parsed.$1, parsed.$2, now.timeZoneOffset);
    if (times == null) {
      return QuietCard(
        label: '일출·일몰',
        value: '위치 없음',
        detail: onSetLocation == null ? null : '눌러서 위치 설정 · 날씨 위치 재사용',
        icon: Icons.wb_twilight,
        onTap: onSetLocation,
      );
    }
    final daylight = (times.sunset - times.sunrise) % 1440;
    final daylightText = '낮 ${daylight ~/ 60}시간 ${daylight % 60}분';
    if (design == 'next') {
      final nowMinutes = now.hour * 60 + now.minute;
      final (label, at) = nowMinutes < times.sunrise
          ? ('일출', times.sunrise)
          : nowMinutes < times.sunset
              ? ('일몰', times.sunset)
              : ('내일 일출', times.sunrise);
      return QuietCard(
        label: label,
        value: minutesText(at),
        detail:
            '일출 ${minutesText(times.sunrise)} · 일몰 ${minutesText(times.sunset)} · $daylightText',
        icon: Icons.wb_twilight,
        onTap: onSetLocation,
      );
    }
    if (design == 'sunset') {
      // Winter face: today's sunset as the day's quiet boundary.
      final nowMinutes = now.hour * 60 + now.minute;
      return QuietCard(
        label: '일몰',
        value: minutesText(times.sunset),
        detail: nowMinutes < times.sunset
            ? '오늘 해 지는 시간 · $daylightText'
            : '해가 졌어요 · $daylightText',
        onTap: onSetLocation,
      );
    }
    final theme = Theme.of(context);
    if (design == 'arc') {
      final nowMinutes = now.hour * 60 + now.minute;
      final span = math.max(1, times.sunset - times.sunrise);
      final t = ((nowMinutes - times.sunrise) / span).clamp(0.0, 1.0);
      return Semantics(
        label:
            '일출 ${minutesText(times.sunrise)}, 일몰 ${minutesText(times.sunset)}, $daylightText',
        button: onSetLocation != null,
        excludeSemantics: true,
        child: InkWell(
          onTap: onSetLocation,
          child: LayoutBuilder(builder: (context, c) {
            final compact = c.maxHeight < 92;
            return Column(children: [
              Expanded(
                child: CustomPaint(
                  size: Size.infinite,
                  painter: _SunArcPainter(
                    t.toDouble(),
                    nowMinutes >= times.sunrise && nowMinutes <= times.sunset,
                    theme.colorScheme.onSurface,
                    theme.colorScheme.primary,
                  ),
                ),
              ),
              const SizedBox(height: 6),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Text('일출 ${minutesText(times.sunrise)}',
                      style: theme.textTheme.bodySmall),
                  const SizedBox(width: 18),
                  if (!compact) ...[
                    Text(daylightText, style: theme.textTheme.bodySmall),
                    const SizedBox(width: 18),
                  ],
                  Text('일몰 ${minutesText(times.sunset)}',
                      style: theme.textTheme.bodySmall),
                ]),
              ),
            ]);
          }),
        ),
      );
    }
    Widget side(String label, int at, IconData icon) => Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(icon, size: 16, color: theme.colorScheme.primary),
                const SizedBox(width: 6),
                Text(label, style: theme.textTheme.labelMedium),
              ]),
              const SizedBox(height: 4),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(minutesText(at),
                    maxLines: 1,
                    style: TextStyle(
                      fontFamily: 'DeskLight',
                      fontWeight: FontWeight.w300,
                      fontSize: 56,
                      height: 1.05,
                      color: theme.colorScheme.onSurface,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    )),
              ),
            ],
          ),
        );
    return Semantics(
      label:
          '일출 ${minutesText(times.sunrise)}, 일몰 ${minutesText(times.sunset)}, $daylightText',
      button: onSetLocation != null,
      excludeSemantics: true,
      child: InkWell(
        onTap: onSetLocation,
        child: LayoutBuilder(builder: (context, c) {
          return Column(children: [
            Expanded(
              child: Row(children: [
                side('일출', times.sunrise, Icons.wb_sunny_outlined),
                const SizedBox(width: 16),
                side('일몰', times.sunset, Icons.nights_stay_outlined),
              ]),
            ),
            if (c.maxHeight >= 92)
              Align(
                alignment: Alignment.centerLeft,
                child: Text(daylightText, style: theme.textTheme.bodySmall),
              ),
          ]);
        }),
      ),
    );
  }
}

// ---------------------------------------------------------------- steps

enum StepsStatus { checking, ok, permission, unavailable }

/// Today's steps derived from the cumulative step-counter sensor.
/// [stored] is the baseline record kept between launches; a reboot
/// (counter going backwards) keeps today's already-counted steps.
({int today, Map<String, dynamic> stored}) resolveSteps(
    Map<String, dynamic>? stored, int total, DateTime now) {
  final todayKey = '${now.year}-${_two(now.month)}-${_two(now.day)}';
  final base = stored?['base'];
  final date = stored?['date'];
  final counted = stored?['today'];
  if (date != todayKey || base is! int) {
    return (
      today: 0,
      stored: {'date': todayKey, 'base': total, 'today': 0},
    );
  }
  if (total < base) {
    // Counter reset (reboot): keep what today already had.
    final kept = counted is int ? counted : 0;
    return (
      today: kept,
      stored: {'date': todayKey, 'base': total - kept, 'today': kept},
    );
  }
  final today = total - base;
  return (
    today: today,
    stored: {'date': todayKey, 'base': base, 'today': today},
  );
}

int stepsGoal(String raw) {
  try {
    final data = jsonDecode(raw);
    if (data is Map && data['goal'] is int) {
      return (data['goal'] as int).clamp(1000, 50000);
    }
  } catch (_) {}
  return 10000;
}

class StepsCard extends StatefulWidget {
  const StepsCard({
    super.key,
    required this.raw,
    required this.design,
    required this.save,
    required this.baseline,
    required this.saveBaseline,
    this.loader,
    this.requester,
  });
  final String raw;
  final String design;
  final Future<void> Function(String)? save;

  /// Baseline record access (kept outside card content so duplicated
  /// cards share one count).
  final Map<String, dynamic>? Function() baseline;
  final Future<void> Function(Map<String, dynamic>) saveBaseline;

  /// Injectable for tests; defaults to the platform channel.
  final Future<(StepsStatus, int?)> Function()? loader;
  final Future<bool> Function()? requester;

  @override
  State<StepsCard> createState() => _StepsCardState();
}

class _StepsCardState extends State<StepsCard> {
  StepsStatus status = StepsStatus.checking;
  int? today;

  Future<(StepsStatus, int?)> _load() async {
    if (widget.loader != null) return widget.loader!();
    try {
      final result =
          await stepsChannel.invokeMapMethod<String, dynamic>('status');
      return switch (result?['status']) {
        'ok' => (StepsStatus.ok, result?['total'] as int?),
        'permission' => (StepsStatus.permission, null),
        _ => (StepsStatus.unavailable, null),
      };
    } catch (_) {
      return (StepsStatus.unavailable, null);
    }
  }

  Future<void> _refresh() async {
    final (next, total) = await _load();
    if (!mounted) return;
    if (next == StepsStatus.ok && total != null) {
      final resolved = resolveSteps(widget.baseline(), total, DateTime.now());
      await widget.saveBaseline(resolved.stored);
      if (mounted) {
        setState(() {
          status = next;
          today = resolved.today;
        });
      }
    } else {
      setState(() => status = next);
    }
  }

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _tap() async {
    if (status == StepsStatus.permission) {
      bool granted;
      if (widget.requester != null) {
        granted = await widget.requester!();
      } else {
        try {
          granted = await stepsChannel.invokeMethod<bool>('request') ?? false;
        } catch (_) {
          granted = false;
        }
      }
      if (granted && mounted) await _refresh();
      return;
    }
    if (status == StepsStatus.ok && widget.save != null) {
      final goal = stepsGoal(widget.raw);
      var value = '$goal';
      final picked = await showDialog<int>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('걸음 목표'),
          content: TextFormField(
            initialValue: value,
            keyboardType: TextInputType.number,
            autofocus: true,
            decoration: const InputDecoration(suffixText: '걸음'),
            onChanged: (text) => value = text,
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx), child: const Text('취소')),
            FilledButton(
              onPressed: () {
                final parsed = int.tryParse(value.trim());
                if (parsed != null && parsed >= 1000 && parsed <= 50000) {
                  Navigator.pop(ctx, parsed);
                }
              },
              child: const Text('저장'),
            ),
          ],
        ),
      );
      if (picked != null && mounted) {
        await widget.save!(jsonEncode({'goal': picked}));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final goal = stepsGoal(widget.raw);
    switch (status) {
      case StepsStatus.checking:
        return const QuietCard(
            label: '걸음수', value: '—', icon: Icons.directions_walk);
      case StepsStatus.permission:
        return QuietCard(
          label: '걸음수',
          value: '권한 필요',
          detail: widget.save == null ? '활동 인식 권한이 필요해요' : '눌러서 활동 인식 허용',
          icon: Icons.directions_walk,
          onTap: widget.save == null ? null : _tap,
        );
      case StepsStatus.unavailable:
        return const QuietCard(
          label: '걸음수',
          value: '센서 없음',
          detail: '이 기기에서는 걸음수를 셀 수 없어요',
          icon: Icons.directions_walk,
        );
      case StepsStatus.ok:
        final count = today ?? 0;
        final fraction = goal == 0 ? 0.0 : count / goal;
        if (widget.design == 'ring') {
          final theme = Theme.of(context);
          return Semantics(
            label: '걸음수 $count, 목표 $goal',
            button: widget.save != null,
            excludeSemantics: true,
            child: InkWell(
              onTap: widget.save == null ? null : _tap,
              child: Center(
                child: AspectRatio(
                  aspectRatio: 1,
                  child: Stack(fit: StackFit.expand, children: [
                    CircularProgressIndicator(
                      value: fraction.clamp(0.0, 1.0).toDouble(),
                      strokeWidth: 5,
                      color: theme.colorScheme.primary,
                      backgroundColor:
                          theme.colorScheme.onSurface.withAlpha(38),
                    ),
                    Center(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Padding(
                          padding: const EdgeInsets.all(18),
                          child:
                              Column(mainAxisSize: MainAxisSize.min, children: [
                            Text('$count',
                                style: TextStyle(
                                  fontFamily: 'DeskLight',
                                  fontWeight: FontWeight.w300,
                                  fontSize: 44,
                                  height: 1.05,
                                  color: theme.colorScheme.onSurface,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures()
                                  ],
                                )),
                            Text('목표 $goal', style: theme.textTheme.bodySmall),
                          ]),
                        ),
                      ),
                    ),
                  ]),
                ),
              ),
            ),
          );
        }
        if (widget.design == 'remain') {
          final left = goal - count;
          return QuietCard(
            label: '남은 걸음',
            value: left <= 0 ? '달성' : '$left',
            detail: '오늘 $count걸음 · 목표 $goal',
            icon: Icons.directions_walk,
            fraction: fraction,
            onTap: widget.save == null ? null : _tap,
          );
        }
        return QuietCard(
          label: '걸음수',
          value: '$count',
          detail: '목표 $goal · ${(fraction * 100).round()}%',
          icon: Icons.directions_walk,
          fraction: fraction,
          onTap: widget.save == null ? null : _tap,
        );
    }
  }
}

// ----------------------------------------------------------- focus stats

/// Completed focus/quick-timer sessions, kept on-device only.
/// Recording is deduplicated by the timer's end timestamp so the same
/// completion shown on two surfaces counts once.
class FocusStats {
  const FocusStats({this.days = const {}, this.lastEnd = 0});

  /// `yyyy-MM-dd` -> {'minutes': int, 'sessions': int}
  final Map<String, Map<String, int>> days;
  final int lastEnd;

  static String dayKey(DateTime date) =>
      '${date.year}-${_two(date.month)}-${_two(date.day)}';

  factory FocusStats.parse(String? raw) {
    try {
      final data = jsonDecode(raw ?? '');
      if (data is! Map) return const FocusStats();
      final rawDays = data['days'];
      final days = <String, Map<String, int>>{};
      if (rawDays is Map) {
        for (final entry in rawDays.entries) {
          final value = entry.value;
          if (entry.key is String && value is Map) {
            days[entry.key as String] = {
              'minutes': value['minutes'] is int ? value['minutes'] as int : 0,
              'sessions':
                  value['sessions'] is int ? value['sessions'] as int : 0,
            };
          }
        }
      }
      return FocusStats(
        days: days,
        lastEnd: data['lastEnd'] is int ? data['lastEnd'] as int : 0,
      );
    } catch (_) {
      return const FocusStats();
    }
  }

  String encode() => jsonEncode({'days': days, 'lastEnd': lastEnd});

  FocusStats record(DateTime when, int minutes, int endMillis) {
    if (minutes <= 0 || endMillis <= 0 || endMillis == lastEnd) return this;
    final key = dayKey(when);
    final next = {
      for (final entry in days.entries) entry.key: {...entry.value},
    };
    final day = next.putIfAbsent(key, () => {'minutes': 0, 'sessions': 0});
    day['minutes'] = (day['minutes'] ?? 0) + minutes;
    day['sessions'] = (day['sessions'] ?? 0) + 1;
    // Keep about two months; older days fall off quietly.
    final cutoff = dayKey(when.subtract(const Duration(days: 62)));
    next.removeWhere((k, _) => k.compareTo(cutoff) < 0);
    return FocusStats(days: next, lastEnd: endMillis);
  }

  ({int minutes, int sessions}) on(DateTime date) {
    final day = days[dayKey(date)];
    return (
      minutes: day?['minutes'] ?? 0,
      sessions: day?['sessions'] ?? 0,
    );
  }

  /// Monday-start week containing [date].
  ({int minutes, int sessions}) weekOf(DateTime date) {
    final monday = DateTime(date.year, date.month, date.day)
        .subtract(Duration(days: date.weekday - 1));
    var minutes = 0, sessions = 0;
    for (var i = 0; i < 7; i++) {
      final day = on(monday.add(Duration(days: i)));
      minutes += day.minutes;
      sessions += day.sessions;
    }
    return (minutes: minutes, sessions: sessions);
  }
}

String minutesDurationText(int minutes) {
  if (minutes < 60) return '$minutes분';
  final rest = minutes % 60;
  return rest == 0 ? '${minutes ~/ 60}시간' : '${minutes ~/ 60}시간 $rest분';
}

class FocusStatsCard extends StatelessWidget {
  const FocusStatsCard({
    super.key,
    required this.stats,
    required this.now,
    required this.design,
  });
  final FocusStats stats;
  final DateTime now;
  final String design;

  @override
  Widget build(BuildContext context) {
    final today = stats.on(now);
    final week = stats.weekOf(now);
    if (today.minutes == 0 && week.minutes == 0) {
      return const QuietCard(
        label: '집중 통계',
        value: '0분',
        detail: '아직 기록 없음 · 타이머를 완료하면 쌓여요',
        icon: Icons.insights_outlined,
      );
    }
    if (design == 'bars') {
      final theme = Theme.of(context);
      final monday = DateTime(now.year, now.month, now.day)
          .subtract(Duration(days: now.weekday - 1));
      final values = [
        for (var i = 0; i < 7; i++)
          stats.on(monday.add(Duration(days: i))).minutes
      ];
      final peak = values.fold(1, math.max);
      const labels = ['월', '화', '수', '목', '금', '토', '일'];
      return Semantics(
        label:
            '이번 주 집중 ${minutesDurationText(week.minutes)}, 오늘 ${minutesDurationText(today.minutes)}',
        excludeSemantics: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                    shape: BoxShape.circle, color: theme.colorScheme.primary),
              ),
              const SizedBox(width: 7),
              Flexible(
                child: Text('이번 주 집중',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium),
              ),
              const SizedBox(width: 8),
              Text(minutesDurationText(week.minutes),
                  style: theme.textTheme.bodySmall),
            ]),
            const SizedBox(height: 10),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (var i = 0; i < 7; i++) ...[
                    if (i > 0) const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          Expanded(
                            child: Align(
                              alignment: Alignment.bottomCenter,
                              child: FractionallySizedBox(
                                heightFactor:
                                    (values[i] / peak).clamp(0.04, 1.0),
                                child: Container(
                                  width: 3,
                                  decoration: BoxDecoration(
                                    color: i == now.weekday - 1
                                        ? theme.colorScheme.primary
                                        : theme.colorScheme.onSurface
                                            .withAlpha(90),
                                    borderRadius: BorderRadius.circular(2),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(labels[i], style: theme.textTheme.labelSmall),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      );
    }
    if (design == 'week') {
      return QuietCard(
        label: '이번 주 집중',
        value: minutesDurationText(week.minutes),
        detail:
            '오늘 ${minutesDurationText(today.minutes)} · ${week.sessions}회 완료',
        icon: Icons.insights_outlined,
        fraction: week.minutes == 0 ? 0 : today.minutes / week.minutes,
      );
    }
    return QuietCard(
      label: '오늘 집중',
      value: minutesDurationText(today.minutes),
      detail:
          '${today.sessions}회 완료 · 이번 주 ${minutesDurationText(week.minutes)}',
      icon: Icons.insights_outlined,
    );
  }
}

// ---------------------------------------------------------------- quote

/// Default lines rotate by day; the user can replace them with their
/// own sentence. Original short lines only, no attributed quotes.
const defaultQuotes = [
  '천천히, 그러나 멈추지 않고.',
  '오늘의 틈이 내일의 여유가 된다.',
  '작은 화면, 조용한 하루.',
  '지금 이 순간에 머물기.',
  '비워둘수록 선명해진다.',
  '하루는 한 번에 한 칸씩.',
  '쉬는 것도 일의 일부다.',
];

String quoteFor(String raw, DateTime now) {
  final own = raw.trim();
  if (own.isNotEmpty) return own;
  final day = DateTime(now.year, now.month, now.day)
      .difference(DateTime(now.year))
      .inDays;
  return defaultQuotes[day % defaultQuotes.length];
}

class QuoteCard extends StatelessWidget {
  const QuoteCard({
    super.key,
    required this.raw,
    required this.now,
    required this.design,
    required this.save,
  });
  final String raw;
  final DateTime now;
  final String design;
  final Future<void> Function(String)? save;

  Future<void> _edit(BuildContext context) async {
    var value = raw;
    final picked = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('한 줄 문장'),
        content: TextFormField(
          initialValue: raw,
          maxLength: 80,
          maxLines: 2,
          autofocus: true,
          decoration: const InputDecoration(hintText: '비워두면 기본 문장이 날짜별로 바뀌어요'),
          onChanged: (text) => value = text,
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('취소')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, value.trim()),
              child: const Text('저장')),
        ],
      ),
    );
    if (picked != null) await save?.call(picked);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final center = design == 'center';
    final text = quoteFor(raw, now);
    return Semantics(
      label: '한 줄 문장, $text',
      button: save != null,
      excludeSemantics: true,
      child: InkWell(
        onTap: save == null ? null : () => _edit(context),
        child: LayoutBuilder(builder: (context, c) {
          final size = text.length <= 14
              ? 40.0
              : text.length <= 26
                  ? 32.0
                  : 25.0;
          final dated = design == 'dated';
          return Column(
            crossAxisAlignment:
                center ? CrossAxisAlignment.center : CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              // Three faces, three silhouettes: 'line' keeps the amber
              // rule, 'center' is a bare centered line under one dot,
              // 'dated' leads with the date as an eyebrow.
              if (center)
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: theme.colorScheme.primary),
                )
              else if (dated)
                Text(
                    '${now.month}월 ${now.day}일 ${'월화수목금토일'[now.weekday - 1]}요일',
                    style: TextStyle(
                        fontSize: 14,
                        letterSpacing: 1.6,
                        fontWeight: FontWeight.w500,
                        color: theme.colorScheme.primary))
              else
                Container(
                  width: 28,
                  height: 2,
                  color: theme.colorScheme.primary,
                ),
              SizedBox(height: center ? 18 : 14),
              Flexible(
                child: Text(
                  text,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  textAlign: center ? TextAlign.center : TextAlign.start,
                  style: TextStyle(
                    fontSize: center ? size + 4 : size,
                    height: 1.35,
                    fontWeight: FontWeight.w300,
                    letterSpacing: -.4,
                    color: theme.colorScheme.onSurface,
                  ),
                ),
              ),
              if (c.maxHeight >= 120 && design == 'line') ...[
                const SizedBox(height: 10),
                Text(raw.trim().isEmpty ? '오늘의 문장' : '내 문장',
                    style: theme.textTheme.bodySmall),
              ],
            ],
          );
        }),
      ),
    );
  }
}

/// Daylight arc: hairline semicircle from sunrise to sunset with the
/// sun as one accent dot; before sunrise / after sunset the dot rests
/// dimmed at the nearer end.
class _SunArcPainter extends CustomPainter {
  _SunArcPainter(this.t, this.daytime, this.ink, this.accent);
  final double t;
  final bool daytime;
  final Color ink, accent;

  @override
  void paint(Canvas canvas, Size size) {
    final radius = math.min(size.width / 2, size.height) - 6;
    if (radius <= 4) return;
    final center = Offset(size.width / 2, size.height - 4);
    final rect = Rect.fromCircle(center: center, radius: radius);
    canvas.drawArc(
      rect,
      math.pi,
      math.pi,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = ink.withAlpha(70),
    );
    // Horizon hairline.
    canvas.drawLine(
      Offset(center.dx - radius, center.dy),
      Offset(center.dx + radius, center.dy),
      Paint()
        ..strokeWidth = 1
        ..color = ink.withAlpha(50),
    );
    final angle = math.pi + math.pi * t;
    final dot = Offset(
      center.dx + radius * math.cos(angle),
      center.dy + radius * math.sin(angle),
    );
    canvas.drawCircle(
      dot,
      5,
      Paint()..color = accent.withAlpha(daytime ? 235 : 90),
    );
  }

  @override
  bool shouldRepaint(_SunArcPainter old) =>
      old.t != t ||
      old.daytime != daytime ||
      old.ink != ink ||
      old.accent != accent;
}
