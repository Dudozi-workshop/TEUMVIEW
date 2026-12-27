import 'dart:ui' show Offset;

import 'package:shared_preferences/shared_preferences.dart';

import 'display_policy.dart';

/// Execution-mode settings (2026-12-13 memo): charging auto-display goes
/// through the Android screensaver (DreamService), never a forced
/// background launch, and a spare phone runs as an always-on dashboard.
///
/// Defaults: charge auto-show/exit ON (they only take effect once the
/// user has picked TEUMVIEW as the system screensaver and enabled the
/// standby panel, so ON is safe and matches the previous behaviour);
/// always-on mode OFF (it keeps the screen lit, so it is opt-in).
class ExecutionSettings {
  const ExecutionSettings({
    this.chargeAutoShow = true,
    this.chargeAutoExit = true,
    this.alwaysOn = false,
  });

  static const chargeAutoShowKey = 'charge_auto_show';
  static const chargeAutoExitKey = 'charge_auto_exit';
  static const alwaysOnKey = 'always_on_mode';

  /// Show the standby panel automatically while charging (screensaver
  /// path; in-app it enters the standby overlay on charge start).
  final bool chargeAutoShow;

  /// Leave the standby panel automatically when charging stops.
  final bool chargeAutoExit;

  /// Spare-phone mode: keep the screen on, shift pixels against
  /// burn-in, and dim automatically at night (no red night mode).
  final bool alwaysOn;

  factory ExecutionSettings.fromPrefs(SharedPreferences prefs) =>
      ExecutionSettings(
        chargeAutoShow: prefs.getBool(chargeAutoShowKey) ?? true,
        chargeAutoExit: prefs.getBool(chargeAutoExitKey) ?? true,
        alwaysOn: prefs.getBool(alwaysOnKey) ?? false,
      );

  ExecutionSettings copyWith({
    bool? chargeAutoShow,
    bool? chargeAutoExit,
    bool? alwaysOn,
  }) =>
      ExecutionSettings(
        chargeAutoShow: chargeAutoShow ?? this.chargeAutoShow,
        chargeAutoExit: chargeAutoExit ?? this.chargeAutoExit,
        alwaysOn: alwaysOn ?? this.alwaysOn,
      );

  /// Effective behaviours: always-on mode implies all three, the
  /// individual legacy toggles keep working on their own.
  bool keepAwake(bool awakeToggle) => awakeToggle || alwaysOn;
  bool pixelShift(bool burninToggle) => burninToggle || alwaysOn;
  bool nightDim(bool nightToggle) => nightToggle || alwaysOn;
}

/// Whether a charge start should bring the standby panel up. Requires
/// the standby panel opt-in; the screensaver itself additionally needs
/// the user to select TEUMVIEW in system settings.
bool shouldShowOnCharge({
  required bool standbyEnabled,
  required ExecutionSettings settings,
  required bool charging,
}) =>
    standbyEnabled && settings.chargeAutoShow && charging;

/// Whether unplugging should take the standby panel down.
bool shouldExitOnDisconnect({
  required ExecutionSettings settings,
  required bool wasCharging,
  required bool charging,
}) =>
    settings.chargeAutoExit && wasCharging && !charging;

/// Burn-in pixel shift: a 3x3 cycle of small offsets, one step per
/// minute, so no pixel holds the same content all night.
Offset pixelShiftOffset(DateTime now) {
  final step = now.millisecondsSinceEpoch ~/ Duration.millisecondsPerMinute;
  const offsets = [
    Offset(0, 0),
    Offset(4, 0),
    Offset(4, 4),
    Offset(0, 4),
    Offset(-4, 4),
    Offset(-4, 0),
    Offset(-4, -4),
    Offset(0, -4),
    Offset(4, -4),
  ];
  return offsets[step % offsets.length];
}

/// Night window for automatic dimming (22:00-07:00), shared with the
/// night OLED mode. Dimming only lowers brightness; there is no red
/// night mode (confirmed 2026-12-12).
bool nightDimActive(DateTime now, {required bool enabled}) =>
    enabled && isNight(now.hour, 22, 7);

/// How long a tap lifts night dimming before it settles back.
const nightBrightenFor = Duration(seconds: 8);

/// Effective app brightness: at night it is capped low regardless of
/// the user's daytime setting; null means "system brightness".
/// A recent tap ([brightenedUntil] in the future) lifts the cap to
/// the daytime level for a few seconds, then dimming resumes.
double? effectiveBrightness(double? userBrightness,
    {required bool dimming, DateTime? brightenedUntil, DateTime? now}) {
  if (!dimming) return userBrightness;
  if (brightenedUntil != null &&
      brightenedUntil.isAfter(now ?? DateTime.now())) {
    return userBrightness ?? 0.5;
  }
  final base = userBrightness ?? 0.35;
  return base > 0.12 ? 0.12 : base;
}

/// Card kinds hidden while the device is locked, unless the user opted
/// to show private content on the lock/standby screen.
const privateCardKinds = [
  'agenda',
  'tasks',
  'memo',
  'photo',
  'music',
  'contact',
  'favorite',
  'notifications',
  'dday',
  'alarm',
  'steps',
  'focusStats',
  'quote',
  'countdown',
  'aiStatus',
  'webhook',
  'action',
  'pcStatus',
];

/// Whether one card face is private. Seasonal countdown faces
/// (Christmas / year-end) show only public calendar dates, so they
/// stay visible on the locked standby screen like the sun card.
bool isPrivateCard(String kind, String? design) {
  if (kind == 'countdown' &&
      (design == 'christmas' || design == 'yearEnd')) {
    return false;
  }
  return privateCardKinds.contains(kind);
}

/// Unknown lock state counts as locked: masking fails closed.
bool shouldRedact({
  required bool standby,
  required bool locked,
  required bool showPrivate,
}) =>
    standby && locked && !showPrivate;
