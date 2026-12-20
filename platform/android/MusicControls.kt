package com.dudozi.teumview

import android.app.Activity
import android.app.KeyguardManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.media.MediaMetadata
import android.media.session.MediaController
import android.media.session.MediaSessionManager
import android.media.session.PlaybackState
import android.provider.Settings
import android.service.notification.NotificationListenerService
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// Android grants access to active media sessions through this user-enabled component.
class DashboardMediaAccess : NotificationListenerService() {
    companion object {
        var connected: DashboardMediaAccess? = null
            private set
    }
    override fun onListenerConnected() { super.onListenerConnected(); connected=this }
    override fun onListenerDisconnected() { if(connected===this) connected=null; super.onListenerDisconnected() }
    override fun onDestroy() { if(connected===this) connected=null; super.onDestroy() }
}

// Context-based (not Activity) so PanelDreamService can bind the
// same channel: the standby/dream surface polls it for real data.
internal class MusicControls(private val context: Context, engine: FlutterEngine) {
    private val component = ComponentName(context, DashboardMediaAccess::class.java)
    private val sessions = context.getSystemService(Context.MEDIA_SESSION_SERVICE) as MediaSessionManager
    private val keyguard = context.getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager
    private val channel = MethodChannel(engine.dartExecutor.binaryMessenger, "com.dudozi.teumview/music")

    init {
        channel.setMethodCallHandler { call, result ->
            try {
                if (keyguard.isKeyguardLocked && !showPrivateOnLock()) {
                    // Lock masking: no track data while locked, unless
                    // the user opted to show private content on the
                    // lock/standby screen (standby_private).
                    result.success(mapOf("status" to "locked"))
                } else if (call.method == "settings") {
                    context.startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS).apply {
                        if (context !is Activity) addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    })
                    result.success(null)
                } else {
                    val controllers = sessions.getActiveSessions(component)
                    val controller = controllers.firstOrNull { it.playbackState?.state == PlaybackState.STATE_PLAYING }
                        ?: controllers.firstOrNull()
                    when (call.method) {
                        "snapshot" -> result.success(snapshot(controller))
                        "command" -> {
                            if (controller != null && controller.packageName == call.argument<String>("app")) {
                                dispatch(controller, call.argument<String>("action"))
                            }
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                }
            } catch (_: SecurityException) {
                result.success(mapOf("status" to "permission"))
            } catch (_: RuntimeException) {
                result.error("unavailable", "음악 앱 상태를 확인하지 못했어요.", null)
            }
        }
    }

    private fun supports(c: MediaController, mask: Long) = ((c.playbackState?.actions ?: 0L) and mask) != 0L
    private fun playing(c: MediaController) = c.playbackState?.state == PlaybackState.STATE_PLAYING
    private fun toggleMask(c: MediaController) = PlaybackState.ACTION_PLAY_PAUSE or
        (if (playing(c)) PlaybackState.ACTION_PAUSE else PlaybackState.ACTION_PLAY)

    private fun snapshot(c: MediaController?): Map<String, Any?> {
        if (c == null) return mapOf("status" to "empty")
        val meta = c.metadata
        return mapOf("status" to "ready", "app" to c.packageName,
            "title" to (meta?.getString(MediaMetadata.METADATA_KEY_TITLE) ?: meta?.description?.title?.toString()),
            "artist" to (meta?.getString(MediaMetadata.METADATA_KEY_ARTIST) ?: meta?.description?.subtitle?.toString()),
            "playing" to playing(c), "toggle" to supports(c, toggleMask(c)),
            "previous" to supports(c, PlaybackState.ACTION_SKIP_TO_PREVIOUS),
            "next" to supports(c, PlaybackState.ACTION_SKIP_TO_NEXT))
    }

    private fun dispatch(c: MediaController, action: String?) {
        val transport = c.transportControls
        when (action) {
            "toggle" -> if (supports(c, toggleMask(c))) {
                if (playing(c)) transport.pause() else transport.play()
            }
            "previous" -> if (supports(c, PlaybackState.ACTION_SKIP_TO_PREVIOUS)) transport.skipToPrevious()
            "next" -> if (supports(c, PlaybackState.ACTION_SKIP_TO_NEXT)) transport.skipToNext()
        }
    }

    private fun showPrivateOnLock(): Boolean =
        context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            .getBoolean("flutter.standby_private", false)

    fun close() = channel.setMethodCallHandler(null)
}
