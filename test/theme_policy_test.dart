import 'package:flutter_test/flutter_test.dart';
import 'package:teumview/layout.dart';
import 'package:teumview/skin.dart';

void main() {
  test('presets fit both orientations and survive serialization', () {
    for(final wide in [false,true]) {
      for(final kind in ['desk','work','photo']) {
        final b=Board.preset(wide,kind);
        expect(b.tiles.length,kind=='desk'?5:4);
        expect(b.tiles.every(b.fits),isTrue);
        expect(Board.restore(b.encode(),wide).encode(),b.encode());
      }
    }
  });
  test('all accent themes are free and amber is the default', () {
    expect(AccentTheme.values.map((a) => a.id), ['amber', 'mint', 'midnight_blue', 'coral', 'violet', 'white']);
    expect(AccentTheme.fromStored(null, legacySkin: null), AccentTheme.amber);
    expect(SkinStyle.resolve('dark').accent, AccentTheme.amber.color);
  });
  test('retired premium skin ids migrate without breaking', () {
    expect(SkinStyle.resolve('sage_glass').id, 'light');
    expect(SkinStyle.resolve('midnight_blue').id, 'dark');
    expect(SkinMode.fromStored(null, legacySkin: 'sage_glass'), SkinMode.light);
    expect(SkinMode.fromStored(null, legacySkin: 'midnight_blue'), SkinMode.dark);
    expect(AccentTheme.fromStored(null, legacySkin: 'sage_glass'), AccentTheme.mint);
    expect(AccentTheme.fromStored(null, legacySkin: 'midnight_blue'), AccentTheme.midnightBlue);
  });
  test('legacy skin ids keep their brightness, new installs use auto', () {
    expect(SkinMode.fromStored(null, legacySkin: 'light'), SkinMode.light);
    expect(SkinMode.fromStored(null, legacySkin: 'oled'), SkinMode.dark);
    expect(SkinMode.fromStored(null, legacySkin: null), SkinMode.auto);
    expect(SkinMode.fromStored('auto', legacySkin: 'light'), SkinMode.auto);
  });
}
