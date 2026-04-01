import 'dart:async';
import 'package:flutter/services.dart';

// Каналы соответствуют MainActivity.kt
const _methodChannel = MethodChannel('com.example.find_the_sign/control');
const _statusChannel = EventChannel('com.example.find_the_sign/status');
const _rssiChannel = EventChannel('com.example.find_the_sign/rssi');

/// Тонкая обёртка над нативным BleService (Android ForegroundService).
/// Вся логика BLE, вибрации и TTS живёт в BleService.kt —
/// это гарантирует работу при выключенном экране.
class BleService {
  Stream<String> get statusStream =>
      _statusChannel.receiveBroadcastStream().map((e) => e.toString());

  Stream<int> get rssiStream =>
      _rssiChannel.receiveBroadcastStream().map((e) => e as int);

  /// init() вызывается при запуске приложения — стартует фоновый сервис
  void init() {
    _methodChannel.invokeMethod('start');
  }

  /// start() вызывается при нажатии кнопки СТАРТ
  void start() {
    _methodChannel.invokeMethod('start');
  }

  /// stop() вызывается при нажатии кнопки СТОП
  void stop({bool manual = false}) {
    if (manual) {
      _methodChannel.invokeMethod('stop');
    }
    // Если не manual (потеря сигнала) — сервис сам перейдёт в режим поиска
  }

  /// triggerBeep() — отправляет команду на метку воспроизвести звук метронома (~2 сек).
  /// Команда идёт через BLE GATT Write, без постоянного сопряжения как с наушниками.
  /// Если несколько пользователей нажимают одновременно — каждый подключается
  /// независимо, ESP32 обрабатывает их последовательно.
  void triggerBeep() {
    _methodChannel.invokeMethod('beep');
  }
}