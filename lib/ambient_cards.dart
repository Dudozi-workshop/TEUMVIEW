import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'new_cards.dart';

/// Cards added 2026-12-13 (second batch): moon phase, air quality,
/// event countdown, breathing, and ambient sound. Same face rules:
/// pure black, spacing and hairlines only, thin numerals, one point
/// color, honest empty states instead of invented values.

String _two(int n) => n.toString().padLeft(2, '0');

// ------------------------------------------------------------------ moon

/// Moon phase from the synodic month, computed on-device.
/// [ageDays] 0 = new moon, ~14.77 = full moon.
({double ageDays, double illumination, String name}) moonPhase(DateTime now) {
  const synodic = 29.53058867;
  // Known new moon: 2000-01-06 18:14 UTC.
  final known = DateTime.utc(2000, 1, 6, 18, 14);
  final days = now.toUtc().difference(known).inMinutes / 1440.0;
  final age = days % synodic;
  final illumination = (1 - math.cos(2 * math.pi * age / synodic)) / 2;
  const names = [
    '삭',
    '초승달',
    '상현달',
    '차오르는 달',
    '보름달',
    '기우는 달',
    '하현달',
    '그믐달',
  ];
  final index = ((age / synodic * 8) + 0.5).floor() % 8;
  return (ageDays: age, illumination: illumination, name: names[index]);
}

/// Days until the next full moon (0 when tonight is full).
int daysToFullMoon(DateTime now) {
  const synodic = 29.53058867;
  final age = moonPhase(now).ageDays;
  final until = (synodic / 2 - age) % synodic;
  return until.round();
}

class _MoonPainter extends CustomPainter {
  _MoonPainter(this.ageFraction, this.ink, this.accent);
  final double ageFraction; // 0 new, 0.5 full
  final Color ink, accent;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = math.min(size.width, size.height) / 2 - 2;
    final circle = Rect.fromCircle(center: center, radius: radius);
    // Faint full outline so a new moon still reads as a moon.
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = ink.withAlpha(70),
    );
    // Lit part: semicircle on the lit side plus a terminator ellipse
    // whose width follows the phase (northern-hemisphere view).
    final waxing = ageFraction <= 0.5;
    final phase = waxing ? ageFraction * 2 : (ageFraction - 0.5) * 2;
    final terminator = math.cos(phase * math.pi).abs() * radius;
    final lit = Path();
    if (waxing) {
      lit.addArc(circle, -math.pi / 2, math.pi);
      lit.arcTo(
        Rect.fromCenter(
            center: center, width: terminator * 2, height: radius * 2),
        math.pi / 2,
        phase <= 0.5 ? -math.pi : math.pi,
        false,
      );
    } else {
      lit.addArc(circle, math.pi / 2, math.pi);
      lit.arcTo(
        Rect.fromCenter(
            center: center, width: terminator * 2, height: radius * 2),
        -math.pi / 2,
        phase <= 0.5 ? math.pi : -math.pi,
        false,
      );
    }
    lit.close();
    // Restrained amber: the lit moon should not out-shout the name.
    canvas.drawPath(lit, Paint()..color = accent.withAlpha(160));
  }

  @override
  bool shouldRepaint(_MoonPainter old) =>
      old.ageFraction != ageFraction || old.ink != ink || old.accent != accent;
}

