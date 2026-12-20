import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:teumview/board_store.dart';
import 'package:teumview/execution_modes.dart';
import 'package:teumview/panel_display.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('defaults: charge auto show/exit on, always-on off', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final settings = ExecutionSettings.fromPrefs(prefs);
    expect(settings.chargeAutoShow, isTrue);
    expect(settings.chargeAutoExit, isTrue);
    expect(settings.alwaysOn, isFalse);
  });

  test('stored toggles are honoured', () async {
    SharedPreferences.setMockInitialValues({
      'charge_auto_show': false,
      'charge_auto_exit': false,
      'always_on_mode': true,
    });
    final prefs = await SharedPreferences.getInstance();
    final settings = ExecutionSettings.fromPrefs(prefs);
    expect(settings.chargeAutoShow, isFalse);
    expect(settings.chargeAutoExit, isFalse);
    expect(settings.alwaysOn, isTrue);
  });

  test('always-on implies awake, pixel shift and night dim', () {
    const on = ExecutionSettings(alwaysOn: true);
    expect(on.keepAwake(false), isTrue);
    expect(on.pixelShift(false), isTrue);
    expect(on.nightDim(false), isTrue);
    const off = ExecutionSettings();
    expect(off.keepAwake(false), isFalse);
    expect(off.keepAwake(true), isTrue);
    expect(off.pixelShift(true), isTrue);
    expect(off.nightDim(true), isTrue);
  });

  test('charge show needs standby opt-in and charging', () {
    const settings = ExecutionSettings();
    expect(
        shouldShowOnCharge(
            standbyEnabled: true, settings: settings, charging: true),
        isTrue);
    expect(
        shouldShowOnCharge(
            standbyEnabled: false, settings: settings, charging: true),
        isFalse);
    expect(
        shouldShowOnCharge(
            standbyEnabled: true, settings: settings, charging: false),
        isFalse);
    expect(
        shouldShowOnCharge(
            standbyEnabled: true,
            settings: const ExecutionSettings(chargeAutoShow: false),
            charging: true),
        isFalse);
  });

  test('disconnect exit only on charging -> unplugged transition', () {
    const settings = ExecutionSettings();
    expect(
        shouldExitOnDisconnect(
            settings: settings, wasCharging: true, charging: false),
        isTrue);
    expect(
        shouldExitOnDisconnect(
            settings: settings, wasCharging: false, charging: false),
        isFalse);
    expect(
        shouldExitOnDisconnect(
            settings: const ExecutionSettings(chargeAutoExit: false),
            wasCharging: true,
            charging: false),
        isFalse);
  });

  test('pixel shift cycles small offsets every minute', () {
    final base = DateTime(2026, 12, 13, 3, 0);
    final offsets = {
      for (var i = 0; i < 9; i++)
        pixelShiftOffset(base.add(Duration(minutes: i))),
    };
    expect(offsets.length, 9);
    for (final offset in offsets) {
      expect(offset.dx.abs(), lessThanOrEqualTo(4));
      expect(offset.dy.abs(), lessThanOrEqualTo(4));
    }
    expect(pixelShiftOffset(base.add(const Duration(minutes: 9))),
        pixelShiftOffset(base));
  });

  test('night dim caps brightness 22:00-07:00 without red mode', () {
    expect(nightDimActive(DateTime(2026, 12, 13, 23), enabled: true), isTrue);
    expect(nightDimActive(DateTime(2026, 12, 13, 6), enabled: true), isTrue);
    expect(nightDimActive(DateTime(2026, 12, 13, 12), enabled: true), isFalse);
    expect(nightDimActive(DateTime(2026, 12, 13, 23), enabled: false), isFalse);
    expect(effectiveBrightness(0.8, dimming: true), 0.12);
    expect(effectiveBrightness(null, dimming: true), 0.12);
    expect(effectiveBrightness(0.05, dimming: true), 0.05);
    expect(effectiveBrightness(0.8, dimming: false), 0.8);
    expect(effectiveBrightness(null, dimming: false), isNull);
  });

  test('lock masking fails closed and respects opt-in', () {
    expect(shouldRedact(standby: true, locked: true, showPrivate: false),
        isTrue);
    expect(shouldRedact(standby: true, locked: true, showPrivate: true),
        isFalse);
    expect(shouldRedact(standby: true, locked: false, showPrivate: false),
        isFalse);
    expect(shouldRedact(standby: false, locked: true, showPrivate: false),
        isFalse);
    expect(privateCardKinds,
        containsAll(['agenda', 'tasks', 'memo', 'photo', 'dday']));
    // Seasonal countdown faces are public calendar dates.
    expect(isPrivateCard('countdown', 'christmas'), isFalse);
    expect(isPrivateCard('countdown', 'yearEnd'), isFalse);
    expect(isPrivateCard('countdown', 'dday'), isTrue);
    expect(isPrivateCard('countdown', null), isTrue);
    expect(isPrivateCard('sun', 'sunset'), isFalse);
  });

  test('execution toggles survive backup export/restore', () async {
    SharedPreferences.setMockInitialValues({
      'charge_auto_show': false,
      'always_on_mode': true,
    });
    final prefs = await SharedPreferences.getInstance();
    final store = BoardStore(prefs);
    await store.initialize();
    final raw = store.export();
    expect(raw, contains('charge_auto_show'));
    expect(raw, contains('always_on_mode'));
    await prefs.clear();
    await store.restore(raw);
    expect(prefs.getBool('charge_auto_show'), isFalse);
    expect(prefs.getBool('always_on_mode'), isTrue);
  });

  testWidgets('standby settings expose the three execution toggles',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final store = BoardStore(prefs);
    await store.initialize();
    var changed = 0;
    await tester.pumpWidget(MaterialApp(
        home: StandbySettings(store: store, onChanged: () => changed++)));
    await tester.pump();
    expect(find.text('충전 시작 시 자동 표시'), findsOneWidget);
    expect(find.text('충전 해제 시 자동 종료'), findsOneWidget);
    expect(find.text('상시 모드'), findsOneWidget);
    await tester.tap(find.text('상시 모드'));
    await tester.pump();
    expect(prefs.getBool('always_on_mode'), isTrue);
    expect(changed, 1);
  });
}
