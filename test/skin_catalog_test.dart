import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:teumview/skin.dart';
void main() {
  test('catalog IDs are unique and unknown IDs fall back', () {
    expect(SkinStyle.catalog.map((s) => s.id).toSet().length, 3);
    expect(SkinStyle.resolve('unknown').id, 'dark');
    expect(SkinStyle.resolve('oled').background, Colors.black);
  });
  test('light skin has light brightness', () {
    expect(SkinStyle.resolve('light').theme().brightness, Brightness.light);
  });
  test('confirmed tokens: navy-black dark, amber point, shared radius', () {
    final dark = SkinStyle.resolve('dark');
    expect(dark.background, const Color(0xff070b12));
    expect(dark.surface, const Color(0xff11161f));
    expect(dark.accent, const Color(0xffe8a33d));
    expect(SkinStyle.resolve('light').radius, dark.radius);
    expect(dark.theme().colorScheme.primary, dark.accent);
  });
  test('forMode follows auto brightness and oled only on dark', () {
    expect(SkinStyle.forMode(SkinMode.auto, AccentTheme.mint, systemBrightness: Brightness.light).id, 'light');
    expect(SkinStyle.forMode(SkinMode.auto, AccentTheme.mint, systemBrightness: Brightness.dark, oled: true).id, 'oled');
    expect(SkinStyle.forMode(SkinMode.light, AccentTheme.mint, systemBrightness: Brightness.dark, oled: true).id, 'light');
    expect(SkinStyle.forMode(SkinMode.dark, AccentTheme.midnightBlue, systemBrightness: Brightness.light).accent, AccentTheme.midnightBlue.color);
  });
}