class MoonCard extends StatelessWidget {
  const MoonCard({super.key, required this.now, required this.design});
  final DateTime now;
  final String design;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final moon = moonPhase(now);
    final percent = (moon.illumination * 100).round();
    final toFull = daysToFullMoon(now);
    final detail =
        toFull == 0 ? '오늘 보름달 · 밝기 $percent%' : '보름달까지 $toFull일 · 밝기 $percent%';
    if (design == 'week') {
      return Semantics(
        label: '달 위상, ${moon.name}, $detail',
        excludeSemantics: true,
        child: LayoutBuilder(builder: (context, c) {
          final compact = c.maxHeight < 92;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (!compact) ...[
                Row(mainAxisSize: MainAxisSize.min, children: [
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: theme.colorScheme.primary),
                  ),
                  const SizedBox(width: 7),
                  Flexible(
                    child: Text('달 위상 · ${moon.name}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelMedium),
                  ),
                ]),
                const SizedBox(height: 12),
              ],
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  for (var i = 0; i < 7; i++)
                    Column(mainAxisSize: MainAxisSize.min, children: [
                      CustomPaint(
                        size: Size.square((c.maxWidth / 7 - 6)
                            .clamp(14.0, i == 0 ? 34.0 : 26.0)),
                        painter: _MoonPainter(
                          moonPhase(now.add(Duration(days: i))).ageDays /
                              29.53058867,
                          theme.colorScheme.onSurface,
                          i == 0
                              ? theme.colorScheme.primary
                              : theme.colorScheme.onSurface.withAlpha(150),
                        ),
                      ),
                      const SizedBox(height: 5),
                      Text(i == 0 ? '오늘' : '+$i',
                          style: theme.textTheme.labelSmall),
                    ]),
                ],
              ),
              if (!compact) ...[
                const SizedBox(height: 10),
                Text(detail,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall),
              ],
            ],
          );
        }),
      );
    }
    if (design == 'age') {
      return QuietCard(
        label: '달 위상',
        value: '${moon.ageDays.toStringAsFixed(1)}일',
        detail: '${moon.name} · $detail',
        icon: Icons.nightlight_outlined,
        fraction: moon.illumination,
      );
    }
    return Semantics(
      label: '달 위상, ${moon.name}, $detail',
      excludeSemantics: true,
      child: LayoutBuilder(builder: (context, c) {
        final side =
            math.min(math.min(c.maxHeight * 0.6, c.maxWidth * 0.34), 104.0);
        return Row(children: [
          CustomPaint(
            size: Size.square(side),
            painter: _MoonPainter(
              moon.ageDays / 29.53058867,
              theme.colorScheme.onSurface,
              theme.colorScheme.primary,
            ),
          ),
          const SizedBox(width: 22),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (c.maxHeight >= 110)
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: theme.colorScheme.primary),
                    ),
                    const SizedBox(width: 7),
                    Flexible(
                      child: Text('달 위상',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelMedium),
                    ),
                  ]),
                const SizedBox(height: 6),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(moon.name,
                      maxLines: 1,
                      style: TextStyle(
                        fontWeight: FontWeight.w300,
                        fontSize: 48,
                        height: 1.05,
                        letterSpacing: -0.8,
                        color: theme.colorScheme.onSurface,
                      )),
                ),
                if (c.maxHeight >= 110) ...[
                  const SizedBox(height: 8),
                  Text(detail,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall),
                ],
              ],
            ),
          ),
        ]);
      }),
    );
  }
}

// ----------------------------------------------------------- air quality

class AirReading {
  const AirReading({this.pm25, this.pm10, required this.fetchedAt});
  final double? pm25, pm10;
  final DateTime fetchedAt;

  /// Korean PM2.5 grade (환경부): 좋음/보통/나쁨/매우 나쁨.
  String get grade {
    final value = pm25 ?? (pm10 == null ? null : pm10! / 2);
    if (value == null) return '정보 없음';
    if (value <= 15) return '좋음';
    if (value <= 35) return '보통';
    if (value <= 75) return '나쁨';
    return '매우 나쁨';
  }
}

AirReading? parseAirQuality(Map data, DateTime fetched) {
  final current = data['current'];
  if (current is! Map) return null;
  double? read(Object? value) =>
      value is num && value.isFinite && value >= 0 ? value.toDouble() : null;
  final pm25 = read(current['pm2_5']);
  final pm10 = read(current['pm10']);
  if (pm25 == null && pm10 == null) return null;
  return AirReading(pm25: pm25, pm10: pm10, fetchedAt: fetched);
}

