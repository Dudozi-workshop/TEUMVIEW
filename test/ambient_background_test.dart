import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:teumview/board_store.dart';
import 'package:teumview/main.dart';
import 'package:teumview/panel_display.dart';
import 'package:teumview/skin.dart';

void main() {
  test('season resolves by month', () {
    expect(AmbientBackground.season.resolve(DateTime(2026, 12, 21)),
        AmbientBackground.snow);
    expect(AmbientBackground.season.resolve(DateTime(2026, 1, 15)),
        AmbientBackground.snow);
    expect(AmbientBackground.season.resolve(DateTime(2026, 4, 1)),
        AmbientBackground.petals);
    expect(AmbientBackground.season.resolve(DateTime(2026, 7, 1)),
        AmbientBackground.rain);
    expect(AmbientBackground.season.resolve(DateTime(2026, 10, 1)),
        AmbientBackground.leaves);
    expect(AmbientBackground.snow.resolve(DateTime(2026, 7, 1)),
        AmbientBackground.snow);
  });

  test('stored ids round-trip and unknown ids fall back to none', () {
    for (final bg in AmbientBackground.values) {
      expect(AmbientBackground.fromStored(bg.storedId), bg);
    }
    expect(AmbientBackground.fromStored('none'), isNull);
    expect(AmbientBackground.fromStored('dusk'), isNull);
    expect(AmbientBackground.fromStored(null), isNull);
  });

  test('winter and season presets carry ambient backgrounds', () {
    expect(ThemePreset.byId('winter_snow')?.background, 'ambient_snow');
    expect(ThemePreset.byId('season_auto')?.background, 'ambient_season');
    expect(ThemePreset.byId('amber_flip')?.background, isNull);
  });

  testWidgets('dashboard renders snow background behind panels',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(844, 390);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({
      'intro_seen': true,
      'board_wall_default': 'ambient_snow',
    });
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(MaterialApp(
      theme: SkinStyle.resolve('dark').theme(),
      home: Dashboard(
        prefs: prefs,
        surface: Colors.black,
        onSettings: () {},
        burnin: false,
        lowPower: true,
        radius: 16,
        photo: null,
      ),
    ));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(AmbientBackgroundView), findsOneWidget);
    expect(find.text('편집'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('panelAmbient reads the stored wall', (tester) async {
    SharedPreferences.setMockInitialValues({
      'board_wall_default': 'ambient_season',
    });
    final prefs = await SharedPreferences.getInstance();
    final store = BoardStore(prefs);
    expect(panelAmbient(store, 'default'), AmbientBackground.season);
    expect(panelWall(store, 'default', true), isNull);
  });
}
