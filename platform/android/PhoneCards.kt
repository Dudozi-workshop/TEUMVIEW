package com.dudozi.teumview

import android.Manifest
import android.app.Activity
import android.app.KeyguardManager
import android.app.Notification
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.net.Uri
import android.provider.ContactsContract.CommonDataKinds.Phone
import android.provider.Settings
import android.telephony.PhoneNumberUtils
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream

// Context-based (not Activity) so PanelDreamService can bind the
// same channel: the standby/dream surface polls "alerts" for real
// notification data. Activity-only operations (contact picker,
// call-permission request) stay guarded to the app surface; the
// dream is non-interactive and never calls them.
internal class PhoneCards(private val context: Context, engine: FlutterEngine) {
    companion object { const val CONTACT_PICK = 8250; const val CALL_PERMISSION = 8251 }
    private val activity: Activity? = context as? Activity
    private val channel = MethodChannel(engine.dartExecutor.binaryMessenger, "com.dudozi.teumview/phone")
    private val keyguard = context.getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager
    private val pm = context.packageManager

    private fun showPrivateOnLock(): Boolean =
        context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            .getBoolean("flutter.standby_private", false)

    private fun startFromHere(intent: Intent) {
        if (activity == null) intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        context.startActivity(intent)
    }
    private var picker: MethodChannel.Result? = null
    private var pendingCall: Pair<Uri, MethodChannel.Result>? = null