/// Open-Meteo air quality (no key). Coordinates are rounded to three
/// decimals like the weather card, and the response is cached for an
/// hour on-device. Throws on any failure; the card shows an honest
/// empty state rather than a made-up number.
Future<AirReading> fetchAirQuality(double lat, double lon) async {
  if (!lat.isFinite || !lon.isFinite || lat.abs() > 90 || lon.abs() > 180) {
    throw ArgumentError('Invalid coordinates');
  }
  final uri = Uri.https('air-quality-api.open-meteo.com', '/v1/air-quality', {
    'latitude': lat.toStringAsFixed(3),
    'longitude': lon.toStringAsFixed(3),
    'current': 'pm10,pm2_5',
  });
  final prefs = await SharedPreferences.getInstance();
  final key = 'air_cache_${uri.query}';
  final now = DateTime.now();
  try {
    final cached = jsonDecode(prefs.getString(key) ?? '{}');
    if (cached is Map) {
      final fetched = DateTime.tryParse('${cached['fetched']}');
      final data = cached['data'];
      if (fetched != null &&
          now.difference(fetched) < const Duration(hours: 1) &&
          data is Map) {
        final reading = parseAirQuality(data, fetched);
        if (reading != null) return reading;
      }
    }
  } catch (_) {}
  final client = HttpClient()
    ..userAgent = 'Teumview/1.0 dudoziworkshop@gmail.com'
    ..connectionTimeout = const Duration(seconds: 10);
  try {
    final request =
        await client.getUrl(uri).timeout(const Duration(seconds: 15));
    final response = await request.close().timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) {
      await response.drain<void>();
      throw HttpException('Air quality HTTP ${response.statusCode}');
    }
    final data = jsonDecode(
      await response
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 15)),
    ) as Map;
    final reading = parseAirQuality(data, now);
    if (reading == null) throw const FormatException('No air quality data');
    await prefs.setString(
        key, jsonEncode({'fetched': now.toIso8601String(), 'data': data}));
    return reading;
  } finally {
    client.close(force: true);
  }
}

class AirCard extends StatefulWidget {
  const AirCard({
    super.key,
    required this.coordinates,
    required this.design,
    required this.onSetLocation,
    this.loader,
  });

  /// Own coordinates, or a weather card's reused ones; null = unset.
  final String? coordinates;
  final String design;
  final VoidCallback? onSetLocation;

  /// Injectable for tests; defaults to [fetchAirQuality].
  final Future<AirReading> Function(double lat, double lon)? loader;

  @override
  State<AirCard> createState() => _AirCardState();
}

class _AirCardState extends State<AirCard> {
  AirReading? reading;
  bool busy = false;
  bool failed = false;

  (double, double)? get _coords =>
      widget.coordinates == null ? null : parseCoordinates(widget.coordinates!);

