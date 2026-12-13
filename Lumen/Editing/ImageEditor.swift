import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit

/// Studio de retouche non destructif : applique `EditSettings` à une image Core Image.
enum ImageEditor {

    /// Si « Chaud / Froid » apparaît inversé sur ton appareil, passe cette valeur à -1.
    static let warmthSign: Double = 1

    // MARK: Pipeline complet

    static func render(_ source: CIImage, settings s: EditSettings) -> CIImage {
        var img = source
        if s.isIdentity { return img }

        img = applyTone(img, s)
        img = applyColor(img, s)
        img = applyDetail(img, s)

        if let id = s.filterID, let look = FilterEngine.look(withID: id) {
            img = FilterEngine.apply(look, to: img, intensity: s.filterIntensity)
        }
        if s.fade > 0 {
            let pts = FilterEngine.curvePoints(contrast: 0, fade: s.fade * 0.12, highlightRoll: s.fade * 0.03)
            img = img.applyingFilter("CIToneCurve", parameters: [
                "inputPoint0": CIVector(cgPoint: pts[0]), "inputPoint1": CIVector(cgPoint: pts[1]),
                "inputPoint2": CIVector(cgPoint: pts[2]), "inputPoint3": CIVector(cgPoint: pts[3]),
                "inputPoint4": CIVector(cgPoint: pts[4])
            ])
        }
        if s.halo > 0 {
            let e = img.extent
            img = img.applyingFilter("CIBloom", parameters: [
                "inputRadius": max(e.width, e.height) * 0.012,
                "inputIntensity": s.halo
            ]).cropped(to: e)
        }
        if s.grain > 0 { img = addGrain(to: img, amount: s.grain) }
        if s.vignette > 0 { img = addVignette(to: img, amount: s.vignette) }

        img = applyGeometry(img, s)
        return img
    }

    /// Rendu complet : retouche, tampon dateur puis bordure. `properties` = métadonnées EXIF de la photo d'origine.
    static func renderFinal(_ source: CIImage, settings s: EditSettings, properties: [String: Any]) -> CIImage {
        var img = render(source, settings: s)
        if s.dateStamp {
            img = FrameRenderer.addDateStamp(to: img, text: DateStamp.text(from: properties))
        }
        if s.frame != .none {
            img = FrameRenderer.apply(s.frame, to: img, caption: PhotoCaption.from(properties: properties))
        }
        return img
    }

    // MARK: Tons

    private static func applyTone(_ input: CIImage, _ s: EditSettings) -> CIImage {
        var img = input
        if s.exposure != 0 {
            img = img.applyingFilter("CIExposureAdjust", parameters: ["inputEV": s.exposure])
        }
        if s.contrast != 0 || s.brightness != 0 {
            img = img.applyingFilter("CIColorControls", parameters: [
                "inputContrast": 1 + s.contrast * 0.6,
                "inputBrightness": s.brightness * 0.25,
                "inputSaturation": 1
            ])
        }
        if s.highlights != 0 || s.shadows != 0 {
            img = img.applyingFilter("CIHighlightShadowAdjust", parameters: [
                "inputHighlightAmount": 1 + min(0, s.highlights),
                "inputShadowAmount": s.shadows
            ])
        }
        return img
    }

    // MARK: Couleur

    private static func applyColor(_ input: CIImage, _ s: EditSettings) -> CIImage {
        var img = input
        if s.saturation != 0 {
            img = img.applyingFilter("CIColorControls", parameters: [
                "inputSaturation": max(0, 1 + s.saturation),
                "inputContrast": 1,
                "inputBrightness": 0
            ])
        }
        if s.vibrance != 0 {
            img = img.applyingFilter("CIVibrance", parameters: ["inputAmount": s.vibrance])
        }
        if s.temperature != 0 || s.tint != 0 {
            img = applyTemperature(img, temperature: s.temperature, tint: s.tint)
        }
        return img
    }

    static func applyTemperature(_ img: CIImage, temperature: Double, tint: Double) -> CIImage {
        // La source est « déclarée » plus bleue (chaud) ou plus chaude (froid) qu'un blanc neutre à 6500 K,
        // ce qui décale le rendu dans la direction voulue.
        let neutral = CIVector(x: 6500 + CGFloat(temperature * warmthSign * 2500), y: CGFloat(tint * 100))
        let target = CIVector(x: 6500, y: 0)
        return img.applyingFilter("CITemperatureAndTint", parameters: [
            "inputNeutral": neutral,
            "inputTargetNeutral": target
        ])
    }

