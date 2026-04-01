package com.example.find_the_sign

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import android.os.Bundle
import android.os.PowerManager
import android.provider.Settings
import android.net.Uri
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {

    private val METHOD_CHANNEL = "com.example.find_the_sign/control"
    private val STATUS_EVENT_CHANNEL = "com.example.find_the_sign/status"
    private val RSSI_EVENT_CHANNEL = "com.example.find_the_sign/rssi"

    private var statusEventSink: EventChannel.EventSink? = null
    private var rssiEventSink: EventChannel.EventSink? = null

    private val statusReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            val status = intent.getStringExtra(BleService.EXTRA_STATUS) ?: return
            runOnUiThread { statusEventSink?.success(status) }
        }
    }

    private val rssiReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            val rssi = intent.getIntExtra(BleService.EXTRA_RSSI, -100)
            runOnUiThread { rssiEventSink?.success(rssi) }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setLockScreenFlags()
        requestBatteryOptimizationExemption()

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(statusReceiver, IntentFilter(BleService.BROADCAST_STATUS), RECEIVER_NOT_EXPORTED)
            registerReceiver(rssiReceiver, IntentFilter(BleService.BROADCAST_RSSI), RECEIVER_NOT_EXPORTED)
        } else {
            registerReceiver(statusReceiver, IntentFilter(BleService.BROADCAST_STATUS))
            registerReceiver(rssiReceiver, IntentFilter(BleService.BROADCAST_RSSI))
        }
    }

    override fun onDestroy() {
        unregisterReceiver(statusReceiver)
        unregisterReceiver(rssiReceiver)
        super.onDestroy()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, METHOD_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "start" -> {
                        startBleService()
                        result.success(null)
                    }
                    "stop" -> {
                        stopBleService()
                        result.success(null)
                    }
                    "beep" -> {
                        sendBeepCommand()
                        result.success(null)
                    }
                    "isRunning" -> {
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, STATUS_EVENT_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                    statusEventSink = events
                }
                override fun onCancel(arguments: Any?) {
                    statusEventSink = null
                }
            })

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, RSSI_EVENT_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                    rssiEventSink = events
                }
                override fun onCancel(arguments: Any?) {
                    rssiEventSink = null
                }
            })
    }

    private fun startBleService() {
        val intent = Intent(this, BleService::class.java).apply {
            action = BleService.ACTION_START
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            startForegroundService(intent)
        } else {
            startService(intent)
        }
    }

    private fun stopBleService() {
        val intent = Intent(this, BleService::class.java).apply {
            action = BleService.ACTION_STOP
        }
        startService(intent)
    }

    private fun sendBeepCommand() {
        val intent = Intent(this, BleService::class.java).apply {
            action = BleService.ACTION_BEEP
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            startForegroundService(intent)
        } else {
            startService(intent)
        }
    }

    private fun setLockScreenFlags() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            setShowWhenLocked(true)
            setTurnScreenOn(true)
        } else {
            @Suppress("DEPRECATION")
            window.addFlags(
                WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                        WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON or
                        WindowManager.LayoutParams.FLAG_DISMISS_KEYGUARD
            )
        }
    }

    private fun requestBatteryOptimizationExemption() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
            if (!pm.isIgnoringBatteryOptimizations(packageName)) {
                val intent = Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS).apply {
                    data = Uri.parse("package:$packageName")
                }
                try { startActivity(intent) } catch (_: Exception) {}
            }
        }
    }
}