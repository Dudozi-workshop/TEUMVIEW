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

/// Ambient sound generated on-device: filtered noise shaped as rain,
/// ocean, or wind. No audio files, no network, low volume. Playback
/// runs on its own thread and stops when the card asks or the engine
/// goes away.
class AmbientSound(engine: FlutterEngine) {
    private val channel =
        MethodChannel(engine.dartExecutor.binaryMessenger, "com.dudozi.teumview/ambient")

    @Volatile private var playing = false
    private var track: android.media.AudioTrack? = null
    private var worker: Thread? = null

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> result.success(start(call.argument<String>("mode") ?: "rain"))
                "stop" -> {
                    stop()
                    result.success(false)
                }
                else -> result.notImplemented()
            }
        }
    }

    fun close() {
        stop()
        channel.setMethodCallHandler(null)
    }

    private fun start(mode: String): Boolean {
        stop()
        val sampleRate = 44100
        val minBuffer = android.media.AudioTrack.getMinBufferSize(
            sampleRate,
            android.media.AudioFormat.CHANNEL_OUT_MONO,
            android.media.AudioFormat.ENCODING_PCM_16BIT
        )
        if (minBuffer <= 0) return false
        val audio = try {
            android.media.AudioTrack.Builder()
                .setAudioAttributes(
                    android.media.AudioAttributes.Builder()
                        .setUsage(android.media.AudioAttributes.USAGE_MEDIA)
                        .setContentType(android.media.AudioAttributes.CONTENT_TYPE_MUSIC)
                        .build()
                )
                .setAudioFormat(
                    android.media.AudioFormat.Builder()
                        .setSampleRate(sampleRate)
                        .setEncoding(android.media.AudioFormat.ENCODING_PCM_16BIT)
                        .setChannelMask(android.media.AudioFormat.CHANNEL_OUT_MONO)
                        .build()
                )
                .setBufferSizeInBytes(maxOf(minBuffer, sampleRate))
                .setTransferMode(android.media.AudioTrack.MODE_STREAM)
                .build()
        } catch (_: Exception) {
            return false
        }
        if (audio.state != android.media.AudioTrack.STATE_INITIALIZED) {
            audio.release()
            return false
        }
        track = audio
        playing = true
        worker = Thread {
            val random = java.util.Random()
            val buffer = ShortArray(2048)
            var low = 0.0
            var lower = 0.0
            var sample = 0L
            // One-pole low-pass coefficient per mode: rain keeps more
            // hiss, ocean/wind sit deeper. Ocean and wind also swell
            // slowly (LFO) so they breathe instead of droning.
            val alpha = when (mode) {
                "ocean" -> 0.02
                "wind" -> 0.05
                else -> 0.18
            }
            val gain = when (mode) {
                "ocean" -> 0.55
                "wind" -> 0.4
                else -> 0.28
            }
            try {
                audio.play()
                while (playing) {
                    for (i in buffer.indices) {
                        val white = random.nextDouble() * 2 - 1
                        low += alpha * (white - low)
                        lower += 0.3 * (low - lower)
                        val seconds = sample.toDouble() / sampleRate
                        val swell = when (mode) {
                            "ocean" -> 0.55 + 0.45 * kotlin.math.sin(2 * Math.PI * seconds / 9.0)
                            "wind" -> 0.6 + 0.4 * kotlin.math.sin(2 * Math.PI * seconds / 13.0 + 1.7)
                            else -> 1.0
                        }
                        val value = (lower * gain * swell * Short.MAX_VALUE)
                            .toInt().coerceIn(-32768, 32767)
                        buffer[i] = value.toShort()
                        sample++
                    }
                    if (audio.write(buffer, 0, buffer.size) < 0) break
                }
            } catch (_: Exception) {
                // Device refused playback; the Dart side shows the
                // honest unavailable state on the next tap.
            } finally {
                try {
                    audio.stop()
                } catch (_: Exception) {
                }
                audio.release()
            }
        }.apply {
            isDaemon = true
            start()
        }
        return true
    }

    private fun stop() {
        playing = false
        val audio = track
        track = null
        if (audio != null) {
            try {
                audio.pause()
                audio.flush()
            } catch (_: Exception) {
            }
        }
        worker = null
    }
}