  Future<void> _refresh() async {
    final coords = _coords;
    if (coords == null || busy) return;
    setState(() => busy = true);
    try {
      final loader = widget.loader ?? fetchAirQuality;
      final result = await loader(coords.$1, coords.$2);
      if (mounted) {
        setState(() {
          reading = result;
          failed = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => failed = true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void didUpdateWidget(AirCard old) {
    super.didUpdateWidget(old);
    if (old.coordinates != widget.coordinates) {
      reading = null;
      failed = false;
      _refresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_coords == null) {
      return QuietCard(
        label: '미세먼지',
        value: '위치 없음',
        detail: widget.onSetLocation == null ? null : '눌러서 위치 설정 · 날씨 위치 재사용',
        icon: Icons.air,
        onTap: widget.onSetLocation,
      );
    }
    final current = reading;
    if (current == null) {
      return QuietCard(
        label: '미세먼지',
        value: failed ? '정보 없음' : '확인 중',
        detail: failed ? '불러오지 못했어요 · 눌러서 다시 시도' : 'Open-Meteo',
        icon: Icons.air,
        onTap: failed ? _refresh : null,
      );
    }
    String amount(double? value) => value == null ? '—' : '${value.round()}㎍/㎥';
    final values = '초미세 ${amount(current.pm25)} · 미세 ${amount(current.pm10)}';
    final stamp =
        '${_two(current.fetchedAt.hour)}:${_two(current.fetchedAt.minute)} 기준 · Open-Meteo';
    if (widget.design == 'bar') {
      final theme = Theme.of(context);
      final value =
          current.pm25 ?? (current.pm10 == null ? 0 : current.pm10! / 2);
      // Scale 0..100 with Korean grade breaks at 15/35/75.
      final t = (value / 100).clamp(0.0, 1.0).toDouble();
      return Semantics(
        label: '미세먼지 ${current.grade}, $values',
        button: true,
        excludeSemantics: true,
        child: InkWell(
          onTap: _refresh,
          child: LayoutBuilder(builder: (context, c) {
            final compact = c.maxHeight < 92;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (!compact)
                  Row(children: [
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: theme.colorScheme.primary),
                    ),
                    const SizedBox(width: 7),
                    Flexible(
                      child: Text('미세먼지',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelMedium),
                    ),
                  ]),
                const SizedBox(height: 6),
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(current.grade,
                        maxLines: 1,
                        style: TextStyle(
                          fontWeight: FontWeight.w300,
                          fontSize: 56,
                          height: 1.05,
                          color: theme.colorScheme.onSurface,
                        )),
                  ),
                ),
                const SizedBox(height: 14),
                LayoutBuilder(builder: (context, bar) {
                  return Stack(clipBehavior: Clip.none, children: [
                    Container(
                      height: 2,
                      color: theme.colorScheme.onSurface.withAlpha(50),
                    ),
                    for (final mark in [0.15, 0.35, 0.75])
                      Positioned(
                        left: bar.maxWidth * mark,
                        top: -3,
                        child: Container(
                          width: 1,
                          height: 8,
                          color: theme.colorScheme.onSurface.withAlpha(110),
                        ),
                      ),
                    Positioned(
                      left: (bar.maxWidth * t).clamp(0, bar.maxWidth - 8),
                      top: -4,
                      child: Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: theme.colorScheme.primary,
                        ),
                      ),
                    ),
                  ]);
                }),
                if (!compact) ...[
                  const SizedBox(height: 12),
                  Text('$values\n$stamp',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall),
                ],
              ],
            );
          }),
        ),
      );
    }
    if (widget.design == 'values') {
      return QuietCard(
        label: '미세먼지 · ${current.grade}',
        value: current.pm25 == null ? '—' : '${current.pm25!.round()}',
        detail: '$values\n$stamp',
        icon: Icons.air,
        onTap: _refresh,
      );
    }
    return QuietCard(
      label: '미세먼지',
      value: current.grade,
      detail: '$values\n$stamp${failed ? ' · 갱신 실패' : ''}',
      icon: Icons.air,
      onTap: _refresh,
    );
  }
}

// ------------------------------------------------------------- countdown

/// Event countdown: a named date, optionally repeating yearly.
/// Extends the plain D-day card with a title and recurrence.
class CountdownSetting {
  const CountdownSetting(this.title, this.date, {this.yearly = false});
  final String title;
  final DateTime date;
  final bool yearly;

  static CountdownSetting? parse(String raw) {
    try {
      final data = jsonDecode(raw);
      if (data is! Map) return null;
      final date = DateTime.tryParse('${data['date']}');
      if (date == null) return null;
      final title = data['title'];
      return CountdownSetting(
        title is String && title.trim().isNotEmpty ? title.trim() : '행사',
        DateTime(date.year, date.month, date.day),
        yearly: data['yearly'] == true,
      );
    } catch (_) {
      return null;
    }
  }

  String encode() => jsonEncode({
        'title': title,
        'date': date.toIso8601String(),
        if (yearly) 'yearly': true,
      });

