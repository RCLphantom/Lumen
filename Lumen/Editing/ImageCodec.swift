import CoreImage
import ImageIO
import UniformTypeIdentifiers

enum SharedCI {
    static let context = CIContext(options: [.cacheIntermediates: false])
}

/// Décodage / encodage JPEG et HEIF en conservant les métadonnées EXIF.
enum ImageCodec {

    struct Decoded {
        let image: CIImage          // orientation appliquée (image « droite »)
        let properties: [String: Any]
    }

    static func decode(_ data: Data) -> Decoded? {
        guard let image = CIImage(data: data, options: [.applyOrientationProperty: true]) else { return nil }
        var props: [String: Any] = [:]
        if let src = CGImageSourceCreateWithData(data as CFData, nil),
           let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [String: Any] {
            props = p
        }
        return Decoded(image: image, properties: props)
    }

    /// Encode une image Core Image. L'orientation est mise à « normal » puisque les pixels sont déjà droits.
    static func encode(_ image: CIImage, heif: Bool, quality: Double = 0.95, properties: [String: Any] = [:]) throws -> (data: Data, isHEIF: Bool) {
        let extent = image.extent.integral
        let colorSpace = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let cg = SharedCI.context.createCGImage(image, from: extent, format: .RGBA8, colorSpace: colorSpace) else {
            throw LumenError.encodeFailed
        }
        return try encode(cgImage: cg, heif: heif, quality: quality, properties: properties)
    }

    static func encode(cgImage: CGImage, heif: Bool, quality: Double, properties: [String: Any]) throws -> (data: Data, isHEIF: Bool) {
        var props = properties
        props[kCGImagePropertyOrientation as String] = 1
        props.removeValue(forKey: kCGImagePropertyPixelWidth as String)
        props.removeValue(forKey: kCGImagePropertyPixelHeight as String)
        if var tiff = props[kCGImagePropertyTIFFDictionary as String] as? [String: Any] {
            tiff[kCGImagePropertyTIFFOrientation as String] = 1
            props[kCGImagePropertyTIFFDictionary as String] = tiff
        }
        props[kCGImageDestinationLossyCompressionQuality as String] = quality

        func write(_ type: UTType) -> Data? {
            let out = NSMutableData()
            guard let dest = CGImageDestinationCreateWithData(out, type.identifier as CFString, 1, nil) else { return nil }
            CGImageDestinationAddImage(dest, cgImage, props as CFDictionary)
            return CGImageDestinationFinalize(dest) ? out as Data : nil
        }

        if heif, let data = write(.heic) { return (data, true) }
        if let data = write(.jpeg) { return (data, false) }
        throw LumenError.encodeFailed
    }
}
