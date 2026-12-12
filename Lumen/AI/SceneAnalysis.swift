import CoreGraphics
import Foundation

/// Statistiques de luminosité calculées sur une miniature (pur, testable).
struct LumaStats: Equatable {
    var mean: Double = 0.5
    var left: Double = 0.5
    var right: Double = 0.5
    var top: Double = 0.5
    var bottom: Double = 0.5
    /// Part de pixels quasi blancs (hautes lumières brûlées).
    var clipped: Double = 0
    /// Part de pixels quasi noirs (ombres bouchées).
    var crushed: Double = 0
    /// Histogramme normalisé (0...1) sur `bins` colonnes.
    var histogram: [Float] = []

    /// `pixels` : octets RGBA (4 par pixel), origine en haut à gauche.
    static func compute(rgba pixels: [UInt8], width: Int, height: Int, bins: Int = 64) -> LumaStats {
        var stats = LumaStats()
        guard width > 0, height > 0, pixels.count >= width * height * 4, bins > 0 else { return stats }

        var hist = [Int](repeating: 0, count: bins)
        var sum = 0.0, l = 0.0, r = 0.0, t = 0.0, b = 0.0
        var lc = 0, rc = 0, tc = 0, bc = 0
        var clipped = 0, crushed = 0

        for y in 0..<height {
            for x in 0..<width {
                let i = (y * width + x) * 4
                let luma = (0.2126 * Double(pixels[i]) + 0.7152 * Double(pixels[i + 1]) + 0.0722 * Double(pixels[i + 2])) / 255.0
                sum += luma
                hist[min(bins - 1, Int(luma * Double(bins)))] += 1
                if luma >= 0.98 { clipped += 1 }
                if luma <= 0.02 { crushed += 1 }
                if x < width / 2 { l += luma; lc += 1 } else { r += luma; rc += 1 }
                if y < height / 2 { t += luma; tc += 1 } else { b += luma; bc += 1 }
            }
        }
        let total = Double(width * height)
        stats.mean = sum / total
        stats.left = lc > 0 ? l / Double(lc) : stats.mean
        stats.right = rc > 0 ? r / Double(rc) : stats.mean
        stats.top = tc > 0 ? t / Double(tc) : stats.mean
        stats.bottom = bc > 0 ? b / Double(bc) : stats.mean
        stats.clipped = Double(clipped) / total
        stats.crushed = Double(crushed) / total
        let maxCount = Float(hist.max() ?? 1)
        stats.histogram = hist.map { maxCount > 0 ? sqrt(Float($0) / maxCount) : 0 }
        return stats
    }
}

/// Résultat de l'analyse de scène (Vision + statistiques de lumière).
struct SceneAnalysis: Equatable {
    var luma = LumaStats()
    /// Visages, rectangles normalisés, origine en haut à gauche.
    var faces: [CGRect] = []
    /// Silhouettes humaines détectées, origine en haut à gauche.
    var humans: [CGRect] = []
    /// Zones saillantes détectées par Vision, origine en haut à gauche.
    var salientRects: [CGRect] = []
    var personCount = 0
    /// Étiquettes (anglais, issues de Vision) ayant une confiance suffisante.
    var labels: [String] = []
    /// Angle de l'horizon détecté par Vision, en degrés.
    var horizonDegrees: Double?
    /// Sujet principal (visage ou saillance), normalisé, origine en haut à gauche.
    var subjectRect: CGRect?
    /// Nature du sujet principal.
    var subjectKind: SubjectKind?
    /// Dimensions de la trame vidéo analysée (pixels).
    var frameSize: CGSize = .zero

    /// Candidats consolidés pour LUMEN FRAME (sans réexécuter Vision).
    var subjectCandidates: [SubjectCandidate] {
        var result: [SubjectCandidate] = []
        result.reserveCapacity(faces.count + humans.count + salientRects.count)
        for f in faces {
            result.append(SubjectCandidate(rect: f, kind: .face, confidence: 0.95))
        }
        for h in humans {
            result.append(SubjectCandidate(rect: h, kind: .human, confidence: 0.85))
        }
        for s in salientRects {
            result.append(SubjectCandidate(rect: s, kind: .salient, confidence: 0.75))
        }
        if result.isEmpty, let subj = subjectRect {
            result.append(SubjectCandidate(rect: subj, kind: subjectKind ?? .salient, confidence: 0.7))
        }
        return result
    }
}

enum TipCategory: String {
    case exposure, composition, level, distance, light, angle, style
}

struct PhotoTip: Equatable, Identifiable {
    var id: String { category.rawValue + text }
    let category: TipCategory
    let text: String
    let priority: Int
    /// Identifiant de rendu LUMEN conseillé (catégorie `style`).
    var lookID: String? = nil
}

/// Traduction minimale des étiquettes Vision les plus courantes.
enum LabelTranslator {
    static let fr: [String: String] = [
        "sky": "ciel", "people": "personnes", "adult": "adulte", "child": "enfant", "baby": "bébé",
        "dog": "chien", "cat": "chat", "bird": "oiseau", "tree": "arbre", "plant": "plante",
        "flower": "fleur", "food": "nourriture", "meal": "repas", "dish": "plat", "drink": "boisson",
        "building": "bâtiment", "structure": "structure", "city": "ville", "street": "rue",
        "road": "route", "car": "voiture", "water": "eau", "sea": "mer", "beach": "plage",
        "mountain": "montagne", "sunset": "coucher de soleil", "snow": "neige", "grass": "herbe",
        "cloud": "nuage", "indoor": "intérieur", "outdoor": "extérieur", "furniture": "mobilier",
        "table": "table", "bridge": "pont", "landscape": "paysage", "nature": "nature"
    ]
    static func translate(_ label: String) -> String { fr[label] ?? label }
}