  /// The occurrence that counts from [now]: yearly events roll to
  /// next year once passed (Feb 29 clamps to Feb 28).
  DateTime occurrence(DateTime now) {
    final today = DateTime(now.year, now.month, now.day);
    if (!yearly) return date;
    DateTime inYear(int year) {
      final lastDay = DateTime(year, date.month + 1, 0).day;
      return DateTime(year, date.month, math.min(date.day, lastDay));
    }

    final thisYear = inYear(now.year);
    return thisYear.isBefore(today) ? inYear(now.year + 1) : thisYear;
  }

  int daysFrom(DateTime now) {
    final today = DateTime.utc(now.year, now.month, now.day);
    final target = occurrence(now);
    return DateTime.utc(target.year, target.month, target.day)
        .difference(today)
        .inDays;
  }
}

String countdownText(int days) => days == 0
    ? 'D-Day'
    : days > 0
        ? 'D-$days'
        : 'D+${-days}';

/// Winter seasonal expressions (2026-12-20): fixed calendar counts
/// that need no user setting. Thin numerals, one accent dot (via
/// [QuietCard]), no icon or card background of their own.
DateTime christmasFrom(DateTime now) {
  final today = DateTime(now.year, now.month, now.day);
  final thisYear = DateTime(now.year, 12, 25);
  return thisYear.isBefore(today) ? DateTime(now.year + 1, 12, 25) : thisYear;
}

/// Days until Dec 31 of [now]'s year (Dec 20 -> 11, Dec 31 -> 0).
int yearEndDays(DateTime now) => DateTime.utc(now.year, 12, 31)
    .difference(DateTime.utc(now.year, now.month, now.day))
    .inDays;

String _weekdayKo(DateTime date) =>
    const ['월요일', '화요일', '수요일', '목요일', '금요일', '토요일', '일요일'][
        date.weekday - 1];

class CountdownCard extends StatelessWidget {
  const CountdownCard({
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
    final current = CountdownSetting.parse(raw);
    var title = current?.title ?? '';
    var yearly = current?.yearly ?? false;
    final picked = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          title: const Text('행사 카운트다운'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextFormField(
              initialValue: title,
              maxLength: 24,
              autofocus: true,
              decoration: const InputDecoration(hintText: '행사 이름'),
              onChanged: (text) => title = text,
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('매년 반복'),
              value: yearly,
              onChanged: (value) => update(() => yearly = value),
            ),
          ]),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx), child: const Text('취소')),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('날짜 선택')),
          ],
        ),
      ),
    );
    if (picked != true || !context.mounted) return;
    final date = await showDatePicker(
      context: context,
      initialDate: current?.occurrence(now) ?? now,
      firstDate: DateTime(1900),
      lastDate: DateTime(2100),
    );
    if (date != null) {
      await save?.call(CountdownSetting(
        title.trim().isEmpty ? '행사' : title.trim(),
        date,
        yearly: yearly,
      ).encode());
    }
  }

  @override
  Widget build(BuildContext context) {
    // Seasonal faces ignore the saved event: the date is the calendar.
    if (design == 'christmas') {
      final target = christmasFrom(now);
      final days = DateTime.utc(target.year, 12, 25)
          .difference(DateTime.utc(now.year, now.month, now.day))
          .inDays;
      return QuietCard(
        label: '크리스마스',
        value: countdownText(days),
        detail: '12월 25일 ${_weekdayKo(target)}',
      );
    }
    if (design == 'yearEnd') {
      final days = yearEndDays(now);
      return QuietCard(
        label: '연말',
        value: '$days',
        detail: days == 0
            ? '${now.year}년의 마지막 날'
            : '${now.year}년이 끝나기까지 $days일',
      );
    }
    final setting = CountdownSetting.parse(raw);
    if (setting == null) {
      return QuietCard(
        label: '행사 카운트다운',
        value: '미설정',
        detail: save == null ? null : '눌러서 행사와 날짜 설정',
        icon: Icons.celebration_outlined,
        onTap: save == null ? null : () => _edit(context),
      );
    }
    final days = setting.daysFrom(now);
    final target = setting.occurrence(now);
    final dateText =
        '${target.year}년 ${target.month}월 ${target.day}일${setting.yearly ? ' · 매년' : ''}';
    if (design == 'weeks') {
      final weeks = days <= 0 ? 0 : (days + 6) ~/ 7;
      return QuietCard(
        label: setting.title,
        value: days == 0
            ? '오늘'
            : days < 0
                ? countdownText(days)
                : '$weeks주 뒤',
        detail: '${countdownText(days)} · $dateText',
        icon: Icons.celebration_outlined,
        onTap: save == null ? null : () => _edit(context),
      );
    }
    if (design == 'date') {
      return QuietCard(
        label: setting.title,
        value: '${target.month}월 ${target.day}일',
        detail: '${countdownText(days)} · $dateText',
        icon: Icons.celebration_outlined,
        onTap: save == null ? null : () => _edit(context),
      );
    }
    return QuietCard(
      label: setting.title,
      value: countdownText(days),
      detail: days < 0 ? '$dateText · 지났어요' : dateText,
      icon: Icons.celebration_outlined,
      onTap: save == null ? null : () => _edit(context),
    );
  }
}

