import CoreImage
import ImageIO
import UIKit

/// Légende de la « Fiche » : appareil et réglages de prise de vue.
struct PhotoCaption: Equatable {
    var title: String        // « Shot on iPhone 11 Apple »
    var device: String       // « iPhone 11 »
    var details: String      // « 26mm  f/1.8  1/120s  ISO 64 »

    static func from(properties: [String: Any]) -> PhotoCaption {
        let exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any] ?? [:]
        let tiff = properties[kCGImagePropertyTIFFDictionary as String] as? [String: Any] ?? [:]
        let make = (tiff[kCGImagePropertyTIFFMake as String] as? String) ?? "Apple"
        let model = (tiff[kCGImagePropertyTIFFModel as String] as? String) ?? "iPhone"

        var parts: [String] = []
        if let eq = exif[kCGImagePropertyExifFocalLenIn35mmFilm as String] as? Double {
            parts.append("\(Int(eq.rounded()))mm")
        } else if let fl = exif[kCGImagePropertyExifFocalLength as String] as? Double {
            parts.append("\(Int(fl.rounded()))mm")
        }
        if let f = exif[kCGImagePropertyExifFNumber as String] as? Double { parts.append(String(format: "f/%.1f", f)) }
        if let t = exif[kCGImagePropertyExifExposureTime as String] as? Double, t > 0 {
            parts.append(t >= 1 ? String(format: "%.1fs", t) : "1/\(Int((1 / t).rounded()))s")
        }
        if let isos = exif[kCGImagePropertyExifISOSpeedRatings as String] as? [Int], let iso = isos.first {
            parts.append("ISO \(iso)")
        }
        return PhotoCaption(title: "Shot on \(model) \(make)", device: model, details: parts.joined(separator: "   "))
    }
}

/// Texte du tampon dateur (style appareil argentique).
enum DateStamp {
    static func text(from properties: [String: Any], fallback: Date = Date()) -> String {
        let exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any] ?? [:]
        if let raw = exif[kCGImagePropertyExifDateTimeOriginal as String] as? String {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyy:MM:dd HH:mm:ss"
            if let date = f.date(from: raw) { return format(date) }
        }
        return format(fallback)
    }

    static func format(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "''yy  MM  dd"
        return f.string(from: date)
    }
}

/// Dessine tampon dateur et bordures (Core Graphics, aucune ressource externe).
enum FrameRenderer {

    /// Épaisseurs relatives au côté court : (côtés/haut, bas).
    static func borders(for style: FrameStyle) -> (side: CGFloat, bottom: CGFloat) {
        switch style {
        case .none: return (0, 0)
        case .white: return (0.05, 0.05)
        case .paper: return (0.06, 0.10)
        case .black: return (0.05, 0.05)
        case .negative: return (0.07, 0.07)
        case .card: return (0.035, 0.17)
        }
    }

