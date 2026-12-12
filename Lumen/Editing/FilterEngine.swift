import CoreImage
import Foundation

/// Rendu inspiré de la photographie argentique, 100 % Core Image.
/// Ces rendus sont des créations originales « inspirées de » : aucun profil ni ressource propriétaire.
struct FilmLook: Identifiable, Equatable {
    let id: String
    let name: String
    var exposure: Double = 0
    var contrast: Double = 0          // -0.5 ... 1
    var saturation: Double = 1        // 0 ... 2
    var temperature: Double = 0       // -1 ... 1
    var tint: Double = 0
    var fade: Double = 0              // relève les noirs (0 ... 0.15)
    var highlightRoll: Double = 0     // adoucit les blancs (0 ... 0.15)
    var bias: [Double] = [0, 0, 0]    // teinte globale subtile (R, G, B)
    var mono = false
    var bloom: Double = 0
    var grain: Double = 0
    var vignette: Double = 0
}

enum FilterEngine {

    static let looks: [FilmLook] = [
        FilmLook(id: "natural", name: "Natural", contrast: 0.15, saturation: 1.05),
        FilmLook(id: "warmFilm", name: "Warm Film", contrast: 0.25, saturation: 1.05, temperature: 0.35, tint: 0.05, fade: 0.03,
                 bias: [0.012, 0.004, -0.012], grain: 0.25, vignette: 0.25),
        FilmLook(id: "kodak", name: "Kodak-inspired", contrast: 0.35, saturation: 1.2, temperature: 0.25, fade: 0.02,
                 bias: [0.010, 0.006, -0.014], grain: 0.3),
        FilmLook(id: "portra", name: "Portra-inspired", contrast: 0.1, saturation: 0.95, temperature: 0.1, tint: 0.05,
                 fade: 0.06, highlightRoll: 0.05, bias: [0.008, 0.004, 0.0], grain: 0.15),
        FilmLook(id: "fuji", name: "Fuji-inspired", contrast: 0.3, saturation: 1.1, temperature: -0.12, tint: -0.08,
                 bias: [-0.004, 0.006, 0.008], grain: 0.2),
        FilmLook(id: "vintage", name: "Vintage", contrast: 0.1, saturation: 0.75, temperature: 0.25, fade: 0.1,
                 bias: [0.02, 0.01, -0.02], grain: 0.4, vignette: 0.5),
        FilmLook(id: "cinema", name: "Cinema", exposure: -0.1, contrast: 0.5, saturation: 0.9, temperature: -0.08, fade: 0.02,
                 bias: [-0.01, 0.0, 0.015], vignette: 0.35),
        FilmLook(id: "noir", name: "Noir & Blanc", contrast: 0.55, saturation: 0, fade: 0.02, mono: true, grain: 0.35, vignette: 0.3),
        FilmLook(id: "softLight", name: "Soft Light", contrast: -0.2, saturation: 0.95, fade: 0.04, bloom: 0.5),
        FilmLook(id: "goldenHour", name: "Golden Hour", contrast: 0.2, saturation: 1.15, temperature: 0.6,
                 bias: [0.02, 0.008, -0.02], bloom: 0.2, vignette: 0.15),
        FilmLook(id: "urban", name: "Urban", contrast: 0.5, saturation: 0.75, temperature: -0.1, fade: 0.03, grain: 0.3, vignette: 0.3)
    ]

    static func look(withID id: String) -> FilmLook? {
        looks.first { $0.id == id }
    }

    /// Courbe de tons à 5 points (x = 0, 0.25, 0.5, 0.75, 1) : contraste en S, noirs relevés, blancs adoucis.
    static func curvePoints(contrast: Double, fade: Double, highlightRoll: Double) -> [CGPoint] {
        let xs: [Double] = [0, 0.25, 0.5, 0.75, 1]
        let amount = max(-0.5, min(1, contrast))
        return xs.map { x in
            let smooth = x * x * (3 - 2 * x)
            let y = x + amount * (smooth - x)
            let mapped = fade + y * (1 - fade - highlightRoll)
            return CGPoint(x: x, y: max(0, min(1, mapped)))
        }
    }

    /// Applique le rendu. `intensity` (0...1) mélange avec l'original.
    static func apply(_ look: FilmLook, to image: CIImage, intensity: Double = 1) -> CIImage {
        guard intensity > 0 else { return image }
        var img = image

        if look.exposure != 0 {
            img = img.applyingFilter("CIExposureAdjust", parameters: ["inputEV": look.exposure])
        }
        if look.mono {
            img = img.applyingFilter("CIColorControls", parameters: ["inputSaturation": 0, "inputContrast": 1, "inputBrightness": 0])
        } else if look.saturation != 1 {
            img = img.applyingFilter("CIColorControls", parameters: ["inputSaturation": look.saturation, "inputContrast": 1, "inputBrightness": 0])
        }
        if look.temperature != 0 || look.tint != 0, !look.mono {
            img = ImageEditor.applyTemperature(img, temperature: look.temperature, tint: look.tint)
        }

        let pts = curvePoints(contrast: look.contrast, fade: look.fade, highlightRoll: look.highlightRoll)
        img = img.applyingFilter("CIToneCurve", parameters: [
            "inputPoint0": CIVector(cgPoint: pts[0]),
            "inputPoint1": CIVector(cgPoint: pts[1]),
            "inputPoint2": CIVector(cgPoint: pts[2]),
            "inputPoint3": CIVector(cgPoint: pts[3]),
            "inputPoint4": CIVector(cgPoint: pts[4])
        ])

        if look.bias.count == 3, look.bias.contains(where: { $0 != 0 }) {
            img = img.applyingFilter("CIColorMatrix", parameters: [
                "inputBiasVector": CIVector(x: CGFloat(look.bias[0]), y: CGFloat(look.bias[1]), z: CGFloat(look.bias[2]), w: 0)
            ])
        }
        if look.bloom > 0 {
            let e = img.extent
            img = img.applyingFilter("CIBloom", parameters: [
                "inputRadius": max(e.width, e.height) * 0.01,
                "inputIntensity": look.bloom
            ]).cropped(to: e)
        }
        if look.grain > 0 { img = ImageEditor.addGrain(to: img, amount: look.grain) }
        if look.vignette > 0 { img = ImageEditor.addVignette(to: img, amount: look.vignette) }

        if intensity < 1 {
            img = image.applyingFilter("CIDissolveTransition", parameters: [
                kCIInputTargetImageKey: img,
                kCIInputTimeKey: min(1, intensity)
            ]).cropped(to: image.extent)
        }
        return img
    }
}