// ------------------------------------------------------------- breathing

/// 4-4-4 breathing: inhale 4s, hold 4s, exhale 4s. Tap to start or
/// pause. Quiet circle only; no sound, no counts shouting.
class BreathingCard extends StatefulWidget {
  const BreathingCard({super.key, required this.design, this.active = true});
  final String design;

  /// False while editing / on the standby surface: stays still.
  final bool active;

  @override
  State<BreathingCard> createState() => _BreathingCardState();
}

class _BreathingCardState extends State<BreathingCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController controller = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 12),
  );
  bool running = false;

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  void _toggle() {
    if (!widget.active) return;
    setState(() => running = !running);
    if (running) {
      controller.repeat();
    } else {
      controller.stop();
    }
  }

  /// Phase label and circle scale (0..1) for cycle position [t].
  static (String, double, int) phaseAt(double t) {
    final seconds = t * 12;
    if (seconds < 4) {
      return (
        '들이쉬기',
        Curves.easeInOut.transform(seconds / 4),
        4 - seconds.floor()
      );
    }
    if (seconds < 8) return ('멈추기', 1, 8 - seconds.floor());
    return (
      '내쉬기',
      1 - Curves.easeInOut.transform((seconds - 8) / 4),
      12 - seconds.floor()
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return Semantics(
      label: running ? '호흡 중, 눌러서 멈추기' : '호흡, 눌러서 시작',
      button: widget.active,
      excludeSemantics: true,
      child: InkWell(
        onTap: widget.active ? _toggle : null,
        child: AnimatedBuilder(
          animation: controller,
          builder: (context, _) {
            final (label, scale, remain) =
                running ? phaseAt(controller.value) : ('호흡', 0.0, 4);
            final shown = reduceMotion && running ? 0.5 : scale;
            return LayoutBuilder(builder: (context, c) {
              final box = math.min(150.0,
                  math.min(c.maxWidth, math.max(40.0, c.maxHeight - 34)));
              final size = box * (0.5 + 0.44 * shown);
              if (widget.design == 'bar') {
                return Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: math.min(c.maxWidth, 320.0),
                        height: 26,
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: FractionallySizedBox(
                            widthFactor: 0.35 + 0.65 * shown,
                            child: Container(
                              height: 6,
                              decoration: BoxDecoration(
                                color: theme.colorScheme.primary
                                    .withAlpha(running ? 220 : 120),
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        running ? '$label · $remain' : '눌러서 호흡 시작',
                        style: TextStyle(
                            fontSize: c.maxHeight < 110 ? 15 : 21,
                            fontWeight: FontWeight.w300),
                      ),
                    ],
                  ),
                );
              }
              return Center(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  SizedBox(
                    width: box,
                    height: box,
                    child: Center(
                      child: Container(
                        width: size,
                        height: size,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                              color: theme.colorScheme.primary
                                  .withAlpha(running ? 200 : 110),
                              width: 1.5),
                          color: theme.colorScheme.primary
                              .withAlpha(10 + (26 * shown).round()),
                        ),
                        child: widget.design == 'count'
                            ? Center(
                                child: Text(running ? '$remain' : '4·4·4',
                                    style: TextStyle(
                                      fontFamily: 'DeskLight',
                                      fontWeight: FontWeight.w300,
                                      fontSize: 30,
                                      color: theme.colorScheme.onSurface,
                                    )))
                            : null,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    running ? label : '눌러서 호흡 시작',
                    style: theme.textTheme.labelMedium,
                  ),
                ]),
              );
            });
          },
        ),
      ),
    );
  }
}

