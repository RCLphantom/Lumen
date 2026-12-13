import CoreGraphics
import QuartzCore
import SwiftUI
import Vision

// MARK: - Géométrie viseur / image (pure, testable)

/// Conversions entre les coordonnées de l'image caméra (rapport 3:4, origine en haut à gauche, 0...1)
/// et celles du viseur, qui affiche l'image en « remplissage » (une partie peut être rognée).
enum ViewGeometry {
    /// Partie de l'image visible dans le viseur (coordonnées normalisées de l'image).
    static func visibleRect(bufferAspect: CGFloat, viewAspect: CGFloat) -> CGRect {
        guard bufferAspect > 0, viewAspect > 0 else { return CGRect(x: 0, y: 0, width: 1, height: 1) }
        if viewAspect <= bufferAspect {
            let w = viewAspect / bufferAspect
            return CGRect(x: (1 - w) / 2, y: 0, width: w, height: 1)
        } else {
            let h = bufferAspect / viewAspect
            return CGRect(x: 0, y: (1 - h) / 2, width: 1, height: h)
        }
    }

    static func bufferToView(_ r: CGRect, visible v: CGRect) -> CGRect {
        CGRect(x: (r.minX - v.minX) / v.width, y: (r.minY - v.minY) / v.height,
               width: r.width / v.width, height: r.height / v.height)
    }

    static func viewToBuffer(_ r: CGRect, visible v: CGRect) -> CGRect {
        CGRect(x: v.minX + r.minX * v.width, y: v.minY + r.minY * v.height,
               width: r.width * v.width, height: r.height * v.height)
    }
}

// MARK: - Composition

enum CompositionPlanner {
    /// Propose un cadre de même forme que le viseur autour d'un sujet (coordonnées du viseur, 0...1).
    /// En coordonnées normalisées, un cadre de même forme que le viseur a une largeur égale à sa hauteur.
    /// Le sujet occupe environ 55 % du cadre et se place sur un tiers.
    static func frame(forSubject subject: CGRect) -> CGRect {
        let side = max(subject.width, subject.height)
        let w = min(0.92, max(0.3, side / 0.55))
        let px: CGFloat = subject.midX < 0.5 ? 1.0 / 3.0 : 2.0 / 3.0
        let py: CGFloat = 0.45
        var x = subject.midX - px * w
        var y = subject.midY - py * w
        x = min(max(0, x), 1 - w)
        y = min(max(0, y), 1 - w)
        return CGRect(x: x, y: y, width: w, height: w)
    }
}

struct FramingAdvice: Equatable {
    /// Multiplicateur de zoom qui ferait remplir le viseur par le cadre.
    var fitMultiplier: Double
    /// Multiplicateur sûr : le cadre reste entièrement visible après le zoom.
    var safeMultiplier: Double
    var aligned: Bool
    var text: String
}

enum FramingMath {
    static func advice(target: CGRect, zoom: Double, maxZoom: Double) -> FramingAdvice {
        let side = Double(max(target.width, target.height))
        let fit = side > 0.01 ? 1.0 / side : 1.0
        let dx = Double(target.midX) - 0.5
        let dy = Double(target.midY) - 0.5
        let extent = max(abs(dx) + Double(target.width) / 2, abs(dy) + Double(target.height) / 2)
        let safe = max(1.0, min(fit, extent > 0.01 ? 0.5 / extent : fit))
        let centered = abs(dx) < 0.06 && abs(dy) < 0.06
        let zoomOK = abs(fit - 1) < 0.1

        if centered && zoomOK {
            return FramingAdvice(fitMultiplier: fit, safeMultiplier: safe, aligned: true, text: "Parfait. Déclenche maintenant.")
        }
        if !centered {
            let text: String
            if abs(dx) >= abs(dy) {
                text = dx > 0 ? "Oriente le téléphone vers la droite." : "Oriente le téléphone vers la gauche."
            } else {
                text = dy > 0 ? "Oriente le téléphone vers le bas." : "Oriente le téléphone vers le haut."
            }
            return FramingAdvice(fitMultiplier: fit, safeMultiplier: safe, aligned: false, text: text)
        }
        let wanted = zoom * fit
        let text = wanted <= maxZoom + 0.01
            ? String(format: "Zoome jusqu'à %.1f×.", wanted).replacingOccurrences(of: ".", with: ",")
            : "Rapproche-toi du sujet."
        return FramingAdvice(fitMultiplier: fit, safeMultiplier: safe, aligned: false, text: text)
    }
}

// MARK: - Suivi du cadre (Vision)

/// Suit le contenu du cadre quand le téléphone bouge. Appelé depuis la file d'analyse vidéo.
final class FramingTracker {
    private let lock = NSLock()
    private var handler = VNSequenceRequestHandler()
    private var observation: VNDetectedObjectObservation?

    var isTracking: Bool {
        lock.lock(); defer { lock.unlock() }
        return observation != nil
    }

    /// `rect` : coordonnées de l'image (origine en haut à gauche, 0...1).
    func start(rect: CGRect) {
        lock.lock(); defer { lock.unlock() }
        handler = VNSequenceRequestHandler()
        let bottomLeft = CGRect(x: rect.minX, y: 1 - rect.maxY, width: rect.width, height: rect.height)
        observation = VNDetectedObjectObservation(boundingBox: bottomLeft)
    }

    func stop() {
        lock.lock(); defer { lock.unlock() }
        observation = nil
    }

    func track(_ buffer: CVPixelBuffer) -> (rect: CGRect, confidence: Float)? {
        lock.lock()
        let current = observation
        let seq = handler
        lock.unlock()
        guard let current else { return nil }

        let request = VNTrackObjectRequest(detectedObjectObservation: current)
        request.trackingLevel = .fast
        do { try seq.perform([request], on: buffer, orientation: .up) } catch { return nil }
        guard let result = request.results?.first as? VNDetectedObjectObservation else { return nil }

        lock.lock()
        if observation != nil { observation = result }
        lock.unlock()
        let b = result.boundingBox
        return (CGRect(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height), result.confidence)
    }
}

// MARK: - État affiché

/// État du « coach de cadrage » : cadre jaune dessiné ou trouvé par le scan, puis guidage.
final class FramingGuide: ObservableObject {
    enum Phase { case idle, sizing, locked }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var target: CGRect?
    @Published private(set) var hint: String?
    @Published private(set) var aligned = false
    @Published private(set) var scanning = false

    func setScanning(_ value: Bool) { scanning = value }

    func sizing(_ rect: CGRect) {
        phase = .sizing
        target = rect
        aligned = false
        hint = "Dessine le cadre. Il se verrouille quand tu relâches."
    }

    func lock(_ rect: CGRect) {
        phase = .locked
        target = rect
        aligned = false
        hint = nil
    }

    func update(_ rect: CGRect, advice: FramingAdvice) {
        target = rect
        hint = advice.text
        aligned = advice.aligned
    }

    func lost() {
        aligned = false
        hint = "Cadre perdu. Touche ↻ pour recommencer."
    }

    func reset() {
        phase = .idle
        target = nil
        hint = nil
        aligned = false
        scanning = false
    }
}
