import 'package:flutter/material.dart';

/// Legacy base-skin identifiers kept for stored-value compatibility.
/// New UI picks a [SkinMode] plus an [AccentTheme] instead; `oled` stays
/// available as a dark variant.
enum Skin { dark, light, oled }

/// Light/dark base mode. `auto` follows the system brightness and is the
/// default for new installs.
enum SkinMode {
  auto('자동'),
  light('라이트'),
  dark('다크');

  const SkinMode(this.label);
  final String label;

  static SkinMode fromStored(String? id, {required String? legacySkin}) {
    for (final mode in values) {
      if (mode.name == id) return mode;
    }
    // Existing installs keep the brightness they already chose.
    return switch (legacySkin) {
      'light' || 'sage_glass' => SkinMode.light,
      'dark' || 'oled' || 'midnight_blue' => SkinMode.dark,
      _ => SkinMode.auto,
    };
  }
}

/// Point-color themes. All free; amber is the default.
enum AccentTheme {
  amber('amber', '앰버', Color(0xffe8a33d)),
  mint('mint', '민트', Color(0xff5fd3b3)),
  midnightBlue('midnight_blue', '미드나이트 블루', Color(0xff8da9e6));

  const AccentTheme(this.id, this.label, this.color);
  final String id, label;
  final Color color;

  static AccentTheme fromStored(String? id, {required String? legacySkin}) {
    for (final accent in values) {
      if (accent.id == id || accent.name == id) return accent;
    }
    // Migrate the retired premium skins: midnight blue becomes the accent of
    // the same name, sage glass (not adopted) falls back to the closest
    // point color on a light base.
    return switch (legacySkin) {
      'midnight_blue' => AccentTheme.midnightBlue,
      'sage_glass' => AccentTheme.mint,
      _ => AccentTheme.amber,
    };
  }
}

class SkinStyle {
  const SkinStyle(this.id, this.label, this.background, this.surface, this.brightness, {this.accent = const Color(0xffe8a33d), this.radius = 16, this.cardOpacity = 1});
  final String id, label;
  final Color background, surface, accent;
  final Brightness brightness;
  final double radius, cardOpacity;

  /// Confirmed design tokens: dark navy-black base, minimal dark cards,
  /// amber point. Light keeps the same layout and radius.
  static const catalog = [
    SkinStyle('dark', '다크', Color(0xff070b12), Color(0xff11161f), Brightness.dark),
    SkinStyle('light', '라이트', Color(0xfff6f7f9), Color(0xffffffff), Brightness.light),
    SkinStyle('oled', 'OLED', Colors.black, Color(0xff0a0e14), Brightness.dark),
  ];

  /// Resolves any stored skin id, including the retired premium ids, to a
  /// current base style so old installs and backups never break.
  static SkinStyle resolve(String? id) => switch (id) {
        'light' || 'sage_glass' => catalog[1],
        'oled' => catalog[2],
        _ => catalog[0],
      };

  /// Base style for a mode/accent pair. [oled] only applies on dark.
  static SkinStyle forMode(SkinMode mode, AccentTheme accent, {required Brightness systemBrightness, bool oled = false}) {
    final dark = switch (mode) {
      SkinMode.dark => true,
      SkinMode.light => false,
      SkinMode.auto => systemBrightness == Brightness.dark,
    };
    final base = dark ? (oled ? catalog[2] : catalog[0]) : catalog[1];
    return base.withAccent(accent.color);
  }

  SkinStyle withAccent(Color color) => SkinStyle(id, label, background, surface, brightness, accent: color, radius: radius, cardOpacity: cardOpacity);

  ThemeData theme({Color? accentOverride}) {
    final point = accentOverride ?? accent;
    final scheme = ColorScheme.fromSeed(seedColor: point, brightness: brightness).copyWith(
      primary: point,
      surface: surface,
      onSurface: brightness == Brightness.dark ? Colors.white : const Color(0xff14181f),
    );
    return ThemeData(useMaterial3: true, brightness: brightness, scaffoldBackgroundColor: background, colorScheme: scheme);
  }
}

class SkinPreview extends StatelessWidget {
  const SkinPreview({super.key, required this.style});
  final SkinStyle style;
  @override
  Widget build(BuildContext context) {
    final ink = style.brightness == Brightness.dark ? Colors.white : Colors.black87;
    Widget tile(Widget child) => Container(
      alignment: Alignment.center,
      decoration: BoxDecoration(color: style.surface.withValues(alpha: style.cardOpacity),
        borderRadius: BorderRadius.circular((style.radius / 2).clamp(0, 8).toDouble())),
      child: child,
    );
    return Container(width: 112, height: 64, padding: const EdgeInsets.all(5),
      decoration: BoxDecoration(color: style.background, borderRadius: BorderRadius.circular(8),
        border: Border.all(color: ink.withValues(alpha: 0.12))),
      child: Row(children: [
        Expanded(flex: 3, child: tile(Text('09:41', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w300, color: ink)))),
        const SizedBox(width: 4),
        Expanded(flex: 2, child: Column(children: [
          Expanded(child: tile(Text('18°', style: TextStyle(fontSize: 11, color: ink)))),
          const SizedBox(height: 4),
          Expanded(child: tile(Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(Icons.circle, size: 5, color: style.accent),
            const SizedBox(width: 3),
            Text('D-7', style: TextStyle(fontSize: 9, color: ink)),
          ]))),
        ])),
      ]),
    );
  }
}
