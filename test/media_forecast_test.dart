import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teumview/music_card.dart';
import 'package:teumview/photo_frame.dart';
import 'package:teumview/weather.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('single photo and multi-photo settings survive decoding', () {
    expect(FrameAlbum.read('/data/photo_one'), ['/data/photo_one']);
    final paths = ['/data/photo_a', '/data/photo_b'];
    expect(FrameAlbum.read(FrameAlbum.encode(paths)), paths);
    expect(FrameAlbum.read(''), isEmpty);
    expect(
      () => FrameAlbum.read(FrameAlbum.marker + '[2]'),
      throwsFormatException,
    );
  });

  test('weekly temperatures group by phone date and conditions use the sample nearest noon', () {
    final now = DateTime(2026, 12, 1, 9);
    Map sample(int day, int hour, double temp, String symbol) => {
      'time': DateTime(2026, 12, day, hour).toUtc().toIso8601String(),
      'data': {
        'instant': {
          'details': {'air_temperature': temp},
        },
        'next_6_hours': {
          'summary': {'symbol_code': symbol},
        },
      },
    };
    final f = parseForecast(
      {
        'properties': {
          'timeseries': [
            sample(1, 8, -1, 'cloudy'),
            sample(1, 12, 6, 'clearsky_day'),
            sample(1, 18, 3, 'rain'),
            for (int i = 2; i <= 8; i++) sample(i, 12, 4, 'snow'),
          ],
        },
      },
      now,
      now,
    );
    expect(f.temperature, -1);
    expect(f.days.length, 7);
    expect(f.days.first.date, DateTime(2026, 12, 1));
    expect(f.low, -1);
    expect(f.high, 6);
    expect(describeWeather(f.days.first.code), '맑음');
    expect(describeWeather(f.days.last.code), '눈');
  });

  testWidgets('music delegates supported controls and skips preview access', (
    tester,
  ) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <String>[];
    messenger.setMockMethodCallHandler(musicChannel, (call) async {
      calls.add(call.method);
      if (call.method == 'command') {
        expect(call.arguments, {'app': 'player', 'action': 'toggle'});
        return null;
      }
      return {
        'status': 'ready',
        'title': '곡 제목',
        'artist': '아티스트',
        'app': 'player',
        'playing': true,
        'toggle': true,
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(musicChannel, null));
    Widget card(bool active) => MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 180,
          height: 80,
          child: MusicCard(active: active),
        ),
      ),
    );
    await tester.pumpWidget(card(false));
    await tester.pumpAndSettle();
    expect(calls, isEmpty);
    await tester.pumpWidget(card(true));
    await tester.pumpAndSettle();
    expect(find.text('곡 제목'), findsOneWidget);
    expect(tester.widget<IconButton>(find.widgetWithIcon(IconButton, Icons.skip_next)).onPressed, isNull);
    await tester.tap(find.byTooltip('일시정지'));
    await tester.pumpAndSettle();
    expect(calls, contains('command'));
    await tester.pumpWidget(const SizedBox());
  });
}
