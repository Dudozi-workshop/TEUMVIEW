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

class WorldClock extends StatelessWidget {
  const WorldClock({
    super.key,
    required this.raw,
    required this.now,
    required this.save,
    required this.editing,
  });
  final String raw;
  final DateTime now;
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
      child: Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(clockCities[id]!),
              Text(
                '${two(time.hour)}:${two(time.minute)}',
                style: Theme.of(context).textTheme.headlineLarge,
              ),
              Text('${time.month}월 ${time.day}일 · ${time.timeZoneName}'),
            ],
          ),
        ),
      ),
    );
  }
}
