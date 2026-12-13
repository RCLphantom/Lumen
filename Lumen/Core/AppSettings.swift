import SwiftUI

enum PhotoFormat: String, CaseIterable, Identifiable {
    case jpeg = "JPEG"
    case heif = "HEIF"
    var id: String { rawValue }
}

/// Réglages persistants (UserDefaults).
final class AppSettings: ObservableObject {
    private let defaults = UserDefaults.standard

    @Published var photoFormat: PhotoFormat { didSet { defaults.set(photoFormat.rawValue, forKey: "photoFormat") } }
    @Published var hapticsEnabled: Bool { didSet { defaults.set(hapticsEnabled, forKey: "haptics"); Haptics.enabled = hapticsEnabled } }
    @Published var aiAssistantEnabled: Bool { didSet { defaults.set(aiAssistantEnabled, forKey: "ai") } }
    @Published var showGrid: Bool { didSet { defaults.set(showGrid, forKey: "grid") } }
    @Published var showLevel: Bool { didSet { defaults.set(showLevel, forKey: "level") } }
    @Published var showHistogram: Bool { didSet { defaults.set(showHistogram, forKey: "histogram") } }
    @Published var showZebra: Bool { didSet { defaults.set(showZebra, forKey: "zebra") } }
    @Published var showPeaking: Bool { didSet { defaults.set(showPeaking, forKey: "peaking") } }
    @Published var saveToLumenAlbum: Bool { didSet { defaults.set(saveToLumenAlbum, forKey: "lumenAlbum") } }
    /// Ouvre l'éditeur (Looks, Réglages, Effets, Bordures) après chaque photo avant d'enregistrer.
    @Published var reviewAfterShot: Bool { didSet { defaults.set(reviewAfterShot, forKey: "review") } }
    /// Enregistre aussi la photo d'origine (non retouchée) quand tu valides une retouche.
    @Published var keepOriginal: Bool { didSet { defaults.set(keepOriginal, forKey: "keepOriginal") } }
    @Published var lastFrameRaw: String { didSet { defaults.set(lastFrameRaw, forKey: "lastFrame") } }

    var lastFrame: FrameStyle {
        get { FrameStyle(rawValue: lastFrameRaw) ?? .card }
        set { lastFrameRaw = newValue.rawValue }
    }

    init() {
        let d = UserDefaults.standard
        func flag(_ key: String, _ fallback: Bool) -> Bool { d.object(forKey: key) as? Bool ?? fallback }
        photoFormat = PhotoFormat(rawValue: d.string(forKey: "photoFormat") ?? "") ?? .heif
        hapticsEnabled = flag("haptics", true)
        aiAssistantEnabled = flag("ai", true)
        showGrid = flag("grid", false)
        showLevel = flag("level", true)
        showHistogram = flag("histogram", false)
        showZebra = flag("zebra", false)
        showPeaking = flag("peaking", false)
        saveToLumenAlbum = flag("lumenAlbum", true)
        reviewAfterShot = flag("review", true)
        keepOriginal = flag("keepOriginal", false)
        lastFrameRaw = d.string(forKey: "lastFrame") ?? FrameStyle.card.rawValue
        Haptics.enabled = hapticsEnabled
    }
}
