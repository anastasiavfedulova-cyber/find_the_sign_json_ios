package com.example.find_the_sign

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCallback
import android.bluetooth.BluetoothGattCharacteristic
import android.bluetooth.BluetoothProfile
import android.bluetooth.le.BluetoothLeScanner
import android.bluetooth.le.ScanCallback
import android.bluetooth.le.ScanFilter
import android.bluetooth.le.ScanResult
import android.bluetooth.le.ScanSettings
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.ParcelUuid
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.speech.tts.TextToSpeech
import android.util.Log
import androidx.core.app.NotificationCompat
import java.util.Locale
import java.util.UUID

class BleService : Service(), TextToSpeech.OnInitListener {
    companion object {
        const val TAG = "BleService"
        const val TARGET_UUID = "0FFA3FF2-E110-4A83-B3E5-983F34C038C3"
        const val SOUND_CHAR_UUID = "0FFA3FF3-E110-4A83-B3E5-983F34C038C3"
        const val ACTION_START = "com.example.find_the_sign.BLE_START"
        const val ACTION_STOP = "com.example.find_the_sign.BLE_STOP"
        const val ACTION_BEEP = "com.example.find_the_sign.BLE_BEEP"
        const val BROADCAST_STATUS = "com.example.find_the_sign.STATUS"
        const val BROADCAST_RSSI = "com.example.find_the_sign.RSSI"
        const val EXTRA_STATUS = "status"
        const val EXTRA_RSSI = "rssi"
        const val FOREGROUND_NOTIF_ID = 1
        const val ALERT_NOTIF_ID = 42
        const val FOREGROUND_CHANNEL_ID = "beavers_foreground_channel"
        const val ALERT_CHANNEL_ID = "beavers_alert_channel"
    }

    private var tts: TextToSpeech? = null
    private var ttsReady = false
    private var bluetoothLeScanner: BluetoothLeScanner? = null
    private var scanCallback: ScanCallback? = null
    private val handler = Handler(Looper.getMainLooper())
    private var isFound = false
    private var filteredRssi = -100.0
    private var lastUpdateTime = 0L
    private var isVibrating = false

    private var beaconDevice: BluetoothDevice? = null
    private var beepGatt: BluetoothGatt? = null
    private var isBeepConnecting = false

    private val watchdogRunnable = object : Runnable {
        override fun run() {
            if (!isScanning) {
                Log.d(TAG, "Watchdog: перезапуск сканирования")
                startBleScan()
            }
            handler.postDelayed(this, 15_000)
        }
    }

    private val timeoutRunnable = object : Runnable {
        override fun run() {
            val now = System.currentTimeMillis()
            if (isFound && (now - lastUpdateTime) > 5_000) {
                Log.d(TAG, "Timeout: сигнал потерян")
                isFound = false
                isVibrating = false
                filteredRssi = -100.0
                cancelVibration()
                cancelAlertNotification()
                speak("Сигнал потерян. Продолжаю поиск.")
                sendStatus("Поиск знака...")
                sendRssi(-100)
                updateForegroundNotification("Поиск активен", "Сканирую...")
            }
            handler.postDelayed(this, 1_000)
        }
    }

    private var isScanning = false

    override fun onCreate() {
        super.onCreate()
        createNotificationChannels()
        tts = TextToSpeech(this, this)
        Log.d(TAG, "BleService создан")
    }

