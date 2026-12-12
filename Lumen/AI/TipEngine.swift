import CoreGraphics
import Foundation

/// Moteur de règles : transforme une analyse de scène en conseils courts (en français).
/// Entièrement local, déterministe et testable.
enum TipEngine {

    private static let foodLabels: Set<String> = ["food", "dish", "meal", "drink", "fruit", "dessert"]
    private static let architectureLabels: Set<String> = ["building", "structure", "architecture", "bridge", "tower", "skyscraper"]
    private static let landscapeLabels: Set<String> = ["sky", "mountain", "sea", "beach", "landscape", "nature", "field", "forest", "cloud", "snow"]
    private static let urbanLabels: Set<String> = ["city", "street", "road", "car", "building", "structure"]
    private static let sunsetLabels: Set<String> = ["sunset", "sunrise", "dusk", "dawn"]

    static func tips(for scene: SceneAnalysis, rollDegrees: Double? = nil, pitchDegrees: Double? = nil) -> [PhotoTip] {
        var tips: [PhotoTip] = []
        let l = scene.luma
        let labels = Set(scene.labels)

        // 1. Exposition
        if l.clipped > 0.08 {
            tips.append(PhotoTip(category: .exposure, text: "Hautes lumières brûlées : baisse l'exposition (−0,7 EV).", priority: 5))
        } else if l.mean < 0.18 {
            tips.append(PhotoTip(category: .exposure, text: "Scène sombre : monte l'EV (+1) ou passe en mode Nuit.", priority: 5))
        } else if l.mean > 0.82 {
            tips.append(PhotoTip(category: .exposure, text: "Scène très claire : baisse l'EV (−1).", priority: 5))
        } else if l.crushed > 0.45 && l.mean < 0.3 {
            tips.append(PhotoTip(category: .exposure, text: "Ombres bouchées : cherche plus de lumière ou monte l'EV.", priority: 4))
        }

        // 2. Horizon / niveau
        let tilt = rollDegrees ?? scene.horizonDegrees
        if let tilt, abs(tilt) >= 2.0, abs(tilt) <= 25 {
            tips.append(PhotoTip(category: .level, text: String(format: "Horizon incliné (≈ %.0f°) : redresse avec le niveau.", abs(tilt)), priority: 4))
        }

        // 3. Sujet coupé / cadrage
        if let subject = scene.subjectRect {
            if subject.minX < 0.02 || subject.maxX > 0.98 {
                tips.append(PhotoTip(category: .composition, text: "Sujet coupé sur le côté : recule ou recadre.", priority: 4))
            } else {
                let centerX = subject.midX
                let nearestThird = abs(centerX - 1.0 / 3.0) < abs(centerX - 2.0 / 3.0) ? 1.0 / 3.0 : 2.0 / 3.0
                if abs(centerX - nearestThird) > 0.14 && subject.width < 0.5 {
                    let dir = nearestThird < centerX ? "gauche" : "droite"
                    tips.append(PhotoTip(category: .composition, text: "Décale le sujet vers la \(dir) (règle des tiers).", priority: 2))
                }
            }
        }
        if let face = scene.faces.max(by: { $0.height < $1.height }) {
            if face.minY < 0.03 {
                tips.append(PhotoTip(category: .composition, text: "Laisse un peu d'espace au-dessus de la tête.", priority: 4))
            }
        }

        // 4. Distance
        if let face = scene.faces.max(by: { $0.height < $1.height }) {
            if face.height > 0.55 {
                tips.append(PhotoTip(category: .distance, text: "Recule légèrement pour respirer le cadre.", priority: 3))
            } else if face.height < 0.08 {
                tips.append(PhotoTip(category: .distance, text: "Rapproche-toi du sujet.", priority: 3))
            }
        } else if let subject = scene.subjectRect {
            let area = subject.width * subject.height
            if area > 0.75 {
                tips.append(PhotoTip(category: .distance, text: "Recule légèrement pour donner de l'air au sujet.", priority: 2))
            } else if area < 0.04 {
                tips.append(PhotoTip(category: .distance, text: "Rapproche-toi pour mettre le sujet en valeur.", priority: 2))
            }
        }

        // 5. Direction de la lumière
        let diff = l.left - l.right
        if abs(diff) > 0.2 && l.clipped < 0.08 {
            let brighterLeft = diff > 0
            // Scène claire : on cherche la douceur (côté plus sombre) ; sinon le côté le plus lumineux.
            let betterLeft = l.mean > 0.65 ? !brighterLeft : brighterLeft
            tips.append(PhotoTip(category: .light, text: "La lumière est meilleure sur la \(betterLeft ? "gauche" : "droite") : décale-toi de ce côté.", priority: 3))
        }

        // 6. Angles
        if !scene.faces.isEmpty, let pitch = pitchDegrees, pitch < -25 {
            tips.append(PhotoTip(category: .angle, text: "Photographie à hauteur des yeux pour un rendu plus naturel.", priority: 1))
        } else if !labels.isDisjoint(with: foodLabels) {
            tips.append(PhotoTip(category: .angle, text: "Plat : essaie la vue du dessus ou un angle à 45°.", priority: 1))
        } else if !labels.isDisjoint(with: architectureLabels) {
            tips.append(PhotoTip(category: .angle, text: "Architecture : un angle bas accentue les lignes.", priority: 1))
        } else if !labels.isDisjoint(with: landscapeLabels) && scene.faces.isEmpty {
            tips.append(PhotoTip(category: .angle, text: "Paysage : ajoute un premier plan pour la profondeur.", priority: 1))
        }

        // 7. Style conseillé
        if let style = suggestedStyle(for: scene) {
            tips.append(PhotoTip(category: .style, text: "Style conseillé : \(style.name).", priority: 1, lookID: style.id))
        }

        return tips.sorted { $0.priority > $1.priority }
    }

    /// Style photographique adapté à la scène.
    static func suggestedStyle(for scene: SceneAnalysis) -> (id: String, name: String)? {
        let labels = Set(scene.labels)
        if scene.luma.mean < 0.15 { return ("cinema", "Cinema") }
        if !scene.faces.isEmpty { return ("portra", "Portra-inspired") }
        if !labels.isDisjoint(with: sunsetLabels) { return ("goldenHour", "Golden Hour") }
        if !labels.isDisjoint(with: urbanLabels) { return ("urban", "Urban") }
        if !labels.isDisjoint(with: foodLabels) { return ("warmFilm", "Warm Film") }
        if !labels.isDisjoint(with: landscapeLabels) { return ("fuji", "Fuji-inspired") }
        return ("natural", "Natural")
    }

    /// Conseil affiché en direct : le plus prioritaire hors style.
    static func liveTip(from tips: [PhotoTip]) -> PhotoTip? {
        tips.first { $0.category != .style && $0.category != .angle }
    }
}
