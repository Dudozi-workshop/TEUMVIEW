package com.dudozi.teumview

import android.Manifest
import android.app.Activity
import android.app.AlarmManager
import android.content.Context
import android.content.pm.PackageManager
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/// Next system alarm clock, read-only. AlarmManager needs no
/// permission for this; the card falls back to an in-app display time
/// when no system alarm is set.
internal fun bindAlarmChannel(engine: FlutterEngine, context: Context) {
    MethodChannel(engine.dartExecutor.binaryMessenger, "com.dudozi.teumview/alarm")
        .setMethodCallHandler { call, result ->
            when (call.method) {
                "nextAlarm" -> {
                    val manager =
                        context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager
                    val next = manager?.nextAlarmClock?.triggerTime
                    result.success(if (next != null && next > 0) next else null)
                }
                else -> result.notImplemented()
            }
        }
}

/// Today's steps from the hardware step counter (cumulative since
/// boot; the Dart side keeps the daily baseline). Reading it needs
/// the activity-recognition permission on Android 10+, requested only
/// when the user taps the card. Devices without the sensor report
/// "unavailable" so the card can say so honestly.
class StepCounter(private val context: Context, engine: FlutterEngine) {
    // Non-activity contexts (screensaver) can read status but cannot
    // request permission.
    private val activity: Activity? = context as? Activity
    private val channel =
        MethodChannel(engine.dartExecutor.binaryMessenger, "com.dudozi.teumview/steps")
    private var permission: MethodChannel.Result? = null

    companion object {
        const val REQUEST = 7301
    }

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "status" -> status(result)
                "request" -> request(result)
                else -> result.notImplemented()
            }
        }
    }

    fun close() {
        channel.setMethodCallHandler(null)
        permission = null
    }

    private fun sensor(): Sensor? {
        val manager =
            context.getSystemService(Context.SENSOR_SERVICE) as? SensorManager
        return manager?.getDefaultSensor(Sensor.TYPE_STEP_COUNTER)
    }

    private fun permitted(): Boolean =
        Build.VERSION.SDK_INT < 29 ||
            context.checkSelfPermission(Manifest.permission.ACTIVITY_RECOGNITION) ==
            PackageManager.PERMISSION_GRANTED

    private fun status(result: MethodChannel.Result) {
        val sensor = sensor()
        if (sensor == null) {
            result.success(mapOf("status" to "unavailable"))
            return
        }
        if (!permitted()) {
            result.success(mapOf("status" to "permission"))
            return
        }
        val manager =
            context.getSystemService(Context.SENSOR_SERVICE) as SensorManager
        var answered = false
        val listener = object : SensorEventListener {
            override fun onSensorChanged(event: SensorEvent) {
                if (answered) return
                answered = true
                manager.unregisterListener(this)
                result.success(
                    mapOf(
                        "status" to "ok",
                        "total" to event.values.firstOrNull()?.toInt()
                    )
                )
            }

            override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}
        }
        val registered = manager.registerListener(
            listener, sensor, SensorManager.SENSOR_DELAY_NORMAL
        )
        if (!registered) {
            result.success(mapOf("status" to "unavailable"))
            return
        }
        // Some devices only deliver on the next step; do not hang.
        Handler(Looper.getMainLooper()).postDelayed({
            if (!answered) {
                answered = true
                manager.unregisterListener(listener)
                result.success(mapOf("status" to "unavailable"))
            }
        }, 3000)
    }

    private fun request(result: MethodChannel.Result) {
        if (permitted()) {
            result.success(true)
            return
        }
        val host = activity
        if (host == null || Build.VERSION.SDK_INT < 29) {
            result.success(false)
            return
        }
        permission = result
        host.requestPermissions(
            arrayOf(Manifest.permission.ACTIVITY_RECOGNITION), REQUEST
        )
    }

    fun permissionResult() {
        permission?.success(permitted())
        permission = null
    }
}
