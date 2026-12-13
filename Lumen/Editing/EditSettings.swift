import CoreGraphics
import Foundation

enum CropAspect: String, Codable, CaseIterable, Identifiable {
    case original = "Original"
    case r11 = "1:1"
    case r43 = "4:3"
    case r32 = "3:2"
    case r169 = "16:9"

    var id: String { rawValue }

    /// Rapport largeur/hauteur, adapté à l'orientation de l'image. `nil` = pas de contrainte.
    func ratio(for size: CGSize) -> CGFloat? {
        let landscape = size.width >= size.height
        switch self {
        case .original: return nil
        case .r11: return 1
        case .r43: return landscape ? 4.0 / 3.0 : 3.0 / 4.0
        case .r32: return landscape ? 3.0 / 2.0 : 2.0 / 3.0
        case .r169: return landscape ? 16.0 / 9.0 : 9.0 / 16.0
        }
    }
}

/// Bordures proposées à l'enregistrement.
enum FrameStyle: String, Codable, CaseIterable, Identifiable {
    case none = "Simple"
    case white = "Blanc"
    case paper = "Papier"
    case black = "Noir"
    case negative = "Négatif"
    case card = "Fiche"

    var id: String { rawValue }
}

/// Paramètres d'une retouche. L'original n'est jamais modifié : on ré-applique ces valeurs.
struct EditSettings: Codable, Equatable {
    var exposure: Double = 0       // -2 ... 2 EV
    var contrast: Double = 0       // -1 ... 1
    var brightness: Double = 0     // -1 ... 1
    var highlights: Double = 0     // -1 ... 0 (réduit les hautes lumières)
    var shadows: Double = 0        // -1 ... 1 (éclaircit si positif)
    var saturation: Double = 0     // -1 ... 1
    var vibrance: Double = 0       // -1 ... 1
    var temperature: Double = 0    // -1 (froid) ... 1 (chaud)
    var tint: Double = 0           // -1 ... 1
    var sharpness: Double = 0      // 0 ... 1
    var clarity: Double = 0        // 0 ... 1
    var grain: Double = 0          // 0 ... 1
    var vignette: Double = 0       // 0 ... 1
    var halo: Double = 0           // 0 ... 1 (lueur autour des hautes lumières)
    var fade: Double = 0           // 0 ... 1 (noirs relevés, rendu délavé)
    var frame: FrameStyle = .none
    var dateStamp: Bool = false

    var filterID: String? = nil
    var filterIntensity: Double = 1

    var rotationQuarterTurns: Int = 0
    var straightenDegrees: Double = 0   // -45 ... 45
    var cropAspect: CropAspect = .original
    var cropZoom: Double = 1            // 1 ... 4
    var cropOffsetX: Double = 0         // -1 ... 1
    var cropOffsetY: Double = 0         // -1 ... 1

    var isIdentity: Bool { self == EditSettings() }
}

/// Mathématiques de recadrage / redressement (pures, testables).
enum GeometryMath {
    /// Facteur d'échelle du plus grand rectangle de même rapport inscrit dans une image tournée de `angle` (radians).
    static func inscribedScale(width: CGFloat, height: CGFloat, angle: CGFloat) -> CGFloat {
        guard width > 0, height > 0 else { return 1 }
        let a = abs(angle)
        let ratio = max(width / height, height / width)
        return 1 / (cos(a) + sin(a) * ratio)
    }

    /// Zone de recadrage pour une image de taille `size` (origine en bas à gauche, comme Core Image).
    static func cropRect(size: CGSize, aspect: CGFloat?, zoom: Double, offsetX: Double, offsetY: Double) -> CGRect {
        var w = size.width
        var h = size.height
        if let aspect, aspect > 0 {
            if size.width / size.height > aspect { w = size.height * aspect } else { h = size.width / aspect }
        }
        let z = CGFloat(max(1, zoom))
        w /= z
        h /= z
        let maxX = (size.width - w) / 2
        let maxY = (size.height - h) / 2
        let cx = size.width / 2 + CGFloat(max(-1, min(1, offsetX))) * maxX
        let cy = size.height / 2 + CGFloat(max(-1, min(1, offsetY))) * maxY
        return CGRect(x: cx - w / 2, y: cy - h / 2, width: w, height: h)
    }
}

/// Stockage des paramètres de retouche (fichiers JSON locaux, un par photo).
enum EditStore {
    private static var directory: URL {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Edits", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    private static func url(for id: String) -> URL {
        let safe = id.replacingOccurrences(of: "/", with: "_")
        return directory.appendingPathComponent(safe + ".json")
    }

    static func save(_ settings: EditSettings, for id: String) {
        guard let data = try? JSONEncoder().encode(settings) else { return }
        try? data.write(to: url(for: id), options: .atomic)
    }

    static func load(for id: String) -> EditSettings? {
        guard let data = try? Data(contentsOf: url(for: id)) else { return nil }
        return try? JSONDecoder().decode(EditSettings.self, from: data)
    }
}