    override fun onInit(status: Int) {
        if (status == TextToSpeech.SUCCESS) {
            val result = tts?.setLanguage(Locale("ru", "RU"))
            ttsReady = result != TextToSpeech.LANG_MISSING_DATA &&
                    result != TextToSpeech.LANG_NOT_SUPPORTED
            Log.d(TAG, "TTS инициализирован: $ttsReady")
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        Log.d(TAG, "onStartCommand: ${intent?.action}")
        when (intent?.action) {
            ACTION_STOP -> {
                stopSelf()
                return START_NOT_STICKY
            }
            ACTION_BEEP -> {
                triggerBeep()
                return START_STICKY
            }
            else -> {
                startForeground(FOREGROUND_NOTIF_ID, buildForegroundNotification("Поиск активен", "Сканирую..."))
                startBleScan()
                handler.post(watchdogRunnable)
                handler.post(timeoutRunnable)
            }
        }
        return START_STICKY
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onDestroy() {
        Log.d(TAG, "BleService уничтожен")
        handler.removeCallbacksAndMessages(null)
        stopBleScan()
        cancelVibration()
        cancelAlertNotification()
        disconnectBeep()
        tts?.stop()
        tts?.shutdown()
        sendStatus("Остановлено")
        super.onDestroy()
    }

    private fun startBleScan() {
        val adapter = BluetoothAdapter.getDefaultAdapter()
        if (adapter == null || !adapter.isEnabled) {
            Log.w(TAG, "Bluetooth выключен")
            sendStatus("Включите Bluetooth")
            return
        }
        bluetoothLeScanner = adapter.bluetoothLeScanner
        if (bluetoothLeScanner == null) {
            Log.w(TAG, "BluetoothLeScanner недоступен")
            return
        }
        val filter = ScanFilter.Builder()
            .setServiceUuid(ParcelUuid(UUID.fromString(TARGET_UUID)))
            .build()
        val settings = ScanSettings.Builder()
            .setScanMode(ScanSettings.SCAN_MODE_LOW_LATENCY)
            .setCallbackType(ScanSettings.CALLBACK_TYPE_ALL_MATCHES)
            .build()
        scanCallback = object : ScanCallback() {
            override fun onScanResult(callbackType: Int, result: ScanResult) {
                handleScanResult(result)
            }
            override fun onBatchScanResults(results: List<ScanResult>) {
                results.forEach { handleScanResult(it) }
            }
            override fun onScanFailed(errorCode: Int) {
                Log.e(TAG, "Сканирование не удалось: $errorCode")
                isScanning = false
            }
        }
        try {
            bluetoothLeScanner?.startScan(listOf(filter), settings, scanCallback!!)
            isScanning = true
            Log.d(TAG, "Сканирование запущено")
        } catch (e: Exception) {
            Log.e(TAG, "Ошибка запуска сканирования: $e")
            isScanning = false
        }
    }

    private fun stopBleScan() {
        try {
            scanCallback?.let { bluetoothLeScanner?.stopScan(it) }
        } catch (_: Exception) {}
        isScanning = false
        scanCallback = null
        Log.d(TAG, "Сканирование остановлено")
    }

    private fun handleScanResult(result: ScanResult) {
        lastUpdateTime = System.currentTimeMillis()
        val rssi = result.rssi
        Log.d(TAG, "Метка найдена RSSI=$rssi")

        beaconDevice = result.device

        if (rssi < -75) return

        if (!isFound) {
            isFound = true
            filteredRssi = rssi.toDouble()
            sendStatus("Знак обнаружен")
            sendRssi(rssi)
            updateForegroundNotification("Знак обнаружен!", "Перекрёсток Орджоникидзе / Уральских Рабочих")
            showAlertNotification("Знак обнаружен!", "Перекрёсток Орджоникидзе / Уральских Рабочих")
            speak("Знак обнаружен. Перекресток проспекта Орджоникидзе, Уральских Рабочих, Ломоносова")
            startVibrationLoop()
        } else {
            filteredRssi = filteredRssi * 0.55 + rssi * 0.44
            sendRssi(filteredRssi.toInt())
            sendStatus("Знак обнаружен")
        }
    }

    fun triggerBeep() {
        Log.d(TAG, "triggerBeep() вызван")

        if (isBeepConnecting) {
            Log.d(TAG, "Уже подключаемся — игнорируем")
            return
        }

        val device = beaconDevice
        if (device == null) {
            Log.w(TAG, "Маяк не найден")
            sendStatus("Поднесите ближе к знаку")
            handler.postDelayed({ sendStatus(if (isFound) "Знак обнаружен" else "Поиск знака...") }, 3000)
            return
        }

        isBeepConnecting = true
        Log.d(TAG, "Подключаемся: ${device.address}")

        try {
            beepGatt = device.connectGatt(this, false, object : BluetoothGattCallback() {
                override fun onConnectionStateChange(gatt: BluetoothGatt, status: Int, newState: Int) {
                    when (newState) {
                        BluetoothProfile.STATE_CONNECTED -> {
                            Log.d(TAG, "GATT подключён")
                            gatt.discoverServices()
                        }
                        BluetoothProfile.STATE_DISCONNECTED -> {
                            Log.d(TAG, "GATT отключён")
                            isBeepConnecting = false
                            beepGatt = null
                        }
                    }
                }

                override fun onServicesDiscovered(gatt: BluetoothGatt, status: Int) {
                    if (status != BluetoothGatt.GATT_SUCCESS) {
                        Log.e(TAG, "Ошибка сервисов: $status")
                        disconnectBeep()
                        return
                    }
                    val service = gatt.getService(UUID.fromString(TARGET_UUID))
                    if (service == null) {
                        Log.e(TAG, "Сервис не найден")
                        disconnectBeep()
                        return
                    }
                    val characteristic = service.getCharacteristic(UUID.fromString(SOUND_CHAR_UUID))
                    if (characteristic == null) {
                        Log.e(TAG, "Характеристика не найдена")
                        disconnectBeep()
                        return
                    }

                    characteristic.value = byteArrayOf(0x01)
                    characteristic.writeType = BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT
                    val ok = gatt.writeCharacteristic(characteristic)
                    Log.d(TAG, "Запись команды: $ok")
                }

                override fun onCharacteristicWrite(
                    gatt: BluetoothGatt,
                    characteristic: BluetoothGattCharacteristic,
                    status: Int
                ) {
                    Log.d(TAG, "Запись подтверждена: $status")
                    handler.postDelayed({ disconnectBeep() }, 1000)
                }
            })
        } catch (e: Exception) {
            Log.e(TAG, "Ошибка GATT: $e")
            isBeepConnecting = false
        }
    }

    private fun disconnectBeep() {
        try {
            beepGatt?.disconnect()
            beepGatt?.close()
        } catch (_: Exception) {}
        beepGatt = null
        isBeepConnecting = false
    }

    private fun startVibrationLoop() {
        if (isVibrating) return
        isVibrating = true
        scheduleVibration()
    }

    private fun scheduleVibration() {
        if (!isFound || !isVibrating) {
            isVibrating = false
            return
        }
        val rssiClamped = filteredRssi.coerceIn(-75.0, -30.0)
        val proximity = (rssiClamped - (-75.0)) / (-30.0 - (-75.0))
        val interval = (1000 - proximity * 920).toLong().coerceIn(80, 1000)
        val duration = (80 + proximity * 120).toLong().coerceIn(80, 200)
        Log.d(TAG, "Вибрация: rssi=${filteredRssi.toInt()} prox=${"%.2f".format(proximity)} int=${interval}мс dur=${duration}мс")
        vibrate(duration)
        handler.postDelayed({ scheduleVibration() }, interval)
    }

    private fun vibrate(duration: Long) {
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                val vm = getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as VibratorManager
                vm.defaultVibrator.vibrate(
                    VibrationEffect.createOneShot(duration, VibrationEffect.DEFAULT_AMPLITUDE)
                )
            } else {
                @Suppress("DEPRECATION")
                val v = getSystemService(Context.VIBRATOR_SERVICE) as Vibrator
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    v.vibrate(VibrationEffect.createOneShot(duration, VibrationEffect.DEFAULT_AMPLITUDE))
                } else {
                    @Suppress("DEPRECATION")
                    v.vibrate(duration)
                }
            }
        } catch (e: Exception) {
            Log.e(TAG, "Ошибка вибрации: $e")
        }
    }

    private fun cancelVibration() {
        isVibrating = false
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                val vm = getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as VibratorManager
                vm.defaultVibrator.cancel()
            } else {
                @Suppress("DEPRECATION")
                val v = getSystemService(Context.VIBRATOR_SERVICE) as Vibrator
                v.cancel()
            }
        } catch (_: Exception) {}
    }

    private fun speak(text: String) {
        if (ttsReady) {
            tts?.speak(text, TextToSpeech.QUEUE_FLUSH, null, "beavers_tts")
        } else {
            Log.w(TAG, "TTS не готов, откладываем: $text")
            handler.postDelayed({ speak(text) }, 500)
        }
    }

    private fun buildForegroundNotification(title: String, text: String) =
        NotificationCompat.Builder(this, FOREGROUND_CHANNEL_ID)
            .setSmallIcon(android.R.drawable.ic_dialog_info)
            .setContentTitle(title)
            .setContentText(text)
            .setPriority(NotificationCompat.PRIORITY_MAX)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setOngoing(true)
            .setContentIntent(mainPendingIntent())
            .build()

    private fun updateForegroundNotification(title: String, text: String) {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        nm.notify(FOREGROUND_NOTIF_ID, buildForegroundNotification(title, text))
    }

    private fun showAlertNotification(title: String, body: String) {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val notification = NotificationCompat.Builder(this, ALERT_CHANNEL_ID)
            .setSmallIcon(android.R.drawable.ic_dialog_info)
            .setContentTitle(title)
            .setContentText(body)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setCategory(NotificationCompat.CATEGORY_MESSAGE)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setContentIntent(mainPendingIntent())
            .setAutoCancel(false)
            .build()
        nm.notify(ALERT_NOTIF_ID, notification)
    }

    private fun cancelAlertNotification() {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        nm.cancel(ALERT_NOTIF_ID)
    }

    private fun mainPendingIntent(): PendingIntent {
        val intent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP
        }
        return PendingIntent.getActivity(
            this, 0, intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
    }

    private fun createNotificationChannels() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            NotificationChannel(
                FOREGROUND_CHANNEL_ID,
                "Бобры: Поиск знаков",
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = "Постоянное уведомление фонового сервиса поиска"
                setShowBadge(false)
            }.also { nm.createNotificationChannel(it) }
            NotificationChannel(
                ALERT_CHANNEL_ID,
                "Бобры: Оповещения",
                NotificationManager.IMPORTANCE_HIGH
            ).apply {
                description = "Оповещение при обнаружении тактильного знака"
                lockscreenVisibility = NotificationCompat.VISIBILITY_PUBLIC
                enableVibration(false)
            }.also { nm.createNotificationChannel(it) }
        }
    }

    private fun sendStatus(status: String) {
        val intent = Intent(BROADCAST_STATUS).apply {
            putExtra(EXTRA_STATUS, status)
            setPackage(packageName)
        }
        sendBroadcast(intent)
    }

    private fun sendRssi(rssi: Int) {
        val intent = Intent(BROADCAST_RSSI).apply {
            putExtra(EXTRA_RSSI, rssi)
            setPackage(packageName)
        }
        sendBroadcast(intent)
    }
}