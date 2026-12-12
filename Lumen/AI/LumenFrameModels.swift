import AVFoundation
import CoreGraphics
import Foundation

/// Modes d'assistance au cadrage LUMEN FRAME.
enum LumenFrameMode: String, CaseIterable, Identifiable, Equatable {
    case off = "OFF"
    case auto = "AUTO"
    case manual = "MANUAL"
    case track = "TRACK"

    var id: String { rawValue }

    var isActive: Bool { self != .off }
}

/// État courant du cadrage / suivi intelligent.
enum LumenFrameStatus: Equatable {
    case idle
    case detecting
    case locked
    case tracking
    case temporarilyLost
    case searching

    var badgeText: String {
        switch self {
        case .idle: return ""
        case .detecting: return "AUTO"
        case .locked: return "LOCK"
        case .tracking: return "TRACK"
        case .temporarilyLost: return "TRACK"
        case .searching: return "RECHERCHE…"
        }
    }

    var isActivelyTracking: Bool {
        self == .tracking || self == .temporarilyLost
    }
}

/// Nature du sujet détecté ou sélectionné.
enum SubjectKind: String, Equatable {
    case face
    case human
    case salient
    case manual
}

/// Candidat de sujet détecté par Vision, en coordonnées normalisées origine en haut à gauche (0...1).
struct SubjectCandidate: Equatable {
    let rect: CGRect
    let kind: SubjectKind
    let confidence: Float

    var area: CGFloat { rect.width * rect.height }
    var center: CGPoint { CGPoint(x: rect.midX, y: rect.midY) }
}

/// Capacités réelles de zoom de l'appareil actif (exprimées en zoom affiché : 1.0 = grand-angle principal).
struct ZoomCapabilities: Equatable {
    /// Zoom minimal affiché (ex. 0.5 sur iPhone 11 avec ultra grand-angle, 1.0 sur iPhone 16e).
    var minDisplayZoom: CGFloat = 1.0
    /// Zoom optique maximal affiché (1.0 sans téléobjectif, 2.0/3.0/5.0 avec téléobjectif).
    var maxOpticalDisplayZoom: CGFloat = 1.0
    /// Zoom matériel maximal exposé par AVFoundation (numérique inclus).
    var hardwareMaxDisplayZoom: CGFloat = 5.0
    /// Plafond raisonnable pour l'Auto Zoom numérique afin de préserver la qualité d'image.
    var autoZoomMaxDisplayZoom: CGFloat = 5.0
    var hasUltraWide: Bool = false
    var hasTelephoto: Bool = false

    /// Plafond effectif utilisé selon qu'il s'agit d'Auto Zoom ou de zoom manuel.
    func effectiveMaxZoom(isAutoZoom: Bool) -> CGFloat {
        let cap = isAutoZoom ? min(hardwareMaxDisplayZoom, autoZoomMaxDisplayZoom) : min(hardwareMaxDisplayZoom, 10.0)
        return max(minDisplayZoom, cap)
    }

    /// Indique si le facteur affiché dépasse les objectifs optiques disponibles.
    func isDigital(displayZoom: CGFloat) -> Bool {
        displayZoom > maxOpticalDisplayZoom + 0.05
    }

    /// Profil réel pour iPhone 11 (caméra arrière : ultra grand-angle 0,5× + grand-angle 1× + numérique).
    static func iPhone11Back(hardwareMaxDisplayZoom: CGFloat = 5.0) -> ZoomCapabilities {
        ZoomCapabilities(
            minDisplayZoom: 0.5,
            maxOpticalDisplayZoom: 1.0,
            hardwareMaxDisplayZoom: max(1.0, hardwareMaxDisplayZoom),
            autoZoomMaxDisplayZoom: min(max(1.0, hardwareMaxDisplayZoom), 5.0),
            hasUltraWide: true,
            hasTelephoto: false
        )
    }

    /// Profil réel pour iPhone 16e (caméra arrière unique : grand-angle 1× + numérique jusqu'à 10×).
    static func iPhone16eBack(hardwareMaxDisplayZoom: CGFloat = 10.0) -> ZoomCapabilities {
        ZoomCapabilities(
            minDisplayZoom: 1.0,
            maxOpticalDisplayZoom: 1.0,
            hardwareMaxDisplayZoom: max(1.0, hardwareMaxDisplayZoom),
            autoZoomMaxDisplayZoom: min(max(1.0, hardwareMaxDisplayZoom), 5.0),
            hasUltraWide: false,
            hasTelephoto: false
        )
    }

    /// Détecte dynamiquement les limites réelles à partir d'AVCaptureDevice.
    static func detect(device: AVCaptureDevice, baseZoomFactor: CGFloat, opticalMaxFactor: CGFloat) -> ZoomCapabilities {
        let safeBase = max(baseZoomFactor, 0.001)
        let types = device.constituentDevices.map { $0.deviceType }
        let minDisplay = max(0.1, device.minAvailableVideoZoomFactor / safeBase)
        let optMaxDisplay = max(minDisplay, opticalMaxFactor / safeBase)
        let hwMaxDisplay = max(optMaxDisplay, device.maxAvailableVideoZoomFactor / safeBase)
        return ZoomCapabilities(
            minDisplayZoom: minDisplay,
            maxOpticalDisplayZoom: optMaxDisplay,
            hardwareMaxDisplayZoom: hwMaxDisplay,
            autoZoomMaxDisplayZoom: min(hwMaxDisplay, 5.0),
            hasUltraWide: types.contains(.builtInUltraWideCamera),
            hasTelephoto: types.contains(.builtInTelephotoCamera)
        )
    }
}

/// Résultat d'un calcul d'Auto Zoom.
struct AutoZoomDecision: Equatable {
    let targetDisplayZoom: CGFloat
    let isDigital: Bool
    let wasClamped: Bool
}

/// État publié pour la surcouche Smart Frame dans le viseur.
struct LumenFrameState: Equatable {
    var mode: LumenFrameMode = .off
    var status: LumenFrameStatus = .idle
    /// Rectangle affiché dans le viseur, normalisé (0...1, origine en haut à gauche).
    var viewfinderRect: CGRect? = nil
    var isLocked: Bool = false
    var subjectKind: SubjectKind? = nil
    var targetZoomDisplay: CGFloat? = nil
    var isDigitalZoomTarget: Bool = false
    var wasZoomClamped: Bool = false
}
