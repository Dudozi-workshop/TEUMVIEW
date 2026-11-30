package com.dudozi.teumview

import android.Manifest
import android.app.Activity
import android.app.KeyguardManager
import android.bluetooth.*
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.UUID

/** Lists existing links without scanning or pairing. All mutable state belongs to the main thread. */
internal class AccessoryBattery(private val activity: Activity, engine: FlutterEngine) {
    companion object {
        const val REQUEST = 8164
        private val SERVICE = UUID.fromString("0000180f-0000-1000-8000-00805f9b34fb")
        private val LEVEL = UUID.fromString("00002a19-0000-1000-8000-00805f9b34fb")
    }

    private val manager = activity.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
    private val handler = Handler(Looper.getMainLooper())
    private val channel = MethodChannel(engine.dartExecutor.binaryMessenger, "com.dudozi.teumview/accessoryBattery")
    private var permission: MethodChannel.Result? = null
    private val snapshots = mutableSetOf<Snapshot>()
    private val reads = mutableMapOf<String, LevelRead>()

    init {
        channel.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "devices" -> {
                        val status = status()
                        if (status == "ready") Snapshot(result).start()
                        else result.success(mapOf("status" to status))
                    }
                    "level" -> readLevel(call.argument<String>("id"), result)
                    "allow" -> {
                        if (Build.VERSION.SDK_INT >= 31 && status() == "permission" && permission == null) {
                            permission = result
                            activity.requestPermissions(arrayOf(Manifest.permission.BLUETOOTH_CONNECT), REQUEST)
                        } else result.success(allowed())
                    }
                    else -> result.notImplemented()
                }
            } catch (exception: RuntimeException) {
                if (permission === result) permission = null
                result.error("unavailable", "연결 기기를 확인할 수 없어요.", null)
            }
        }
    }

    private fun allowed() = Build.VERSION.SDK_INT < 31 ||
        activity.checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) == PackageManager.PERMISSION_GRANTED

    private fun status(): String {
        val lock = activity.getSystemService(Context.KEYGUARD_SERVICE) as? KeyguardManager
        return when {
            lock?.isKeyguardLocked != false -> "locked"
            manager?.adapter == null -> "unsupported"
            !allowed() -> "permission"
            manager?.adapter?.isEnabled == true -> "ready"
            else -> "off"
        }
    }

    fun permissionResult() {
        permission?.success(allowed())
        permission = null
    }

    fun close() {
        channel.setMethodCallHandler(null)
        snapshots.toList().forEach { it.finish(false) }
        reads.values.toList().forEach { it.finish(null) }
        permission?.success(false)
        permission = null
    }

    private inner class Snapshot(val result: MethodChannel.Result) : BluetoothProfile.ServiceListener {
        val items = linkedMapOf<String, Map<String, Any?>>()
        val pending = mutableSetOf(BluetoothProfile.HEADSET, BluetoothProfile.A2DP)
        val timeout = Runnable { finish(false) }
        var partial = false
        var done = false
        val adapter = requireNotNull(manager?.adapter)

        fun add(device: BluetoothDevice, gatt: Boolean) {
            val id = device.address
            val readable = items[id]?.get("readable") == true || (gatt && device.bondState == BluetoothDevice.BOND_BONDED)
            items[id] = mapOf("id" to id, "name" to device.name, "readable" to readable)
        }
        fun start() {
            snapshots.add(this)
            try {
                manager!!.getConnectedDevices(BluetoothProfile.GATT).forEach { add(it, true) }
                if (Build.VERSION.SDK_INT >= 33 && adapter.isLeAudioSupported == BluetoothStatusCodes.FEATURE_SUPPORTED)
                    pending.add(BluetoothProfile.LE_AUDIO)
                for (profile in pending.toList()) {
                    if (!adapter.getProfileProxy(activity, this, profile)) pending.remove(profile)
                }
                if (pending.isEmpty()) finish(true) else handler.postDelayed(timeout, 2500)
            } catch (exception: RuntimeException) { finish(false) }
        }
        override fun onServiceConnected(profile: Int, proxy: BluetoothProfile) {
            try {
                if (!done) proxy.connectedDevices.forEach { add(it, false) }
            } catch (exception: RuntimeException) { partial = true }
            finally {
                runCatching { adapter.closeProfileProxy(profile, proxy) }
                settle(profile)
            }
        }
        override fun onServiceDisconnected(profile: Int) { partial = true; settle(profile) }
        fun settle(profile: Int) { if (pending.remove(profile) && pending.isEmpty()) finish(!partial) }

        fun finish(complete: Boolean) {
            if (done) return
            done = true
            handler.removeCallbacks(timeout)
            snapshots.remove(this)
            val state = runCatching { status() }.getOrDefault("unavailable")
            result.success(mapOf("status" to (if (state == "ready" && !complete) "partial" else state),
                "items" to (if (state == "ready") items.values.toList() else emptyList())))
        }
    }

    private fun readLevel(id: String?, result: MethodChannel.Result) {
        val device = if (status() == "ready") manager!!.getConnectedDevices(BluetoothProfile.GATT)
            .firstOrNull { it.address == id && it.bondState == BluetoothDevice.BOND_BONDED } else null
        if (device == null) { result.success(null); return }
        val existing = reads[device.address]
        if (existing != null) { existing.waiters.add(result); return }
        val read = LevelRead(device, result)
        reads[device.address] = read
        read.start()
    }

    private inner class LevelRead(val device: BluetoothDevice, first: MethodChannel.Result) : BluetoothGattCallback() {
        val waiters = mutableListOf(first)
        val id = device.address
        var gatt: BluetoothGatt? = null
        var done = false
        val timeout = Runnable { finish(null) }
        fun start() {
            try {
                gatt = device.connectGatt(activity, false, this, BluetoothDevice.TRANSPORT_LE)
                if (gatt == null) finish(null) else handler.postDelayed(timeout, 5500)
            } catch (exception: RuntimeException) { finish(null) }
        }
        override fun onConnectionStateChange(g: BluetoothGatt, status: Int, state: Int) {
            handler.post {
                if (done) return@post
                if (status != BluetoothGatt.GATT_SUCCESS || state == BluetoothProfile.STATE_DISCONNECTED ||
                    (state == BluetoothProfile.STATE_CONNECTED && !runCatching { g.discoverServices() }.getOrDefault(false))) finish(null)
            }
        }
        override fun onServicesDiscovered(g: BluetoothGatt, status: Int) {
            handler.post {
                if (done) return@post
                val started = status == BluetoothGatt.GATT_SUCCESS && runCatching {
                    val level = g.getService(SERVICE)?.getCharacteristic(LEVEL)
                    level != null && (level.properties and BluetoothGattCharacteristic.PROPERTY_READ) != 0 && g.readCharacteristic(level)
                }.getOrDefault(false)
                if (!started) finish(null)
            }
        }
        @Deprecated("Used by Android before API 33")
        override fun onCharacteristicRead(g: BluetoothGatt, c: BluetoothGattCharacteristic, status: Int) {
            if (c.uuid == LEVEL) received(status, c.value)
        }
        override fun onCharacteristicRead(g: BluetoothGatt, c: BluetoothGattCharacteristic, bytes: ByteArray, status: Int) {
            if (c.uuid == LEVEL) received(status, bytes)
        }
        fun received(status: Int, bytes: ByteArray?) {
            val n = bytes?.singleOrNull()?.toInt()?.and(255)
            handler.post { finish(n?.takeIf { status == BluetoothGatt.GATT_SUCCESS && it in 0..100 }) }
        }
        fun finish(level: Int?) {
            if (done) return
            done = true
            handler.removeCallbacks(timeout)
            reads.remove(id)
            runCatching { gatt?.close() }
            waiters.forEach { it.success(level) }
            waiters.clear()
        }
    }
}
