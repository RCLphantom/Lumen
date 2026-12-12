import AVFoundation

extension AVCaptureDevice {
    /// Verrouille la configuration, exécute `body`, puis déverrouille.
    func configure(_ body: (AVCaptureDevice) -> Void) throws {
        try lockForConfiguration()
        defer { unlockForConfiguration() }
        body(self)
    }
}

/// Base commune des contrôleurs : référence faible vers l'appareil actif.
class DeviceController {
    fileprivate(set) weak var device: AVCaptureDevice?

    func attach(_ device: AVCaptureDevice?) {
        self.device = device
    }

    fileprivate func requireDevice() throws -> AVCaptureDevice {
        guard let device else { throw LumenError.noCamera }
        return device
    }
}

// MARK: - Exposition

final class ExposureController: DeviceController {

    /// Vitesses d'obturation proposées (secondes).
    static let shutterStops: [Double] = [
        1.0 / 8000, 1.0 / 4000, 1.0 / 2000, 1.0 / 1000, 1.0 / 500, 1.0 / 250,
        1.0 / 125, 1.0 / 60, 1.0 / 30, 1.0 / 15, 1.0 / 8, 1.0 / 4, 1.0 / 2, 1.0
    ]

    /// Vitesses réellement supportées par l'appareil.
    static func availableShutterSpeeds(in range: ClosedRange<Double>) -> [Double] {
        let tolerance = 0.0000001
        var result = shutterStops.filter { $0 >= range.lowerBound - tolerance && $0 <= range.upperBound + tolerance }
        if result.isEmpty { result = [range.lowerBound, range.upperBound] }
        return result
    }

    /// Libellé photographique : « 1/125 » ou « 2" ».
    static func shutterLabel(_ seconds: Double) -> String {
        guard seconds > 0 else { return "—" }
        if seconds >= 1 {
            return seconds.rounded() == seconds ? "\(Int(seconds))\"" : String(format: "%.1f\"", seconds)
        }
        return "1/\(Int((1.0 / seconds).rounded()))"
    }

    static func clamp(iso: Float, in range: ClosedRange<Float>) -> Float {
        min(max(iso, range.lowerBound), range.upperBound)
    }

    func setAutoExposure() throws {
        let d = try requireDevice()
        try d.configure {
            if $0.isExposureModeSupported(.continuousAutoExposure) { $0.exposureMode = .continuousAutoExposure }
        }
    }

    func setBias(_ ev: Float) throws {
        let d = try requireDevice()
        let clamped = min(max(ev, d.minExposureTargetBias), d.maxExposureTargetBias)
        try d.configure { $0.setExposureTargetBias(clamped, completionHandler: nil) }
    }

    func setManual(iso: Float, shutterSeconds: Double) throws {
        let d = try requireDevice()
        guard d.isExposureModeSupported(.custom) else {
            throw LumenError.unsupported("L'exposition manuelle n'est pas disponible sur cette caméra.")
        }
        let format = d.activeFormat
        let isoValue = min(max(iso, format.minISO), format.maxISO)
        let minD = format.minExposureDuration.seconds
        let maxD = format.maxExposureDuration.seconds
        let seconds = min(max(shutterSeconds, minD), maxD)
        let duration = CMTime(seconds: seconds, preferredTimescale: 1_000_000_000)
        try d.configure { $0.setExposureModeCustom(duration: duration, iso: isoValue, completionHandler: nil) }
    }

    func lockExposure() throws {
        let d = try requireDevice()
        try d.configure { if $0.isExposureModeSupported(.locked) { $0.exposureMode = .locked } }
    }
}

// MARK: - Mise au point

final class FocusController: DeviceController {

    /// Touche pour faire le point (et mesurer l'exposition) sur un point de l'appareil (0...1).
    func focus(atDevicePoint point: CGPoint) throws {
        let d = try requireDevice()
        try d.configure {
            if $0.isFocusPointOfInterestSupported {
                $0.focusPointOfInterest = point
                if $0.isFocusModeSupported(.autoFocus) { $0.focusMode = .autoFocus }
            }
            if $0.isExposurePointOfInterestSupported, $0.exposureMode != .custom {
                $0.exposurePointOfInterest = point
                if $0.isExposureModeSupported(.autoExpose) { $0.exposureMode = .autoExpose }
            }
        }
    }

    func setContinuousAutoFocus() throws {
        let d = try requireDevice()
        try d.configure { if $0.isFocusModeSupported(.continuousAutoFocus) { $0.focusMode = .continuousAutoFocus } }
    }

    /// Verrouillage AE/AF.
    func lockAEAF() throws {
        let d = try requireDevice()
        try d.configure {
            if $0.isFocusModeSupported(.locked) { $0.focusMode = .locked }
            if $0.isExposureModeSupported(.locked), $0.exposureMode != .custom { $0.exposureMode = .locked }
        }
    }

    func unlockAEAF() throws {
        let d = try requireDevice()
        try d.configure {
            if $0.isFocusModeSupported(.continuousAutoFocus) { $0.focusMode = .continuousAutoFocus }
            if $0.isExposureModeSupported(.continuousAutoExposure), $0.exposureMode != .custom {
                $0.exposureMode = .continuousAutoExposure
            }
        }
    }

    /// Mise au point manuelle : 0 = très près, 1 = infini.
    func setManualFocus(lensPosition: Float) throws {
        let d = try requireDevice()
        guard d.isLockingFocusWithCustomLensPositionSupported else {
            throw LumenError.unsupported("La mise au point manuelle n'est pas disponible sur cette caméra.")
        }
        let p = min(max(lensPosition, 0), 1)
        try d.configure { $0.setFocusModeLocked(lensPosition: p, completionHandler: nil) }
    }
}

// MARK: - Balance des blancs

final class WhiteBalanceController: DeviceController {

    /// Ramène des gains dans la plage valide [1, maxGain].
    static func normalized(_ gains: AVCaptureDevice.WhiteBalanceGains, maxGain: Float) -> AVCaptureDevice.WhiteBalanceGains {
        var g = gains
        g.redGain = min(max(g.redGain, 1), maxGain)
        g.greenGain = min(max(g.greenGain, 1), maxGain)
        g.blueGain = min(max(g.blueGain, 1), maxGain)
        return g
    }

    func setAuto() throws {
        let d = try requireDevice()
        try d.configure { if $0.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) { $0.whiteBalanceMode = .continuousAutoWhiteBalance } }
    }

    func setManual(temperature: Float, tint: Float) throws {
        let d = try requireDevice()
        guard d.isLockingWhiteBalanceWithCustomDeviceGainsSupported else {
            throw LumenError.unsupported("La balance des blancs manuelle n'est pas disponible sur cette caméra.")
        }
        let values = AVCaptureDevice.WhiteBalanceTemperatureAndTintValues(temperature: temperature, tint: tint)
        let raw = d.deviceWhiteBalanceGains(for: values)
        let gains = Self.normalized(raw, maxGain: d.maxWhiteBalanceGain)
        try d.configure { $0.setWhiteBalanceModeLocked(with: gains, completionHandler: nil) }
    }

    /// Température/teinte actuellement mesurées.
    func currentTemperatureAndTint() -> (temperature: Float, tint: Float)? {
        guard let d = device else { return nil }
        let gains = Self.normalized(d.deviceWhiteBalanceGains, maxGain: d.maxWhiteBalanceGain)
        let v = d.temperatureAndTintValues(for: gains)
        return (v.temperature, v.tint)
    }
}