    // MARK: Détails

    private static func applyDetail(_ input: CIImage, _ s: EditSettings) -> CIImage {
        var img = input
        let longSide = max(input.extent.width, input.extent.height)
        if s.clarity > 0 {
            img = img.applyingFilter("CIUnsharpMask", parameters: [
                "inputRadius": max(2, longSide * 0.012),
                "inputIntensity": s.clarity * 0.8
            ])
        }
        if s.sharpness > 0 {
            img = img.applyingFilter("CISharpenLuminance", parameters: [
                "inputSharpness": s.sharpness * 1.5,
                "inputRadius": max(1.0, longSide / 2400)
            ])
        }
        return img
    }

    // MARK: Grain argentique

    static func addGrain(to image: CIImage, amount: Double) -> CIImage {
        let extent = image.extent
        guard amount > 0, let noise = CIFilter(name: "CIRandomGenerator")?.outputImage else { return image }
        let a = CGFloat(min(1, amount)) * 0.9
        // Bruit gris centré sur 0,5, légèrement agrandi pour un grain plus organique.
        let gray = noise
            .transformed(by: CGAffineTransform(scaleX: 1.4, y: 1.4))
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: a, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: a, y: 0, z: 0, w: 0),
                "inputBVector": CIVector(x: a, y: 0, z: 0, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputBiasVector": CIVector(x: 0.5 - a / 2, y: 0.5 - a / 2, z: 0.5 - a / 2, w: 1)
            ])
            .cropped(to: extent)
        return gray.applyingFilter("CISoftLightBlendMode", parameters: [kCIInputBackgroundImageKey: image])
            .cropped(to: extent)
    }

    // MARK: Vignettage

    static func addVignette(to image: CIImage, amount: Double) -> CIImage {
        let e = image.extent
        guard amount > 0 else { return image }
        return image.applyingFilter("CIVignetteEffect", parameters: [
            "inputCenter": CIVector(x: e.midX, y: e.midY),
            "inputRadius": min(e.width, e.height) * 0.75,
            "inputIntensity": min(1, amount) * 1.2,
            "inputFalloff": 0.6
        ])
    }

    // MARK: Géométrie (rotation, redressement, recadrage)

    static func applyGeometry(_ input: CIImage, _ s: EditSettings) -> CIImage {
        var img = normalizeOrigin(input)

        let turns = ((s.rotationQuarterTurns % 4) + 4) % 4
        if turns != 0 {
            img = normalizeOrigin(img.transformed(by: CGAffineTransform(rotationAngle: CGFloat(turns) * .pi / 2)))
        }

        if abs(s.straightenDegrees) > 0.01 {
            let e = img.extent
            let angle = CGFloat(s.straightenDegrees) * .pi / 180
            let center = CGPoint(x: e.midX, y: e.midY)
            var t = CGAffineTransform(translationX: center.x, y: center.y)
            t = t.rotated(by: angle)
            t = t.translatedBy(x: -center.x, y: -center.y)
            let scale = GeometryMath.inscribedScale(width: e.width, height: e.height, angle: angle)
            let w = e.width * scale, h = e.height * scale
            let rect = CGRect(x: center.x - w / 2, y: center.y - h / 2, width: w, height: h)
            img = normalizeOrigin(img.transformed(by: t).cropped(to: rect))
        }

        let e = img.extent
        let rect = GeometryMath.cropRect(size: e.size,
                                         aspect: s.cropAspect.ratio(for: e.size),
                                         zoom: s.cropZoom,
                                         offsetX: s.cropOffsetX,
                                         offsetY: s.cropOffsetY)
        if rect.size != e.size {
            img = normalizeOrigin(img.cropped(to: rect))
        }
        return img
    }

    private static func normalizeOrigin(_ image: CIImage) -> CIImage {
        let e = image.extent
        if e.origin == .zero { return image }
        return image.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
    }

    // MARK: Utilitaires

    /// Version réduite pour l'aperçu en direct.
    static func proxy(of image: CIImage, maxDimension: CGFloat = 1600) -> CIImage {
        let e = image.extent
        let longSide = max(e.width, e.height)
        guard longSide > maxDimension else { return image }
        let scale = maxDimension / longSide
        return normalizeOrigin(image.transformed(by: CGAffineTransform(scaleX: scale, y: scale)))
    }

    static func uiImage(from image: CIImage) -> UIImage? {
        let e = image.extent.integral
        guard let cg = SharedCI.context.createCGImage(image, from: e) else { return nil }
        return UIImage(cgImage: cg)
    }
}
