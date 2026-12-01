import 'dart:convert';
import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

class ForecastDay {
  ForecastDay(this.date, this.low, this.high, this.code);
  final DateTime date;
  final double low, high;
  final int code;
}

class WeatherReading {
  const WeatherReading(
    this.temperature,
    this.code,
    this.fetchedAt, {
    this.low,
    this.high,
    this.days = const [],
  });
  final double? low, high;
  final double temperature;
  final int code;
  final DateTime fetchedAt;
  final List<ForecastDay> days;
  String get description => describeWeather(code);
}

String describeWeather(int code) => switch (code) {
  0 => '맑음',
  2 => '구름 조금',
  3 => '흐림',
  45 => '안개',
  61 => '비',
  71 => '눈',
  68 => '진눈깨비',
  95 => '뇌우',
  _ => '상태 미제공',
};

int _symbolCode(dynamic symbol) {
  final s = symbol is String ? symbol : '';
  if (s.contains('thunder')) return 95;
  if (s.contains('sleet')) return 68;
  if (s.contains('snow')) return 71;
  if (s.contains('rain')) return 61;
  if (s.contains('fog')) return 45;
  if (s.startsWith('clearsky')) return 0;
  if (s.startsWith('partlycloudy') || s.startsWith('fair')) return 2;
  if (s.startsWith('cloudy')) return 3;
  return -1;
}

// Forecast dates follow the phone's timezone, including daylight-saving boundaries.
WeatherReading parseForecast(Map data, DateTime now, DateTime fetched) {
  final today = DateTime(now.year, now.month, now.day);
  final end = DateTime(now.year, now.month, now.day + 7);
  final days = <DateTime, ForecastDay>{};
  final noonDistances = <DateTime, int>{};
  double? temperature;
  int code = -1;
  Duration? closest;
  for (final item in data['properties']['timeseries'] as List) {
    final time = DateTime.parse(item['time']).toLocal();
    final values = item['data'];
    final temp = values['instant']?['details']?['air_temperature'];
    if (temp is! num) continue;
    final reading = temp.toDouble();
    final condition = _symbolCode(
      (values['next_1_hours'] ??
          values['next_6_hours'] ??
          values['next_12_hours'])?['summary']?['symbol_code'],
    );
    final distance = time.difference(now).abs();
    if (closest == null || distance < closest) {
      temperature = reading;
      code = condition;
      closest = distance;
    }
    if (time.isBefore(today) || !time.isBefore(end)) continue;
    final day = DateTime(time.year, time.month, time.day);
    final old = days[day];
    final distanceToNoon = (time.hour - 12).abs();
    final useSymbol =
        condition >= 0 &&
        (old == null || old.code < 0 || distanceToNoon < noonDistances[day]!);
    if (useSymbol) noonDistances[day] = distanceToNoon;
    days[day] = ForecastDay(
      day,
      old != null && old.low < reading ? old.low : reading,
      old != null && old.high > reading ? old.high : reading,
      useSymbol ? condition : old?.code ?? -1,
    );
  }
  if (temperature == null || days.isEmpty)
    throw const FormatException('No forecast');
  final week = days.values.toList()..sort((a, b) => a.date.compareTo(b.date));
  return WeatherReading(
    temperature,
    code,
    fetched,
    low: days[today]?.low,
    high: days[today]?.high,
    days: week,
  );
}

final _pending = <String, Future<WeatherReading>>{};
DateTime? _throttledUntil;

Future<WeatherReading> fetchWeather(double lat, double lon) {
  if (!lat.isFinite || !lon.isFinite || lat.abs() > 90 || lon.abs() > 180)
    throw ArgumentError('Invalid coordinates');
  final uri = Uri.https(
    'api.met.no',
    '/weatherapi/locationforecast/2.0/compact',
    {'lat': lat.toStringAsFixed(3), 'lon': lon.toStringAsFixed(3)},
  );
  final key = 'forecast_cache_${uri.query}';
  return _pending.putIfAbsent(
    key,
    () => _fetch(uri, key).whenComplete(() {
      _pending.remove(key);
    }),
  );
}

Future<WeatherReading> _fetch(Uri uri, String key) async {
  final prefs = await SharedPreferences.getInstance();
  final now = DateTime.now();
  Map cached = {};
  try {
    cached = jsonDecode(prefs.getString(key) ?? '{}') as Map;
  } catch (_) {}
  final expires = DateTime.tryParse('${cached['expires']}');
  WeatherReading cachedReading() =>
      parseForecast(cached['data'], now, DateTime.parse(cached['fetched']));
  if (expires != null && expires.isAfter(now) && cached['data'] is Map)
    return cachedReading();
  if (_throttledUntil?.isAfter(now) == true)
    throw const HttpException('Weather throttled');
  final client = HttpClient()
    ..userAgent = 'Teumview/0.1 (https://github.com/Dudozi-workshop/TEUMVIEW)'
    ..connectionTimeout = const Duration(seconds: 10);
  try {
    final request = await client
        .getUrl(uri)
        .timeout(const Duration(seconds: 15));
    if (cached['modified'] is String && cached['data'] is Map)
      request.headers.set('If-Modified-Since', cached['modified']);
    final response = await request.close().timeout(const Duration(seconds: 15));
    if (response.statusCode == 429) {
      _throttledUntil = now.add(
        Duration(
          seconds:
              int.tryParse(response.headers.value('retry-after') ?? '') ?? 3600,
        ),
      );
    }
    final modified = response.headers.value('last-modified');
    final expiry = response.headers.expires;
    final minimum = now.add(const Duration(hours: 1));
    final next = expiry != null && expiry.isAfter(minimum) ? expiry : minimum;
    if (response.statusCode == 304) {
      await response.drain<void>();
      cached['expires'] = next.toIso8601String();
      await prefs.setString(key, jsonEncode(cached));
      return cachedReading();
    }
    if (response.statusCode != 200 && response.statusCode != 203)
      throw HttpException('Weather HTTP ${response.statusCode}');
    final data = jsonDecode(
      await response
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 15)),
    ) as Map;
    final result = parseForecast(data, now, now);
    await prefs.setString(
      key,
      jsonEncode({
        'expires': next.toIso8601String(),
        'fetched': now.toIso8601String(),
        'modified': modified,
        'data': data,
      }),
    );
    return result;
  } finally {
    client.close(force: true);
  }
}