    static func addDateStamp(to image: CIImage, text: String) -> CIImage {
        guard let cg = SharedCI.context.createCGImage(image, from: image.extent.integral) else { return image }
        let size = CGSize(width: cg.width, height: cg.height)
        let result = render(size: size) { ctx in
            UIImage(cgImage: cg).draw(in: CGRect(origin: .zero, size: size))
            let fontSize = min(size.width, size.height) * 0.032
            let font = UIFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .semibold)
            let shadow = NSShadow()
            shadow.shadowColor = UIColor(red: 1, green: 0.4, blue: 0.0, alpha: 0.8)
            shadow.shadowBlurRadius = fontSize * 0.35
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: UIColor(red: 1.0, green: 0.62, blue: 0.16, alpha: 0.95),
                .shadow: shadow
            ]
            let textSize = (text as NSString).size(withAttributes: attrs)
            let margin = min(size.width, size.height) * 0.04
            (text as NSString).draw(at: CGPoint(x: size.width - textSize.width - margin,
                                                y: size.height - textSize.height - margin), withAttributes: attrs)
        }
        return CIImage(cgImage: result)
    }

    static func apply(_ style: FrameStyle, to image: CIImage, caption: PhotoCaption) -> CIImage {
        guard style != .none, let cg = SharedCI.context.createCGImage(image, from: image.extent.integral) else { return image }
        let photoSize = CGSize(width: cg.width, height: cg.height)
        let unit = min(photoSize.width, photoSize.height)
        let b = borders(for: style)
        let side = (unit * b.side).rounded()
        let bottom = (unit * b.bottom).rounded()
        let canvas = CGSize(width: photoSize.width + side * 2, height: photoSize.height + side + bottom)

        let result = render(size: canvas) { _ in
            background(for: style).setFill()
            UIRectFill(CGRect(origin: .zero, size: canvas))
            UIImage(cgImage: cg).draw(in: CGRect(x: side, y: side, width: photoSize.width, height: photoSize.height))

            switch style {
            case .card:
                drawCard(caption: caption, canvas: canvas, photoBottom: side + photoSize.height, side: side, unit: unit)
            case .negative:
                drawNegativeText(canvas: canvas, photoBottom: side + photoSize.height, bottom: bottom, side: side, unit: unit)
            default:
                break
            }
        }
        return CIImage(cgImage: result)
    }

    private static func background(for style: FrameStyle) -> UIColor {
        switch style {
        case .white, .card: return UIColor(white: 0.99, alpha: 1)
        case .paper: return UIColor(red: 0.95, green: 0.92, blue: 0.85, alpha: 1)
        case .black, .negative: return UIColor(white: 0.03, alpha: 1)
        case .none: return .clear
        }
    }

    private static func drawCard(caption: PhotoCaption, canvas: CGSize, photoBottom: CGFloat, side: CGFloat, unit: CGFloat) {
        let titleSize = unit * 0.024
        let detailSize = unit * 0.019
        let regular = UIFont.systemFont(ofSize: titleSize, weight: .regular)
        let bold = UIFont.systemFont(ofSize: titleSize, weight: .bold)
        let gray = UIColor(white: 0.45, alpha: 1)

        // « Shot on » (normal) + modèle (gras) + marque (normal)
        let title = NSMutableAttributedString(string: "Shot on ", attributes: [.font: regular, .foregroundColor: gray])
        title.append(NSAttributedString(string: caption.device, attributes: [.font: bold, .foregroundColor: UIColor.black]))
        let makeText = caption.title.replacingOccurrences(of: "Shot on \(caption.device) ", with: "")
        title.append(NSAttributedString(string: " " + makeText, attributes: [.font: regular, .foregroundColor: gray]))

        let titleRect = title.boundingRect(with: CGSize(width: canvas.width, height: 200), options: [], context: nil)
        let y = photoBottom + unit * 0.045
        title.draw(at: CGPoint(x: (canvas.width - titleRect.width) / 2, y: y))

        let detailFont = UIFont.monospacedDigitSystemFont(ofSize: detailSize, weight: .regular)
        let attrs: [NSAttributedString.Key: Any] = [.font: detailFont, .foregroundColor: UIColor(white: 0.55, alpha: 1)]
        let detail = caption.details as NSString
        let detailWidth = detail.size(withAttributes: attrs).width
        detail.draw(at: CGPoint(x: (canvas.width - detailWidth) / 2, y: y + titleRect.height + unit * 0.012), withAttributes: attrs)
    }

    private static func drawNegativeText(canvas: CGSize, photoBottom: CGFloat, bottom: CGFloat, side: CGFloat, unit: CGFloat) {
        let font = UIFont.monospacedDigitSystemFont(ofSize: unit * 0.02, weight: .medium)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor(red: 1.0, green: 0.62, blue: 0.16, alpha: 0.9)]
        let text = "▸ 12      LUMEN 400      12A" as NSString
        let size = text.size(withAttributes: attrs)
        text.draw(at: CGPoint(x: side, y: photoBottom + (bottom - size.height) / 2), withAttributes: attrs)
    }

    private static func render(size: CGSize, draw: (CGContext) -> Void) -> CGImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let image = renderer.image { ctx in draw(ctx.cgContext) }
        return image.cgImage!
    }
}
