import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:timezone/data/latest.dart' as database;
import 'package:timezone/timezone.dart' as tz;

const clockCities = {
  'Asia/Seoul': '서울',
  'Asia/Tokyo': '도쿄',
  'Asia/Shanghai': '상하이',
  'Asia/Hong_Kong': '홍콩',
  'Asia/Singapore': '싱가포르',
  'Asia/Bangkok': '방콕',
  'Asia/Kolkata': '뉴델리',
  'Asia/Dubai': '두바이',
  'Europe/London': '런던',
  'Europe/Paris': '파리',
  'Europe/Berlin': '베를린',
  'America/New_York': '뉴욕',
  'America/Chicago': '시카고',
  'America/Los_Angeles': '로스앤젤레스',
  'Pacific/Honolulu': '호놀룰루',
  'Australia/Sydney': '시드니',
};
final _zones = () {
  database.initializeTimeZones();
  return {for (final id in clockCities.keys) id: tz.getLocation(id)};
}();
DateTime cityTime(String id, DateTime now) =>
    tz.TZDateTime.from(now, _zones[id] ?? _zones['Asia/Seoul']!);

/// One-line offset against Seoul, e.g. "서울보다 +7시간" or
/// "서울보다 −3시간 30분". [diff] is the city's UTC offset minus
/// Seoul's, so daylight saving is already reflected by the caller.
String seoulDiffText(Duration diff) {
  if (diff == Duration.zero) return '서울과 같은 시간';
  final sign = diff.isNegative ? '−' : '+';
  final total = diff.abs().inMinutes;
  final hours = total ~/ 60, minutes = total % 60;
  final parts = [
    if (hours > 0) '$hours시간',
    if (minutes > 0) '$minutes분',
  ].join(' ');
  return '서울보다 $sign$parts';
}

class WorldClock extends StatelessWidget {
  const WorldClock({
    super.key,
    required this.raw,
    required this.now,
    this.design = 'city',
    required this.save,
    required this.editing,
  });
  final String raw;
  final DateTime now;
  final String design;
  final bool editing;
  final Future<void> Function(String) save;
  @override
  Widget build(BuildContext context) {
    final id = clockCities.containsKey(raw) ? raw : 'Asia/Seoul';
    final time = cityTime(id, now);
    String two(int value) => value.toString().padLeft(2, '0');
    return InkWell(
      onTap: editing
          ? null
          : () async {
              final city = await showModalBottomSheet<String>(
                context: context,
                builder: (ctx) => SafeArea(
                  child: ListView(
                    children: [
                      const ListTile(title: Text('도시 선택')),
                      for (final e in clockCities.entries)
                        ListTile(
                          title: Text(e.value),
                          selected: e.key == id,
                          onTap: () => Navigator.pop(ctx, e.key),
                        ),
                    ],
                  ),
                ),
              );
              if (context.mounted && city != null) await save(city);
            },
      child: LayoutBuilder(
        builder: (context, space) {
          final theme = Theme.of(context);
          final compact = space.maxWidth < 170 || space.maxHeight < 110;
          final digit = TextStyle(
            fontFamily: 'DeskLight',
            fontWeight: FontWeight.w300,
            fontSize: 64,
            height: 1.05,
            color: theme.colorScheme.onSurface,
            fontFeatures: const [FontFeature.tabularFigures()],
          );
          final muted = theme.textTheme.bodySmall
              ?.copyWith(color: theme.colorScheme.onSurfaceVariant);
          Widget header() => Row(mainAxisSize: MainAxisSize.min, children: [
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: theme.colorScheme.primary),
                ),
                const SizedBox(width: 7),
                const Icon(Icons.public, size: 15),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(clockCities[id] ?? id,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelLarge?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant)),
                ),
              ]);
          Widget digits() => FittedBox(
                fit: BoxFit.scaleDown,
                child: Text.rich(
                  TextSpan(children: [
                    TextSpan(text: two(time.hour), style: digit),
                    TextSpan(
                        text: ':',
                        style:
                            digit.copyWith(color: theme.colorScheme.primary)),
                    TextSpan(text: two(time.minute), style: digit),
                  ]),
                  maxLines: 1,
                ),
              );
          if (design == 'arc') {
            // Day/night sense first: one dot on a hairline semicircle,
            // 0시 at the left end, 12시 at the top, digits kept small.
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                header(),
                Expanded(
                  child: Center(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Text('12시', style: muted),
                        const SizedBox(height: 2),
                        Semantics(
                          label:
                              '${clockCities[id]} ${two(time.hour)}:${two(time.minute)}',
                          excludeSemantics: true,
                          child: CustomPaint(
                            size: const Size(260, 132),
                            painter: _DayArc(
                              (time.hour + time.minute / 60) / 24,
                              theme.colorScheme.onSurface,
                              theme.colorScheme.primary,
                            ),
                          ),
                        ),
                        SizedBox(
                          width: 260,
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text('0시', style: muted),
                              Text(
                                  '${two(time.hour)}:${two(time.minute)} · ${time.month}월 ${time.day}일',
                                  style: muted),
                              Text('24시', style: muted),
                            ],
                          ),
                        ),
                      ]),
                    ),
                  ),
                ),
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              header(),
              Expanded(child: Center(child: digits())),
              if (!compact)
                Text(
                    design == 'seoul'
                        ? seoulDiffText(time.timeZoneOffset -
                            cityTime('Asia/Seoul', now).timeZoneOffset)
                        : '${time.month}월 ${time.day}일 · ${time.timeZoneName}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: muted),
            ],
          );
        },
      ),
    );
  }
}

/// Hairline semicircle for one day: left end is midnight, the top is
/// noon, the right end is the next midnight. The accent dot is now;
/// small ticks mark 6시 and 18시 without labels.
class _DayArc extends CustomPainter {
  const _DayArc(this.fraction, this.ink, this.accent);
  final double fraction;
  final Color ink, accent;
  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height - 6);
    final radius = math.min(size.width / 2 - 8, size.height - 14);
    Offset at(double f, double r) {
      final angle = math.pi * (1 - f);
      return center + Offset(math.cos(angle) * r, -math.sin(angle) * r);
    }

    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      math.pi,
      math.pi,
      false,
      Paint()
        ..color = ink.withValues(alpha: .35)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );
    final tick = Paint()
      ..color = ink.withValues(alpha: .45)
      ..strokeWidth = 1.2
      ..strokeCap = StrokeCap.round;
    for (final f in [0.0, .25, .5, .75, 1.0]) {
      canvas.drawLine(at(f, radius - 6), at(f, radius + 2), tick);
    }
    // Baseline hairline closes the arc without a card background.
    canvas.drawLine(
      Offset(center.dx - radius, center.dy),
      Offset(center.dx + radius, center.dy),
      Paint()
        ..color = ink.withValues(alpha: .14)
        ..strokeWidth = 1,
    );
    canvas.drawCircle(at(fraction.clamp(0.0, 1.0), radius), 6,
        Paint()..color = accent);
  }

  @override
  bool shouldRepaint(_DayArc old) =>
      old.fraction != fraction || old.ink != ink || old.accent != accent;
}
