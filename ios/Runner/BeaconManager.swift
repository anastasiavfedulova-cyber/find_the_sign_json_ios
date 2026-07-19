import Foundation
import CoreLocation
import CoreBluetooth
import AVFoundation
import AudioToolbox
import UIKit

protocol BeaconManagerOutput: AnyObject {
    func beaconManager(_ manager: BeaconManager, didUpdateStatus status: String)
    func beaconManager(_ manager: BeaconManager, didUpdateRssi rssi: Int)
}

final class BeaconManager: NSObject {

    // Жестко зашитый официальный UUID
    private let beaconUUID = UUID(uuidString: "E09610A7-F5D0-60B0-D248-FBDFB56DC5E2")!
    private let regionIdentifier = "FindTheSignRegion"
    private let gattServiceUUID = CBUUID(string: "0FFA3FF2-E110-4A83-B3E5-983F34C038C3")
    private let soundCharacteristicUUID = CBUUID(string: "0FFA3FF3-E110-4A83-B3E5-983F34C038C3")

    private let rssiThreshold = -75
    private let signalLostTimeoutSeconds: TimeInterval = 8.0 // Синхронизировано с Android-сервисом (8000мс)
    private let rssiSmoothingFactor: Double = 0.55

    weak var output: BeaconManagerOutput?

    private let configManager = BeaconConfigManager()
    private let locationManager = CLLocationManager()
    
    private var beaconConstraint: CLBeaconIdentityConstraint?
    private var beaconRegion: CLBeaconRegion?
    private var backgroundAnchorArmed = false

    private var centralManager: CBCentralManager!
    
    // Кэшируем ссылку на периферию, чтобы повторные вызовы в фоне шли напрямую, без сканирования
    private var beepPeripheral: CBPeripheral? 
    private var isBeepConnecting = false

    private let ttsSynthesizer = AVSpeechSynthesizer()
    private var audioEngine: AVAudioEngine?
    private var audioPlayerNode: AVAudioPlayerNode?

    private var isScanning = false
    private var isFound = false
    private var isVibrating = false
    private var currentMinor: Int?
    private var filteredRssi: Double = -100.0
    private var lastUpdateTime = Date()

    override init() {
        super.init()
        locationManager.delegate = self
        locationManager.pausesLocationUpdatesAutomatically = false
        locationManager.desiredAccuracy = kCLLocationAccuracyBest
        centralManager = CBCentralManager(delegate: self, queue: nil, options: [CBCentralManagerOptionShowPowerAlertKey: true])
        configureAudioSession()
        configManager.load(cityId: "ekaterinburg")
    }

    func start() {
        guard !isScanning else { return }
        isScanning = true
        let status = locationManager.authorizationStatus
        if status == .notDetermined { locationManager.requestAlwaysAuthorization() }
        
        output?.beaconManager(self, didUpdateStatus: "Поиск знака...")

        let constraint = CLBeaconIdentityConstraint(uuid: beaconUUID)
        let region = CLBeaconRegion(beaconIdentityConstraint: constraint, identifier: regionIdentifier)
        beaconConstraint = constraint
        beaconRegion = region

        locationManager.startMonitoring(for: region)
        locationManager.startRangingBeacons(satisfying: constraint)
        
        if status == .authorizedAlways { armBackgroundAnchorIfAuthorized() }

        startKeepAliveAudio()
    }

    func stop(manual: Bool) {
        isScanning = false
        if let constraint = beaconConstraint { locationManager.stopRangingBeacons(satisfying: constraint) }
        if let region = beaconRegion { locationManager.stopMonitoring(for: region) }
        if backgroundAnchorArmed { locationManager.stopUpdatingLocation(); backgroundAnchorArmed = false }
        cancelVibrationLoop()
        stopKeepAliveAudio()
        disconnectBeep()

        if manual {
            resetFoundState()
            output?.beaconManager(self, didUpdateStatus: "Остановлено")
        }
    }

    private func resetFoundState() {
        isFound = false
        currentMinor = nil
        filteredRssi = -100.0
        output?.beaconManager(self, didUpdateRssi: -100)
    }

