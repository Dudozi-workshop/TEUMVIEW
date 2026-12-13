package com.dudozi.teumview

import android.app.KeyguardManager
import android.content.Context
import android.service.dreams.DreamService
import android.content.Intent
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

internal fun bindStandbyChannel(engine: FlutterEngine, context: Context) {
    MethodChannel(engine.dartExecutor.binaryMessenger, "com.dudozi.teumview/standby")
        .setMethodCallHandler { call, result ->
            when (call.method) {
                "locked" -> {
                    val lock = context.getSystemService(Context.KEYGUARD_SERVICE) as? KeyguardManager
                    result.success(lock == null || lock.isKeyguardLocked || lock.isDeviceLocked)
                }
                "dismiss" -> {
                    (context as? DreamService)?.finish()
                    result.success(null)
                }
                "settings" -> try {
                    context.startActivity(Intent(Settings.ACTION_DREAM_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    result.success(null)
                } catch (e: android.content.ActivityNotFoundException) {
                    result.error("unavailable", "Screensaver settings unavailable", null)
                }
                else -> result.notImplemented()
            }
        }
}

class MainActivity : FlutterActivity() {
    private var phoneCards: PhoneCards? = null
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode,resultCode,data)
        if(requestCode==PhoneCards.CONTACT_PICK) phoneCards?.contactResult(resultCode,data)
    }
    private var music: MusicControls? = null
    private var accessories: AccessoryBattery? = null
    private var calendars: DeviceCalendars? = null
    private var steps: StepCounter? = null
    private var ambient: AmbientSound? = null
    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == PhoneCards.CALL_PERMISSION) phoneCards?.callPermissionResult()
        if (requestCode == AccessoryBattery.REQUEST) accessories?.permissionResult()
        if (requestCode == DeviceCalendars.REQUEST) calendars?.permissionResult()
        if (requestCode == StepCounter.REQUEST) steps?.permissionResult()
    }
    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        phoneCards?.close()
        phoneCards = null
        music?.close()
        music = null
        calendars?.close()
        calendars = null
        accessories?.close()
        accessories = null
        steps?.close()
        steps = null
        ambient?.close()
        ambient = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        phoneCards = PhoneCards(this, flutterEngine)
        music = MusicControls(this, flutterEngine)
        accessories = AccessoryBattery(this, flutterEngine)
        calendars = DeviceCalendars(this, flutterEngine)
        steps = StepCounter(this, flutterEngine)
        bindAlarmChannel(flutterEngine, this)
        ambient = AmbientSound(flutterEngine)
        bindStandbyChannel(flutterEngine, this)
    }
}
