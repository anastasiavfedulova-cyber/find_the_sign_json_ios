import 'dart:async';
import 'dart:io'; // 🚨 ДОБАВЛЕНО: Для проверки платформы (iOS/Android)
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'ble_service.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Бобры: Поиск знака',
      theme: ThemeData(primarySwatch: Colors.orange),
      home: const HomeScreen(),
    );
  }
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final BleService _bleService = BleService();

  String _status = 'Инициализация...';
  int _rssi = -100;
  bool _isRunning = false;
  bool _beepPressed = false;

  StreamSubscription<String>? _statusSub;
  StreamSubscription<int>? _rssiSub;

  @override
  void initState() {
    super.initState();
    _statusSub = _bleService.statusStream.listen((s) {
      setState(() {
        _status = s;
        if (s == 'Остановлено') _isRunning = false;
      });
    });
    _rssiSub = _bleService.rssiStream.listen((r) => setState(() => _rssi = r));
    _initApp();
  }

  Future<void> _initApp() async {
    await _requestPermissions();
    _bleService.init();
    setState(() => _isRunning = true);
  }

  // 🚨 ИСПРАВЛЕНО: Разделяем логику запроса прав для Android и iOS
  Future<void> _requestPermissions() async {
    if (Platform.isAndroid) {
      // Для Android оставляем полный набор разрешений
      await [
        Permission.location,
        Permission.bluetoothScan,
        Permission.bluetoothConnect,
        Permission.notification,
      ].request();
    } else if (Platform.isIOS) {
      // Для iOS запрашиваем только базовый Bluetooth и уведомления.
      // Location в iOS не требуется для BLE сканирования.
      await Permission.bluetooth.request();
      await Permission.notification.request();
    }
  }

  void _onStart() {
    _bleService.start();
    setState(() => _isRunning = true);
  }

  void _onStop() {
    _bleService.stop(manual: true);
    setState(() => _isRunning = false);
  }

  /// ✅ С ПРОВЕРКОЙ СТАТУСА
  void _onBeep() {
    // Проверка: знак должен быть обнаружен
    if (!_status.contains('обнаружен')) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Сначала обнаружьте знак! (статус: $_status)'),
          backgroundColor: Colors.orange,
          duration: const Duration(seconds: 3),
        ),
      );
      return;
    }
    _bleService.triggerBeep();
    setState(() => _beepPressed = true);
    Future.delayed(const Duration(milliseconds: 300), () {
      if (mounted) setState(() => _beepPressed = false);
    });
  }

  @override
  void dispose() {
    _statusSub?.cancel();
    _rssiSub?.cancel();
    super.dispose();
  }

  Color get _rssiColor {
    if (!_status.contains('обнаружен')) return Colors.black;
    return _rssi > -60 ? Colors.green : Colors.orange;
  }

  Color get _statusColor {
    if (_status.contains('обнаружен')) return Colors.green.shade700;
    if (_status.contains('потерян')) return Colors.orange.shade700;
    return Colors.black54;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Column(
        children: [
          Expanded(
            flex: 35,
            child: GestureDetector(
              onTap: _isRunning ? null : _onStart,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 300),
                width: double.infinity,
                color: _isRunning
                    ? const Color(0xFF4CAF50).withOpacity(0.4)
                    : const Color(0xFF1B5E20),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.play_arrow_rounded,
                      color: _isRunning ? Colors.white38 : Colors.white,
                      size: 72,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'СТАРТ',
                      style: TextStyle(
                        fontSize: 36,
                        fontWeight: FontWeight.bold,
                        color: _isRunning ? Colors.white38 : Colors.white,
                        letterSpacing: 6,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Expanded(
            flex: 30,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _onBeep,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                width: double.infinity,
                color: _beepPressed
                    ? const Color(0xFFE65100)
                    : const Color(0xFFFF6F00),
                child: Stack(
                  children: [
                    Center(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.volume_up_rounded,
                            color: Colors.white.withOpacity(_beepPressed ? 0.7 : 1.0),
                            size: 48,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'ВЫЗОВ ЗВУКА',
                            style: TextStyle(
                              fontSize: 28,
                              fontWeight: FontWeight.bold,
                              color: Colors.white.withOpacity(_beepPressed ? 0.7 : 1.0),
                              letterSpacing: 3,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 12,
                      child: IgnorePointer(
                        child: Column(
                          children: [
                            Text(
                              _status,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 26,
                                fontWeight: FontWeight.bold,
                                color: _statusColor,
                                shadows: const [
                                  Shadow(
                                    color: Colors.black26,
                                    blurRadius: 4,
                                    offset: Offset(0, 1),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              _rssi <= -100 ? 'RSSI: —' : 'RSSI: $_rssi dBm',
                              style: TextStyle(
                                fontSize: 28,
                                fontWeight: FontWeight.w900,
                                color: _rssiColor,
                                shadows: const [
                                  Shadow(
                                    color: Colors.black26,
                                    blurRadius: 4,
                                    offset: Offset(0, 1),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Expanded(
            flex: 35,
            child: GestureDetector(
              onTap: _onStop,
              child: Container(
                width: double.infinity,
                color: const Color(0xFFB71C1C),
                child: const Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.stop_rounded, color: Colors.white, size: 72),
                    SizedBox(height: 8),
                    Text(
                      'СТОП',
                      style: TextStyle(
                        fontSize: 36,
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                        letterSpacing: 6,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}