    func triggerBeep() {
        guard !isBeepConnecting else { return }
        
        if let peripheral = beepPeripheral {
            // Если устройство уже известно, подключаемся к нему напрямую (работает в фоне без сканирования!)
            isBeepConnecting = true
            output?.beaconManager(self, didUpdateStatus: "Сигнал...")
            centralManager.connect(peripheral, options: nil)
        } else {
            // Если устройство еще не кэшировано, кратковременно запускаем фоновое сканирование GATT
            isBeepConnecting = true
            output?.beaconManager(self, didUpdateStatus: "Поиск знака...")
            if centralManager.state == .poweredOn {
                centralManager.scanForPeripherals(withServices: [gattServiceUUID], options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
            }
        }
    }

    private func armBackgroundAnchorIfAuthorized() {
        guard locationManager.authorizationStatus == .authorizedAlways && !backgroundAnchorArmed else { return }
        locationManager.allowsBackgroundLocationUpdates = true
        locationManager.startUpdatingLocation()
        backgroundAnchorArmed = true
    }

    private func handleRangedBeacons(_ beacons: [CLBeacon]) {
        let now = Date()
        let validBeacons = beacons.filter {
            $0.uuid.uuidString.uppercased() == beaconUUID.uuidString.uppercased() &&
            $0.rssi != 0 &&
            $0.rssi > rssiThreshold &&
            now.timeIntervalSince($0.timestamp) < 2.0
        }

        if validBeacons.isEmpty {
            // Логика таймаута потери сигнала (8 секунд как на Android)
            if isFound && now.timeIntervalSince(lastUpdateTime) > signalLostTimeoutSeconds {
                resetFoundState()
                output?.beaconManager(self, didUpdateStatus: "Поиск знака...")
                cancelVibrationLoop()
                speak("Сигнал потерян. Продолжаю поиск.")
            }
            return
        }

        guard let strongest = validBeacons.max(by: { $0.rssi < $1.rssi }) else { return }
        
        lastUpdateTime = now
        let minor = strongest.minor.intValue

        if !isFound || currentMinor != minor {
            isFound = true
            currentMinor = minor
            filteredRssi = Double(strongest.rssi)
            output?.beaconManager(self, didUpdateStatus: "Знак обнаружен")
            output?.beaconManager(self, didUpdateRssi: Int(filteredRssi))
            
            let name = configManager.name(forMinor: minor) ?? "Тактильный знак номер \(minor)"
            speak("Знак обнаружен. \(name)")
            startVibrationLoop()
        } else {
            filteredRssi = filteredRssi * rssiSmoothingFactor + Double(strongest.rssi) * (1.0 - rssiSmoothingFactor)
            output?.beaconManager(self, didUpdateRssi: Int(filteredRssi))
            output?.beaconManager(self, didUpdateStatus: "Знак обнаружен")
        }
    }

    private func startVibrationLoop() {
        if isVibrating { return }
        isVibrating = true
        scheduleNextVibration()
    }

    private func cancelVibrationLoop() {
        isVibrating = false
    }

    private func scheduleNextVibration() {
        guard isFound && isScanning && isVibrating else { isVibrating = false; return }
        
        let rssiClamped = max(-75.0, min(-30.0, filteredRssi))
        let proximity = (rssiClamped - (-75.0)) / (-30.0 - (-75.0))
        
        // Математика интервалов полностью скопирована с Android-сервиса
        let interval = max(0.08, min(1.0, 1.0 - proximity * 0.92))
        
        // Системный клик (1519) работает везде: и на экране, и в глубоком сне
        AudioServicesPlaySystemSound(1519) 
        
        DispatchQueue.main.asyncAfter(deadline: .now() + interval) { [weak self] in
            self?.scheduleNextVibration()
        }
    }

    private func speak(_ text: String) {
        try? AVAudioSession.sharedInstance().setActive(true)
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "ru-RU")
        ttsSynthesizer.speak(utterance)
    }

    private func configureAudioSession() {
        // Добавлен флаг .mixWithOthers, чтобы радар не заикался при фоновой музыке пользователя
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [.duckOthers, .mixWithOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
    }

    private func startKeepAliveAudio() {
        guard audioEngine == nil else { return }
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: nil)
        try? engine.start()
        player.play()
        audioEngine = engine
        audioPlayerNode = player
    }

    private func stopKeepAliveAudio() { audioPlayerNode?.stop(); audioEngine?.stop(); audioEngine = nil }

    private func disconnectBeep() {
        centralManager.stopScan()
        if let peripheral = beepPeripheral {
            centralManager.cancelPeripheralConnection(peripheral)
        } else {
            isBeepConnecting = false
        }
    }
}

extension BeaconManager: CLLocationManagerDelegate, CBCentralManagerDelegate, CBPeripheralDelegate {
    func locationManager(_ manager: CLLocationManager, didRange beacons: [CLBeacon], satisfying constraint: CLBeaconIdentityConstraint) { handleRangedBeacons(beacons) }
    
    func centralManagerDidUpdateState(_ central: CBCentralManager) { 
        if central.state == .poweredOn && isBeepConnecting && beepPeripheral == nil { 
            central.scanForPeripherals(withServices: [gattServiceUUID], options: [CBCentralManagerScanOptionAllowDuplicatesKey: true]) 
        } 
    }
    
    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) { 
        central.stopScan()
        beepPeripheral = peripheral // Кэшируем плату навсегда
        central.connect(peripheral, options: nil) 
    }
    
    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) { 
        peripheral.delegate = self
        peripheral.discoverServices([gattServiceUUID]) 
    }
    
    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        // Единственная надежная точка сброса флага асинхронного подключения
        isBeepConnecting = false
        output?.beaconManager(self, didUpdateStatus: isFound ? "Знак обнаружен" : "Поиск знака...")
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) { 
        guard let services = peripheral.services, !services.isEmpty else { disconnectBeep(); return }
        peripheral.discoverCharacteristics([soundCharacteristicUUID], for: services[0]) 
    }
    
    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) { 
        guard let characteristics = service.characteristics, !characteristics.isEmpty else { disconnectBeep(); return }
        peripheral.writeValue(Data([0x01]), for: characteristics[0], type: .withResponse) 
    }
    
    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) { 
        // Даем стеку 0.5с на физическую отправку пакета, затем безопасно рвем сессию
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.disconnectBeep()
        }
    }
}