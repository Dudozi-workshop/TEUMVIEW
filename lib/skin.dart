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
  midnightBlue('midnight_blue', '미드나이트 블루', Color(0xff8da9e6)),
  coral('coral', '코랄', Color(0xffff7a66)),
  violet('violet', '바이올렛', Color(0xffb49ae0)),
  white('white', '화이트', Color(0xfff2f2f2));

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

  /// Confirmed 2026-12-13 tokens: pure black base, no card backgrounds
  /// (spacing and hairlines only), point color as an option. Light
  /// keeps the same layout on white.
  static const catalog = [
    SkinStyle('dark', '다크', Colors.black, Colors.black, Brightness.dark),
    SkinStyle('light', '라이트', Color(0xffffffff), Color(0xffffffff), Brightness.light),
    SkinStyle('oled', 'OLED', Colors.black, Colors.black, Brightness.dark),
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
    final dark = brightness == Brightness.dark;
    final ink = dark ? Colors.white : const Color(0xff14181f);
    final muted = ink.withValues(alpha: dark ? .58 : .62);
    final hairline = ink.withValues(alpha: dark ? .09 : .08);
    final scheme = ColorScheme.fromSeed(seedColor: point, brightness: brightness).copyWith(
      primary: point,
      onPrimary: dark ? const Color(0xff14181f) : Colors.white,
      surface: surface,
      onSurface: ink,
      onSurfaceVariant: muted,
      outline: ink.withValues(alpha: .22),
      outlineVariant: hairline,
      surfaceContainerLowest: background,
      surfaceContainerLow: surface,
      surfaceContainer: surface,
      surfaceContainerHigh: Color.alphaBlend(ink.withValues(alpha: dark ? .05 : .03), surface),
    );
    final base = ThemeData(useMaterial3: true, brightness: brightness, colorScheme: scheme);
    // Confirmed hierarchy everywhere: large thin numerals and titles,
    // small muted secondary information, cards barely separated from the
    // background by a hairline instead of shadow or heavy borders.
    final text = base.textTheme.copyWith(
      displayLarge: base.textTheme.displayLarge?.copyWith(fontWeight: FontWeight.w300, letterSpacing: -1.2, color: ink),
      displayMedium: base.textTheme.displayMedium?.copyWith(fontWeight: FontWeight.w300, letterSpacing: -.8, color: ink),
      headlineMedium: base.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w400, letterSpacing: -.5, color: ink),
      headlineSmall: base.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w600, letterSpacing: -.4, color: ink),
      titleLarge: base.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600, letterSpacing: -.3, color: ink),
      titleMedium: base.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600, color: ink),
      titleSmall: base.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600, color: ink),
      bodyLarge: base.textTheme.bodyLarge?.copyWith(height: 1.4, color: ink),
      bodyMedium: base.textTheme.bodyMedium?.copyWith(height: 1.45, color: ink),
      bodySmall: base.textTheme.bodySmall?.copyWith(height: 1.4, color: muted),
      labelLarge: base.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600, color: ink),
      labelMedium: base.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w500, color: muted),
      labelSmall: base.textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w500, color: muted),
    );
    return base.copyWith(
      scaffoldBackgroundColor: background,
      textTheme: text,
      dividerColor: hairline,
      cardTheme: CardThemeData(
        color: surface,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radius),
          side: BorderSide(color: hairline),
        ),
      ),
      chipTheme: base.chipTheme.copyWith(
        backgroundColor: surface,
        selectedColor: point.withValues(alpha: dark ? .22 : .16),
        side: BorderSide(color: hairline),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
        labelStyle: TextStyle(color: ink, fontWeight: FontWeight.w500),
        secondaryLabelStyle: TextStyle(color: ink, fontWeight: FontWeight.w600),
        showCheckmark: false,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: point,
          foregroundColor: dark ? const Color(0xff14181f) : Colors.white,
          minimumSize: const Size(0, 50),
          padding: const EdgeInsets.symmetric(horizontal: 26),
          textStyle: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: muted,
          minimumSize: const Size(0, 48),
          textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) =>
            states.contains(WidgetState.selected) ? (dark ? const Color(0xff14181f) : Colors.white) : muted),
        trackColor: WidgetStateProperty.resolveWith((states) =>
            states.contains(WidgetState.selected) ? point : ink.withValues(alpha: .16)),
        trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
      ),
      listTileTheme: ListTileThemeData(
        iconColor: muted,
        textColor: ink,
        subtitleTextStyle: TextStyle(fontSize: 13.5, height: 1.4, color: muted),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: point,
        linearTrackColor: ink.withValues(alpha: .14),
        circularTrackColor: ink.withValues(alpha: .14),
      ),
    );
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
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: ink.withValues(alpha: 0.14))),
      child: child,
    );
    return Container(width: 112, height: 64, padding: const EdgeInsets.all(5),
      decoration: BoxDecoration(color: style.background, borderRadius: BorderRadius.circular(14),
        border: Border.all(color: ink.withValues(alpha: 0.09))),
      child: Row(children: [
        Expanded(flex: 3, child: tile(Text('09:41', style: TextStyle(fontSize: 16, fontFamily: 'DeskLight', fontWeight: FontWeight.w300, color: ink)))),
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

/// One-tap theme presets: base mode + point color + clock face as a
/// single combination, so the mood is chosen at once instead of
/// tuning each knob. Applying one only changes mode/accent and the
/// clock cards' face; card layout and content stay the customer's.
class ThemePreset {
  const ThemePreset(this.id, this.label, this.mode, this.accent,
      this.clockDesign,
      {this.oled = false, this.background});
  final String id, label, clockDesign;

  /// Stored ambient background id (see AmbientBackground), if the
  /// preset carries a seasonal wall.
  final String? background;
  final SkinMode mode;
  final AccentTheme accent;
  final bool oled;

  static const presets = [
    ThemePreset('amber_flip', '앰버 플립', SkinMode.dark, AccentTheme.amber,
        'flipAmber'),
    ThemePreset('mint_dot', '민트 도트', SkinMode.dark, AccentTheme.mint, 'dot',
        oled: true),
    ThemePreset('midnight_thin', '미드나이트 얇은 숫자', SkinMode.dark,
        AccentTheme.midnightBlue, 'light'),
    ThemePreset(
        'coral_bold', '코랄 굵은 숫자', SkinMode.dark, AccentTheme.coral, 'bold'),
    ThemePreset('violet_segment', '바이올렛 세그먼트', SkinMode.dark,
        AccentTheme.violet, 'segment', oled: true),
    ThemePreset('light_analog', '라이트 아날로그', SkinMode.light,
        AccentTheme.coral, 'twelve'),
    ThemePreset('light_thin', '라이트 얇은 숫자', SkinMode.light,
        AccentTheme.amber, 'light'),
    ThemePreset('winter_snow', '겨울 눈', SkinMode.dark,
        AccentTheme.midnightBlue, 'light',
        background: 'ambient_snow'),
    ThemePreset('season_auto', '계절 자동', SkinMode.dark, AccentTheme.amber,
        'light',
        background: 'ambient_season'),
    ThemePreset('pixel_dot', '픽셀 도트', SkinMode.dark, AccentTheme.amber,
        'dot',
        oled: true, background: 'ambient_pixel'),
    ThemePreset('aurora_dawn', '새벽 오로라', SkinMode.dark,
        AccentTheme.mint, 'light',
        background: 'ambient_aurora'),
  ];

  static ThemePreset? byId(String? id) {
    for (final preset in presets) {
      if (preset.id == id) return preset;
    }
    return null;
  }
}

/// Photo-background dimming: how much black is laid over a photo
/// background so thin numerals stay readable. Stored as `photo_dim`
/// (0..0.85); the default matches the previous fixed overlay.
const photoDimDefault = 0.33;
double photoDimFromStored(double? value) =>
    value == null || !value.isFinite
        ? photoDimDefault
        : value.clamp(0.0, 0.85).toDouble();