// --------------------------------------------------------- ambient sound

const ambientChannel = MethodChannel('com.dudozi.teumview/ambient');

/// Ambient sound generated on-device (filtered noise: rain, ocean,
/// wind). No files, no network. Tap to play or stop; the design
/// option picks the sound. Playback stops when the card leaves the
/// screen so a swapped-away card never keeps sounding.
class AmbientSoundCard extends StatefulWidget {
  const AmbientSoundCard({
    super.key,
    required this.design,
    this.active = true,
    this.player,
  });
  final String design;
  final bool active;

  /// Injectable for tests: (mode) -> playing state after the call.
  final Future<bool> Function(String? mode)? player;

  @override
  State<AmbientSoundCard> createState() => _AmbientSoundCardState();
}

class _AmbientSoundCardState extends State<AmbientSoundCard> {
  bool playing = false;
  bool unavailable = false;

  String get mode => switch (widget.design) {
        'ocean' => 'ocean',
        'wind' => 'wind',
        _ => 'rain',
      };

  String get modeLabel => switch (mode) {
        'ocean' => '파도',
        'wind' => '바람',
        _ => '빗소리',
      };

  Future<bool> _call(String? next) async {
    if (widget.player != null) return widget.player!(next);
    try {
      if (next == null) {
        await ambientChannel.invokeMethod<void>('stop');
        return false;
      }
      return await ambientChannel.invokeMethod<bool>('start', {'mode': next}) ??
          false;
    } on MissingPluginException {
      rethrow;
    } catch (_) {
      return false;
    }
  }

  Future<void> _toggle() async {
    if (!widget.active) return;
    try {
      final next = await _call(playing ? null : mode);
      if (mounted) {
        setState(() {
          playing = next;
          unavailable = false;
        });
      }
    } on MissingPluginException {
      if (mounted) setState(() => unavailable = true);
    }
  }

  @override
  void didUpdateWidget(AmbientSoundCard old) {
    super.didUpdateWidget(old);
    if (playing && (old.design != widget.design || !widget.active)) {
      // Design changed or surface went inactive: restart/stop quietly.
      final restart = widget.active;
      _call(restart ? mode : null).then((next) {
        if (mounted) setState(() => playing = next);
      }).catchError((_) {});
    }
  }

  @override
  void dispose() {
    if (playing) {
      _call(null).catchError((_) => false);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (unavailable) {
      return const QuietCard(
        label: '잔잔한 소리',
        value: '재생 불가',
        detail: '이 기기에서는 소리를 만들 수 없어요',
        icon: Icons.graphic_eq,
      );
    }
    return QuietCard(
      label: '잔잔한 소리',
      value: modeLabel,
      detail: playing ? '재생 중 · 눌러서 멈추기' : '눌러서 재생 · 기기에서 생성',
      icon: playing ? Icons.pause_circle_outline : Icons.play_circle_outline,
      onTap: widget.active ? _toggle : null,
    );
  }
}
