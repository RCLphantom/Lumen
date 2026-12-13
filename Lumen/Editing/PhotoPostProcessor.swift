import CoreImage

struct ProcessedPhoto {
    var data: Data
    var isHEIF: Bool
    var portraitApplied: Bool
}

/// Traitements après la prise de vue : recadrage au format choisi, flou Portrait.
/// Si rien n'est à faire, les données d'origine sont conservées telles quelles (qualité maximale).
enum PhotoPostProcessor {
    static func process(_ photo: CapturedPhoto, aspect: CaptureAspect, portrait: Bool) throws -> ProcessedPhoto {
        if aspect == .r34 && !portrait {
            return ProcessedPhoto(data: photo.data, isHEIF: photo.isHEIF, portraitApplied: false)
        }
        guard let decoded = ImageCodec.decode(photo.data) else {
            throw LumenError.encodeFailed
        }
        var image = decoded.image
        var portraitApplied = false
        if portrait, let blurred = PortraitEffect.apply(to: image) {
            image = blurred
            portraitApplied = true
        }
        if aspect != .r34 {
            let rect = aspect.cropRect(for: image.extent.size)
            image = image.cropped(to: rect.offsetBy(dx: image.extent.minX, dy: image.extent.minY))
            image = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
        }
        if !portraitApplied && aspect == .r34 {
            return ProcessedPhoto(data: photo.data, isHEIF: photo.isHEIF, portraitApplied: false)
        }
        let encoded = try ImageCodec.encode(image, heif: photo.isHEIF, quality: 0.97, properties: decoded.properties)
        return ProcessedPhoto(data: encoded.data, isHEIF: encoded.isHEIF, portraitApplied: portraitApplied)
    }
}
