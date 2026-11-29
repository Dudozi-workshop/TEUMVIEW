package com.dudozi.teumview

import android.Manifest
import android.app.Activity
import android.content.ContentUris
import android.content.Context
import android.content.pm.PackageManager
import android.os.Handler
import android.os.Looper
import android.provider.CalendarContract.Calendars
import android.provider.CalendarContract.Instances
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

class DeviceCalendars(private val context: Context, engine: FlutterEngine) {
    companion object { const val REQUEST = 7041 }
    private val channel = MethodChannel(engine.dartExecutor.binaryMessenger, "com.dudozi.teumview/calendar")
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var pending: MethodChannel.Result? = null

    private fun allowed() = context.checkSelfPermission(Manifest.permission.READ_CALENDAR) == PackageManager.PERMISSION_GRANTED

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "allowed" -> result.success(allowed())
                "request" -> {
                    if (allowed()) result.success(true)
                    else if (context !is Activity || pending != null) result.success(false)
                    else {
                        pending = result
                        context.requestPermissions(arrayOf(Manifest.permission.READ_CALENDAR), REQUEST)
                    }
                }
                "list", "events" -> {
                    val ids = call.argument<List<String>>("ids").orEmpty()
                    val from = call.argument<Number>("from")?.toLong() ?: 0L
                    val until = call.argument<Number>("until")?.toLong() ?: 0L
                    worker.execute {
                        try {
                            if (!allowed()) throw SecurityException()
                            val calendars = list()
                            val data = if (call.method == "list") calendars else {
                                val selected = calendars.map { it.getValue("id") }.intersect(ids.toSet())
                                events(selected, from, until)
                            }
                            main.post { result.success(data) }
                        } catch (_: SecurityException) {
                            main.post { result.error("permission", "Calendar permission required", null) }
                        } catch (_: Exception) {
                            main.post { result.error("unavailable", "Calendar provider unavailable", null) }
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }
    private fun list(): List<Map<String,String>> {
        val rows = mutableListOf<Map<String,String>>()
        context.contentResolver.query(Calendars.CONTENT_URI, arrayOf(Calendars._ID, Calendars.CALENDAR_DISPLAY_NAME),
            "${Calendars.ACCOUNT_TYPE} = ?",arrayOf("com.google"), Calendars.CALENDAR_DISPLAY_NAME)?.use { c ->
            while (c.moveToNext()) rows.add(mapOf("id" to c.getLong(0).toString(), "label" to (c.getString(1) ?: "Google Calendar")))
        }
        return rows
    }
    private fun events(ids: Set<String>, from: Long, until: Long): List<Map<String,Any>> {
        val rows = mutableListOf<Map<String,Any>>()
        if (ids.isEmpty() || from >= until) return rows
        val uri = Instances.CONTENT_URI.buildUpon()
        ContentUris.appendId(uri, from)
        ContentUris.appendId(uri, until)
        val columns = arrayOf(Instances.EVENT_ID, Instances.CALENDAR_ID, Instances.TITLE, Instances.BEGIN, Instances.END, Instances.ALL_DAY)
        context.contentResolver.query(uri.build(), columns,
            "${Instances.CALENDAR_ID} IN (${ids.joinToString(",") { "?" }})", ids.toTypedArray(), Instances.BEGIN + " ASC")?.use { c ->
            while (rows.size < 1000 && c.moveToNext()) rows.add(mapOf("id" to c.getLong(0).toString(),
                "calendarId" to c.getLong(1).toString(), "title" to (c.getString(2) ?: "제목 없음"),
                "begin" to c.getLong(3), "end" to c.getLong(4), "allDay" to (c.getInt(5) != 0)))
        }
        return rows
    }
    fun permissionResult() { pending?.success(allowed()); pending = null }
    fun close() {
        channel.setMethodCallHandler(null)
        pending?.success(false)
        pending = null
        worker.shutdown()
    }
}
