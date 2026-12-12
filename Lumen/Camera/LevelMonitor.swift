import CoreMotion
import SwiftUI

/// Niveau horizontal / vertical basé sur Core Motion.
final class LevelMonitor: ObservableObject {
    /// Inclinaison de l'horizon en degrés (0 = droit), ramenée au quart de tour le plus proche.
    @Published var rollDegrees: Double = 0
    /// Inclinaison de l'axe de la caméra : 0 = à l'horizontale, -90 = vers le sol, +90 = vers le ciel.
    @Published var pitchDegrees: Double = 0
    /// Téléphone à plat (prise de vue zénithale) : bascule sur le niveau à bulle.
    @Published var isFlat = false
    /// Décalage de la bulle quand le téléphone est à plat (-1...1).
    @Published var bubble = CGPoint.zero

    private let motion = CMMotionManager()
    private var wasLevel = false

    /// Calcul pur, testable : retourne (roll, pitch) en degrés depuis le vecteur gravité.
    static func angles(gx: Double, gy: Double, gz: Double) -> (roll: Double, pitch: Double) {
        let rollRaw = atan2(gx, -gy) * 180 / .pi
        let nearest = (rollRaw / 90).rounded() * 90
        let pitch = asin(max(-1, min(1, gz))) * 180 / .pi
        return (rollRaw - nearest, pitch)
    }

    func start() {
        guard motion.isDeviceMotionAvailable, !motion.isDeviceMotionActive else { return }
        motion.deviceMotionUpdateInterval = 1.0 / 30.0
        motion.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
            guard let self, let g = data?.gravity else { return }
            let (roll, pitch) = Self.angles(gx: g.x, gy: g.y, gz: g.z)
            self.rollDegrees = roll
            self.pitchDegrees = pitch
            self.isFlat = abs(pitch) > 75
            self.bubble = CGPoint(x: max(-1, min(1, g.x * 4)), y: max(-1, min(1, -g.y * 4)))
            let level = self.isFlat
                ? (abs(g.x) < 0.012 && abs(g.y) < 0.012)
                : abs(roll) < 0.7
            if level && !self.wasLevel { Haptics.select() }
            self.wasLevel = level
        }
    }

    func stop() {
        motion.stopDeviceMotionUpdates()
    }
}
