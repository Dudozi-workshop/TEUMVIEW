import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teumview/panel_display.dart';
import 'package:teumview/skin.dart';

void main() {
  test('pixel and aurora backgrounds round-trip with presets', () {
    expect(AmbientBackground.fromStored('ambient_pixel'),
        AmbientBackground.pixel);
    expect(AmbientBackground.fromStored('ambient_aurora'),
        AmbientBackground.aurora);
    expect(ThemePreset.byId('pixel_dot')?.background, 'ambient_pixel');
    expect(ThemePreset.byId('pixel_dot')?.clockDesign, 'dot');
    expect(ThemePreset.byId('aurora_dawn')?.background, 'ambient_aurora');
    // Both are dark walls, so ink stays light.
    expect(AmbientBackground.pixel.wallColor.computeLuminance(), lessThan(.1));
    expect(
        AmbientBackground.aurora.wallColor.computeLuminance(), lessThan(.1));
  });

  testWidgets('pixel and aurora render one static frame', (tester) async {
    for (final bg in [AmbientBackground.pixel, AmbientBackground.aurora]) {
      await tester.pumpWidget(MaterialApp(
        home: SizedBox(
          width: 360,
          height: 220,
          child: AmbientBackgroundView(background: bg, staticTime: .35),
        ),
      ));
      await tester.pump();
      expect(tester.takeException(), isNull);
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
