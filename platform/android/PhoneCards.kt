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

internal class PhoneCards(private val activity: Activity, engine: FlutterEngine) {
    companion object { const val CONTACT_PICK = 8250; const val CALL_PERMISSION = 8251 }
    private val channel = MethodChannel(engine.dartExecutor.binaryMessenger, "com.dudozi.teumview/phone")
    private val keyguard = activity.getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager
    private val pm = activity.packageManager
    private var picker: MethodChannel.Result? = null
    private var pendingCall: Pair<Uri, MethodChannel.Result>? = null

    init {
        channel.setMethodCallHandler { call, result ->
            try {
                if (keyguard.isKeyguardLocked) {
                    result.error("locked", "잠금을 해제해 주세요.", null)
                    return@setMethodCallHandler
                }
                val pkg = call.argument<String>("app").orEmpty()
                when (call.method) {
                    "apps" -> {
                        val intent = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
                        val apps = pm.queryIntentActivities(intent, 0)
                            .filter { it.activityInfo.exported && it.activityInfo.packageName != activity.packageName }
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
                        else { activity.startActivity(intent); result.success(null) }
                    }
                    "pickContact" -> {
                        if (picker != null) { result.error("busy","연락처 선택 중",null); return@setMethodCallHandler }
                        activity.startActivityForResult(Intent(Intent.ACTION_PICK,Phone.CONTENT_URI),CONTACT_PICK)
                        picker = result
                    }
                    "contactAction" -> {
                        val number = call.argument<String>("number").orEmpty()
                        require(number.isNotBlank() && number.length <= 120)
                        val sms = call.argument<String>("action") == "message"
                        val uri = Uri.fromParts(if(sms) "smsto" else "tel",number,null)
                        val direct = !sms && PhoneNumberUtils.stripSeparators(number).matches(Regex("[+]?[0-9]+"))
                        if(sms || !direct) {
                            activity.startActivity(Intent(if(sms) Intent.ACTION_SENDTO else Intent.ACTION_DIAL,uri))
                            result.success(null)
                        } else if(activity.checkSelfPermission(Manifest.permission.CALL_PHONE)==PackageManager.PERMISSION_GRANTED){
                            launchCall(uri,true);result.success(null)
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
                                .filter { it.packageName!=activity.packageName && it.notification.visibility!=Notification.VISIBILITY_SECRET &&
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
                        activity.startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS));result.success(null)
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
            val contact=activity.contentResolver.query(data.data!!,arrayOf(Phone.DISPLAY_NAME,Phone.NUMBER),null,null,null)?.use {
                if(it.moveToFirst()) mapOf("label" to it.getString(0),"number" to it.getString(1)) else null
            }
            result.success(contact)
        }catch(_:RuntimeException){result.error("contact","선택한 번호를 읽지 못했어요.",null)}
    }
    private fun launchCall(uri: Uri, granted: Boolean) {
        try {activity.startActivity(Intent(if(granted) Intent.ACTION_CALL else Intent.ACTION_DIAL,uri))}
        catch(_:SecurityException){activity.startActivity(Intent(Intent.ACTION_DIAL,uri))}
    }
    fun callPermissionResult(){
        val (uri,result)=pendingCall ?: return
        pendingCall=null
        try {
            if(!keyguard.isKeyguardLocked) launchCall(uri,activity.checkSelfPermission(Manifest.permission.CALL_PHONE)==PackageManager.PERMISSION_GRANTED)
            result.success(null)
        }catch(_:RuntimeException){result.error("unavailable","전화 앱을 열 수 없어요.",null)}
    }
    fun close(){
        picker?.success(null);picker=null
        pendingCall?.second?.success(null);pendingCall=null
        channel.setMethodCallHandler(null)
    }
}
