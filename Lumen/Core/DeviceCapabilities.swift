import AVFoundation
import UIKit
#if canImport(FoundationModels)
import FoundationModels
#endif

enum Availability: Equatable {
    case available
    case unavailable(reason: String)

    var isAvailable: Bool {
        if case .available = self { return true }
        return false
    }
    var reason: String? {
        if case .unavailable(let r) = self { return r }
        return nil
    }
}

/// Capacités réelles de l'appareil. Les valeurs sont lues sur le matériel (AVFoundation) :
/// rien n'est présenté comme compatible sans vérification.
struct DeviceCapabilities: Equatable {
    var modelIdentifier = "unknown"
    var hasUltraWide = false
    var hasTelephoto = false
    var hasFlash = false
    var hasTorch = false
    var supportsManualFocus = false
    var supportsManualExposure = false
    var supportsManualWhiteBalance = false
    var supportsMacro = false
    var supportsHEIF = false
    var supports4KVideo = false
    var supports1080Video = true
    var supportsHighQualityPhoto = true
    var supportsLowLightBoost = false
    var isoRange: ClosedRange<Float> = 25...1600
    var shutterRange: ClosedRange<Double> = (1.0 / 8000.0)...(1.0 / 3.0)
    var biasRange: ClosedRange<Float> = -8...8
    var zoom = ZoomCapabilities()

    // MARK: Modes

    func availability(for mode: CameraMode) -> Availability {
        switch mode {
        case .photo, .video:
            return .available
        case .portrait:
            // Portrait logiciel (segmentation Vision) : disponible sur iOS 17+.
            return .available
        case .night:
            return supportsHighQualityPhoto ? .available : .unavailable(reason: "Cet appareil ne prend pas en charge la priorité qualité.")
        case .pro:
            return supportsManualExposure ? .available : .unavailable(reason: "Exposition manuelle non disponible sur cette caméra.")
        case .macro:
            return supportsMacro ? .available : .unavailable(reason: "Le mode Macro exige un ultra grand-angle avec mise au point automatique (iPhone 13 Pro ou plus récent). Ce n'est pas le cas ici.")
        }
    }

    var availableVideoQualities: [VideoQuality] {
        var q: [VideoQuality] = [.hd720]
        if supports1080Video { q.append(.hd1080) }
        if supports4KVideo { q.append(.uhd4k) }
        return q
    }

    // MARK: Détection

    static func detect(device: AVCaptureDevice, photoOutput: AVCapturePhotoOutput?) -> DeviceCapabilities {
        var c = DeviceCapabilities()
        c.modelIdentifier = hardwareIdentifier()
        c.hasFlash = device.hasFlash
        c.hasTorch = device.hasTorch
        c.supportsManualFocus = device.isLockingFocusWithCustomLensPositionSupported
        c.supportsManualExposure = device.isExposureModeSupported(.custom)
        c.supportsManualWhiteBalance = device.isLockingWhiteBalanceWithCustomDeviceGainsSupported
        c.supportsLowLightBoost = device.isLowLightBoostSupported
        c.hasUltraWide = device.constituentDevices.contains { $0.deviceType == .builtInUltraWideCamera }
        c.hasTelephoto = device.constituentDevices.contains { $0.deviceType == .builtInTelephotoCamera }
        c.supports4KVideo = device.supportsSessionPreset(.hd4K3840x2160)
        c.supports1080Video = device.supportsSessionPreset(.hd1920x1080)

        let format = device.activeFormat
        if format.minISO <= format.maxISO { c.isoRange = format.minISO...format.maxISO }
        let lo = format.minExposureDuration.seconds
        let hi = format.maxExposureDuration.seconds
        if lo > 0, lo <= hi { c.shutterRange = lo...hi }
        if device.minExposureTargetBias <= device.maxExposureTargetBias {
            c.biasRange = device.minExposureTargetBias...device.maxExposureTargetBias
        }

        if let output = photoOutput {
            c.supportsHEIF = output.availablePhotoCodecTypes.contains(.hevc)
            c.supportsHighQualityPhoto = output.maxPhotoQualityPrioritization == .quality
        }

        // Macro : ultra grand-angle capable de mettre au point très près.
        if device.position == .back,
           let uw = AVCaptureDevice.default(.builtInUltraWideCamera, for: .video, position: .back) {
            let d = uw.minimumFocusDistance
            c.supportsMacro = d > 0 && d <= 40
        }

        let lensInfo = CameraManager.lensOptions(for: device)
        c.zoom = ZoomCapabilities.detect(device: device, baseZoomFactor: lensInfo.base, opticalMaxFactor: lensInfo.opticalMax)
        return c
    }

    // MARK: Modèle

    static func hardwareIdentifier() -> String {
        var info = utsname()
        uname(&info)
        return withUnsafePointer(to: &info.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: 1) { String(cString: $0) }
        }
    }

    static func friendlyModelName(_ identifier: String) -> String {
        switch identifier {
        case "iPhone12,1": return "iPhone 11"
        case "iPhone17,5": return "iPhone 16e"
        case "x86_64", "arm64": return "Simulateur"
        default: return identifier
        }
    }

    // MARK: Apple Intelligence

    static func foundationModelsAvailability() -> Availability {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            let availability = SystemLanguageModel.default.availability
            if case .available = availability { return .available }
            return .unavailable(reason: "Apple Intelligence est indisponible ou désactivé sur cet appareil.")
        }
        return .unavailable(reason: "Nécessite iOS 26 ou plus récent et un iPhone compatible Apple Intelligence.")
        #else
        return .unavailable(reason: "Cette version de LUMEN a été compilée sans Foundation Models.")
        #endif
    }
}
