import CoreImage
import Vision

/// Mode Portrait LOGICIEL : segmentation des personnes (Vision) puis flou d'arrière-plan (Core Image).
/// Ce n'est pas le Portrait matériel à profondeur de l'app Appareil photo d'Apple : il ne fonctionne
/// que pour les personnes et la qualité dépend de la scène.
enum PortraitEffect {

    /// Retourne `nil` si aucune personne n'est détectée (la photo est alors enregistrée sans flou).
    static func apply(to image: CIImage) -> CIImage? {
        let request = VNGeneratePersonSegmentationRequest()
        request.qualityLevel = .accurate
        request.outputPixelFormat = kCVPixelFormatType_OneComponent8
        let handler = VNImageRequestHandler(ciImage: image, options: [:])
        do { try handler.perform([request]) } catch { return nil }
        guard let buffer = request.results?.first?.pixelBuffer else { return nil }

        let extent = image.extent
        var mask = CIImage(cvPixelBuffer: buffer)
        mask = mask.transformed(by: CGAffineTransform(scaleX: extent.width / mask.extent.width,
                                                      y: extent.height / mask.extent.height))
        guard coverage(of: mask) > 0.02 else { return nil }

        // Adoucit légèrement le contour du masque.
        let softMask = mask.clampedToExtent()
            .applyingGaussianBlur(sigma: max(1.5, Double(max(extent.width, extent.height)) * 0.0012))
            .cropped(to: extent)

        let sigma = Double(max(extent.width, extent.height)) * 0.006
        let blurred = image.clampedToExtent().applyingGaussianBlur(sigma: sigma).cropped(to: extent)
        return image.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: blurred,
            kCIInputMaskImageKey: softMask
        ]).cropped(to: extent)
    }

    /// Part moyenne du masque (0...1).
    static func coverage(of mask: CIImage) -> Double {
        let avg = mask.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: mask.extent)])
        var px = [UInt8](repeating: 0, count: 4)
        SharedCI.context.render(avg, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                                format: .RGBA8, colorSpace: nil)
        return Double(px[0]) / 255.0
    }
}
