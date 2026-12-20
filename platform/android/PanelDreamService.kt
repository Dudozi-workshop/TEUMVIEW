package com.dudozi.teumview

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.service.dreams.DreamService
import android.view.WindowManager
import io.flutter.embedding.android.FlutterView
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor

class PanelDreamService : DreamService() {
    private var calendars: DeviceCalendars? = null
    private var music: MusicControls? = null
    private var phone: PhoneCards? = null
    private var steps: StepCounter? = null
    private var ambient: AmbientSound? = null
    private var engine: FlutterEngine? = null
    private var view: FlutterView? = null

    private var watchingPower = false
    private val power = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (intent.action == Intent.ACTION_POWER_DISCONNECTED) finish()
        }
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        val prefs = getSharedPreferences("FlutterSharedPreferences", MODE_PRIVATE)
        // Charge auto-show defaults on; it only matters once the user
        // has selected TEUMVIEW as the system screensaver.
        if (!prefs.getBoolean("flutter.standby_enabled", false) ||
            !prefs.getBoolean("flutter.charge_auto_show", true)) {
            finish()
            return
        }
        // Charge auto-exit defaults on; when off, the dream stays
        // until touch / power button (non-interactive dream).
        if (prefs.getBoolean("flutter.charge_auto_exit", true)) {
            registerReceiver(power, IntentFilter(Intent.ACTION_POWER_DISCONNECTED))
            watchingPower = true
        }
        isFullscreen = true
        isInteractive = false
        isScreenBright = false
        window?.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        val renderer = FlutterEngine(this)
        engine = renderer
        calendars = DeviceCalendars(this, renderer)
        // Music/notification cards poll these channels on the standby
        // surface too; without binding they froze on their empty
        // state. Lock masking stays in the channel handlers.
        music = MusicControls(this, renderer)
        phone = PhoneCards(this, renderer)
        steps = StepCounter(this, renderer)
        bindAlarmChannel(renderer, this)
        ambient = AmbientSound(renderer)
        bindStandbyChannel(renderer, this)
        renderer.navigationChannel.setInitialRoute("/standby")
        val surface = FlutterView(this)
        view = surface
        setContentView(surface)
        surface.attachToFlutterEngine(renderer)
        renderer.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
    }

    override fun onDreamingStarted() {
        super.onDreamingStarted()
        engine?.lifecycleChannel?.appIsResumed()
    }

    override fun onDreamingStopped() {
        engine?.lifecycleChannel?.appIsPaused()
        super.onDreamingStopped()
    }

    override fun onDetachedFromWindow() {
        if (watchingPower) {
            unregisterReceiver(power)
            watchingPower = false
        }
        view?.detachFromFlutterEngine()
        view = null
        calendars?.close()
        calendars = null
        music?.close()
        music = null
        phone?.close()
        phone = null
        steps?.close()
        steps = null
        ambient?.close()
        ambient = null
        engine?.destroy()
        engine = null
        super.onDetachedFromWindow()
    }
}
