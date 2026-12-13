import AVFoundation
import SwiftUI

// MARK: - Modes

enum CameraMode: String, CaseIterable, Identifiable {
    case photo = "PHOTO"
    case portrait = "PORTRAIT"
    case night = "NUIT"
    case pro = "PRO"
    case macro = "MACRO"
    case video = "VIDÉO"

    var id: String { rawValue }
    var isVideo: Bool { self == .video }
}

// MARK: - Formats d'image

enum CaptureAspect: String, CaseIterable, Identifiable {
    case r34 = "3:4"
    case r45 = "4:5"
    case r11 = "1:1"
    case r916 = "9:16"

    var id: String { rawValue }

    /// Rapport largeur / hauteur en orientation portrait.
    var portraitRatio: CGFloat {
        switch self {
        case .r34: return 3.0 / 4.0
        case .r45: return 4.0 / 5.0
        case .r11: return 1.0
        case .r916: return 9.0 / 16.0
        }
    }

    /// Zone de recadrage centrée pour une image « droite » de taille `size`.
    /// Le rapport s'adapte à l'orientation réelle de l'image (portrait ou paysage).
    func cropRect(for size: CGSize) -> CGRect {
        guard size.width > 0, size.height > 0 else { return .zero }
        let isLandscape = size.width > size.height
        let target = isLandscape ? 1 / portraitRatio : portraitRatio
        let current = size.width / size.height
        var w = size.width
        var h = size.height
        if current > target { w = size.height * target } else { h = size.width / target }
        return CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
    }

    var next: CaptureAspect {
        let all = CaptureAspect.allCases
        return all[(all.firstIndex(of: self)! + 1) % all.count]
    }
}

enum FlashOption: String {
    case off, auto, on
    var icon: String {
        switch self {
        case .off: return "bolt.slash"
        case .auto: return "bolt.badge.automatic"
        case .on: return "bolt.fill"
        }
    }
    var next: FlashOption {
        switch self { case .off: return .auto; case .auto: return .on; case .on: return .off }
    }
    var avMode: AVCaptureDevice.FlashMode {
        switch self { case .off: return .off; case .auto: return .auto; case .on: return .on }
    }
}

enum VideoQuality: String, CaseIterable, Identifiable {
    case hd720 = "720p"
    case hd1080 = "1080p"
    case uhd4k = "4K"
    var id: String { rawValue }
    var preset: AVCaptureSession.Preset {
        switch self {
        case .hd720: return .hd1280x720
        case .hd1080: return .hd1920x1080
        case .uhd4k: return .hd4K3840x2160
        }
    }
}

enum WhiteBalancePreset: String, CaseIterable, Identifiable {
    case auto = "Auto"
    case daylight = "Soleil"
    case cloudy = "Nuageux"
    case tungsten = "Tungstène"
    case fluorescent = "Fluo"
    case custom = "Perso"

    var id: String { rawValue }
    /// Température en Kelvin (nil pour Auto / Perso).
    var kelvin: Float? {
        switch self {
        case .daylight: return 5500
        case .cloudy: return 6500
        case .tungsten: return 3200
        case .fluorescent: return 4000
        default: return nil
        }
    }
}

struct LensOption: Identifiable, Equatable {
    let id: String
    let label: String
    /// Facteur `videoZoomFactor` de l'appareil.
    let factor: CGFloat
    let isOptical: Bool
}

// MARK: - Erreurs

enum LumenError: LocalizedError {
    case cameraDenied
    case noCamera
    case configuration(String)
    case captureFailed(String)
    case busy
    case noData
    case photosDenied
    case saveFailed(String)
    case encodeFailed
    case unsupported(String)

    var errorDescription: String? {
        switch self {
        case .cameraDenied: return "L'accès à la caméra est refusé. Autorise-le dans Réglages > LUMEN."
        case .noCamera: return "Aucune caméra compatible n'a été trouvée."
        case .configuration(let m): return "Configuration caméra impossible : \(m)"
        case .captureFailed(let m): return "La prise de vue a échoué : \(m)"
        case .busy: return "Une prise de vue est déjà en cours."
        case .noData: return "La photo ne contient aucune donnée."
        case .photosDenied: return "L'accès à la photothèque est refusé. Autorise-le dans Réglages > LUMEN."
        case .saveFailed(let m): return "Enregistrement impossible : \(m)"
        case .encodeFailed: return "L'encodage de l'image a échoué."
        case .unsupported(let m): return m
        }
    }
}

struct AppAlert: Identifiable {
    let id = UUID()
    let title: String
    let message: String
}
