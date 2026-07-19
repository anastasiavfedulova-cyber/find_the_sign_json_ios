import UIKit
import Flutter

@main
@objc class AppDelegate: FlutterAppDelegate {

    private var beaconManager: BeaconManager?
    private var statusSink: FlutterEventSink?
    private var rssiSink: FlutterEventSink?

    override func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {

        GeneratedPluginRegistrant.register(with: self)

        let didFinishLaunching = super.application(application, didFinishLaunchingWithOptions: launchOptions)

        guard let flutterViewController = window?.rootViewController as? FlutterViewController else {
            return didFinishLaunching
        }

        let binaryMessenger = flutterViewController.binaryMessenger

        let manager = BeaconManager()
        manager.output = self
        beaconManager = manager

        let methodChannel = FlutterMethodChannel(name: "com.example.find_the_sign/control", binaryMessenger: binaryMessenger)
        methodChannel.setMethodCallHandler { [weak self] (call: FlutterMethodCall, result: @escaping FlutterResult) in
            guard let self = self, let manager = self.beaconManager else {
                result(FlutterMethodNotImplemented)
                return
            }
            switch call.method {
            case "start":
                manager.start()
                result(nil)
            case "stop":
                manager.stop(manual: true)
                result(nil)
            case "beep":
                manager.triggerBeep()
                result(nil)
            default:
                result(FlutterMethodNotImplemented)
            }
        }

        let statusChannel = FlutterEventChannel(name: "com.example.find_the_sign/status", binaryMessenger: binaryMessenger)
        statusChannel.setStreamHandler(StatusStreamHandler(owner: self))

        let rssiChannel = FlutterEventChannel(name: "com.example.find_the_sign/rssi", binaryMessenger: binaryMessenger)
        rssiChannel.setStreamHandler(RssiStreamHandler(owner: self))

        return didFinishLaunching
    }

    fileprivate func setStatusSink(_ sink: FlutterEventSink?) {
        statusSink = sink
    }

    fileprivate func setRssiSink(_ sink: FlutterEventSink?) {
        rssiSink = sink
    }
}

extension AppDelegate: BeaconManagerOutput {

    func beaconManager(_ manager: BeaconManager, didUpdateStatus status: String) {
        DispatchQueue.main.async { [weak self] in
            self?.statusSink?(status)
        }
    }

    func beaconManager(_ manager: BeaconManager, didUpdateRssi rssi: Int) {
        DispatchQueue.main.async { [weak self] in
            self?.rssiSink?(rssi)
        }
    }
}

private final class StatusStreamHandler: NSObject, FlutterStreamHandler {

    private weak var owner: AppDelegate?

    init(owner: AppDelegate) {
        self.owner = owner
    }

    func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
        owner?.setStatusSink(events)
        return nil
    }

    func onCancel(withArguments arguments: Any?) -> FlutterError? {
        owner?.setStatusSink(nil)
        return nil
    }
}

private final class RssiStreamHandler: NSObject, FlutterStreamHandler {

    private weak var owner: AppDelegate?

    init(owner: AppDelegate) {
        self.owner = owner
    }

    func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
        owner?.setRssiSink(events)
        return nil
    }

    func onCancel(withArguments arguments: Any?) -> FlutterError? {
        owner?.setRssiSink(nil)
        return nil
    }
}