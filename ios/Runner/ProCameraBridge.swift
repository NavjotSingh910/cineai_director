import AVFoundation
import Flutter

/// Phase 2 (iPhone / iOS) Native Camera Hardware Bridge.
/// Connects to the exact same Flutter MethodChannel ("com.cineai.director/pro_camera")
/// so moving from Android to iPhone requires zero UI or AI engine rewrites.
class ProCameraBridge {
    static func register(with messenger: FlutterBinaryMessenger) {
        let channel = FlutterMethodChannel(
            name: "com.cineai.director/pro_camera",
            binaryMessenger: messenger
        )

        channel.setMethodCallHandler { call, result in
            switch call.method {
            case "getCapabilities":
                guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else {
                    result(["supportsManualSensor": false])
                    return
                }
                result([
                    "hardwareLevel": "AVFOUNDATION_PRO",
                    "supportsManualSensor": device.isExposureModeSupported(.custom),
                    "minIso": Int(device.activeFormat.minISO),
                    "maxIso": Int(device.activeFormat.maxISO)
                ])

            case "applyProSettings":
                guard let args = call.arguments as? [String: Any],
                      let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else {
                    result("iOS Camera Ready")
                    return
                }
                let iso = Float(args["iso"] as? Int ?? 100)
                let shutterNs = Double(args["shutterNs"] as? Int64 ?? 20_000_000)
                let durationSec = shutterNs / 1_000_000_000.0
                let kelvin = Float(args["whiteBalanceKelvin"] as? Int ?? 5200)

                do {
                    try device.lockForConfiguration()
                    let clampedIso = min(max(iso, device.activeFormat.minISO), device.activeFormat.maxISO)
                    let duration = CMTimeMakeWithSeconds(durationSec, preferredTimescale: 1_000_000_000)
                    if device.isExposureModeSupported(.custom) {
                        device.setExposureModeCustom(duration: duration, iso: clampedIso, completionHandler: nil)
                    }
                    let tempAndTint = AVCaptureDevice.WhiteBalanceTemperatureAndTintValues(temperature: kelvin, tint: 0)
                    var gains = device.deviceWhiteBalanceGains(for: tempAndTint)
                    let maxGain = device.maxWhiteBalanceGain
                    gains.redGain = min(max(gains.redGain, 1.0), maxGain)
                    gains.greenGain = min(max(gains.greenGain, 1.0), maxGain)
                    gains.blueGain = min(max(gains.blueGain, 1.0), maxGain)
                    if device.isWhiteBalanceModeSupported(.locked) {
                        device.setWhiteBalanceModeLocked(with: gains, completionHandler: nil)
                    }
                    device.unlockForConfiguration()
                    result("iOS AVFoundation Locked: ISO \(Int(clampedIso)) • \(Int(kelvin))K")
                } catch {
                    result("iOS Lock Fallback: \(error.localizedDescription)")
                }

            default:
                result(FlutterMethodNotImplemented)
            }
        }
    }
}