    init {
        channel.setMethodCallHandler { call, result ->
            try {
                if (keyguard.isKeyguardLocked && !showPrivateOnLock()) {
                    // Lock masking: no notification/contact data while
                    // locked, unless the user opted to show private
                    // content on the lock/standby screen.
                    result.error("locked", "잠금을 해제해 주세요.", null)
                    return@setMethodCallHandler
                }
                val pkg = call.argument<String>("app").orEmpty()
                when (call.method) {
                    "apps" -> {
                        val intent = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
                        val apps = pm.queryIntentActivities(intent, 0)
                            .filter { it.activityInfo.exported && it.activityInfo.packageName != context.packageName }
                            .distinctBy { it.activityInfo.packageName }
                            .map { mapOf("app" to it.activityInfo.packageName, "label" to it.loadLabel(pm).toString()) }
                            .sortedBy { it["label"] }
                        result.success(apps)
                    }
                    "icon" -> {
                        val drawable = pm.getApplicationIcon(pkg)
                        val bitmap = Bitmap.createBitmap(72,72,Bitmap.Config.ARGB_8888)
                        drawable.setBounds(0,0,72,72)
                        drawable.draw(Canvas(bitmap))
                        val bytes = ByteArrayOutputStream()
                        bitmap.compress(Bitmap.CompressFormat.PNG,100,bytes)
                        result.success(bytes.toByteArray())
                    }
                    "launch" -> {
                        val intent = pm.getLaunchIntentForPackage(pkg)
                        if (intent == null) result.error("missing","앱을 다시 지정해 주세요.",null)
                        else { startFromHere(intent); result.success(null) }
                    }
                    "openUrl" -> {
                        val url = call.argument<String>("url").orEmpty()
                        val uri = Uri.parse(url)
                        if ((uri.scheme != "http" && uri.scheme != "https") || uri.host.isNullOrBlank()) {
                            result.error("invalid", "http/https 주소만 열 수 있어요.", null)
                        } else {
                            startFromHere(Intent(Intent.ACTION_VIEW, uri))
                            result.success(null)
                        }
                    }
                    "pickContact" -> {
                        val host = activity
                        if (host == null) { result.error("unavailable","앱에서 연락처를 골라 주세요.",null); return@setMethodCallHandler }
                        if (picker != null) { result.error("busy","연락처 선택 중",null); return@setMethodCallHandler }
                        host.startActivityForResult(Intent(Intent.ACTION_PICK,Phone.CONTENT_URI),CONTACT_PICK)
                        picker = result
                    }
                    "contactAction" -> {
                        val number = call.argument<String>("number").orEmpty()
                        require(number.isNotBlank() && number.length <= 120)
                        val sms = call.argument<String>("action") == "message"
                        val uri = Uri.fromParts(if(sms) "smsto" else "tel",number,null)
                        val direct = !sms && PhoneNumberUtils.stripSeparators(number).matches(Regex("[+]?[0-9]+"))
                        if(sms || !direct) {
                            startFromHere(Intent(if(sms) Intent.ACTION_SENDTO else Intent.ACTION_DIAL,uri))
                            result.success(null)
                        } else if(context.checkSelfPermission(Manifest.permission.CALL_PHONE)==PackageManager.PERMISSION_GRANTED){
                            launchCall(uri,true);result.success(null)
                        } else if(activity==null){
                            // No activity to ask permission from (dream):
                            // fall back to the dialer, never a direct call.
                            startFromHere(Intent(Intent.ACTION_DIAL,uri))
                            result.success(null)
                        } else if(pendingCall==null){
                            activity.requestPermissions(arrayOf(Manifest.permission.CALL_PHONE),CALL_PERMISSION)
                            pendingCall=uri to result
                        } else result.error("busy","통화 권한 확인 중",null)
                    }
                    "alerts" -> {
                        val listener=DashboardMediaAccess.connected
                        if(listener==null) result.success(mapOf("status" to "permission"))
                        else {
                            val previews=call.argument<Boolean>("preview")==true
                            val rows=listener.activeNotifications.orEmpty().asSequence()
                                .filter { it.packageName!=context.packageName && it.notification.visibility!=Notification.VISIBILITY_SECRET &&
                                    it.notification.flags and Notification.FLAG_GROUP_SUMMARY == 0 }
                                .sortedByDescending { it.postTime }.take(32)
                                .map { n ->
                                    val p=n.packageName
                                    val label=runCatching { pm.getApplicationLabel(pm.getApplicationInfo(p,0)).toString() }.getOrDefault(p)
                                    mapOf("app" to p,"label" to label,"text" to if(previews)
                                        (n.notification.extras.getCharSequence(Notification.EXTRA_TEXT) ?:
                                         n.notification.extras.getCharSequence(Notification.EXTRA_TITLE))?.toString()?.take(120) else null)
                                }.toList()
                            result.success(mapOf("status" to "ready","rows" to rows))
                        }
                    }
                    "alertSettings" -> {
                        startFromHere(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS));result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (_: Exception) {
                result.error("unavailable","기능을 열 수 없어요. 설정을 확인해 주세요.",null)
            }
        }
    }

    fun contactResult(code: Int, data: Intent?) {
        val result=picker ?: return
        picker=null
        if(code!=Activity.RESULT_OK || data?.data==null || keyguard.isKeyguardLocked) { result.success(null);return }
        try{
            val contact=context.contentResolver.query(data.data!!,arrayOf(Phone.DISPLAY_NAME,Phone.NUMBER),null,null,null)?.use {
                if(it.moveToFirst()) mapOf("label" to it.getString(0),"number" to it.getString(1)) else null
            }
            result.success(contact)
        }catch(_:RuntimeException){result.error("contact","선택한 번호를 읽지 못했어요.",null)}
    }
    private fun launchCall(uri: Uri, granted: Boolean) {
        try {startFromHere(Intent(if(granted) Intent.ACTION_CALL else Intent.ACTION_DIAL,uri))}
        catch(_:SecurityException){startFromHere(Intent(Intent.ACTION_DIAL,uri))}
    }
    fun callPermissionResult(){
        val (uri,result)=pendingCall ?: return
        pendingCall=null
        try {
            if(!keyguard.isKeyguardLocked) launchCall(uri,context.checkSelfPermission(Manifest.permission.CALL_PHONE)==PackageManager.PERMISSION_GRANTED)
            result.success(null)
        }catch(_:RuntimeException){result.error("unavailable","전화 앱을 열 수 없어요.",null)}
    }
    fun close(){
        picker?.success(null);picker=null
        pendingCall?.second?.success(null);pendingCall=null
        channel.setMethodCallHandler(null)
    }
}
