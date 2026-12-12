import CoreImage
import XCTest
@testable import Lumen

enum TestImages {
    static func solid(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, width: CGFloat = 64, height: CGFloat = 64) -> CIImage {
        CIImage(color: CIColor(red: r, green: g, blue: b)).cropped(to: CGRect(x: 0, y: 0, width: width, height: height))
    }

    /// Couleur moyenne (0...255) d'une image.
    static func average(_ image: CIImage) -> (r: Int, g: Int, b: Int) {
        let avg = image.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: image.extent)])
        var px = [UInt8](repeating: 0, count: 4)
        SharedCI.context.render(avg, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                                format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return (Int(px[0]), Int(px[1]), Int(px[2]))
    }
}
