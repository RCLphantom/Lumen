import CoreImage
import ImageIO
import XCTest
@testable import Lumen

final class EditSettingsTests: XCTestCase {
    func testIdentity() {
        XCTAssertTrue(EditSettings().isIdentity)
        var s = EditSettings(); s.exposure = 0.5
        XCTAssertFalse(s.isIdentity)
    }

    func testCodableRoundTrip() throws {
        var s = EditSettings()
        s.exposure = 1.2; s.filterID = "noir"; s.cropAspect = .r169; s.rotationQuarterTurns = 3
        let data = try JSONEncoder().encode(s)
        XCTAssertEqual(try JSONDecoder().decode(EditSettings.self, from: data), s)
    }

    func testInscribedScale() {
        XCTAssertEqual(GeometryMath.inscribedScale(width: 100, height: 100, angle: 0), 1, accuracy: 0.0001)
        XCTAssertEqual(GeometryMath.inscribedScale(width: 100, height: 100, angle: .pi / 4), 0.7071, accuracy: 0.001)
        XCTAssertLessThan(GeometryMath.inscribedScale(width: 400, height: 300, angle: 0.1), 1)
    }

    func testCropRect() {
        let size = CGSize(width: 400, height: 300)
        let square = GeometryMath.cropRect(size: size, aspect: 1, zoom: 1, offsetX: 0, offsetY: 0)
        XCTAssertEqual(square.width, 300, accuracy: 0.01)
        XCTAssertEqual(square.minX, 50, accuracy: 0.01)
        let zoomed = GeometryMath.cropRect(size: size, aspect: nil, zoom: 2, offsetX: 1, offsetY: 0)
        XCTAssertEqual(zoomed.width, 200, accuracy: 0.01)
        XCTAssertEqual(zoomed.maxX, 400, accuracy: 0.01)
    }
}

final class ImageEditorTests: XCTestCase {
    func testIdentityKeepsImage() {
        let img = TestImages.solid(0.5, 0.5, 0.5)
        XCTAssertEqual(ImageEditor.render(img, settings: EditSettings()).extent, img.extent)
    }

    func testExposureBrightens() {
        let img = TestImages.solid(0.3, 0.3, 0.3)
        var s = EditSettings(); s.exposure = 1
        let before = TestImages.average(img).r
        let after = TestImages.average(ImageEditor.render(img, settings: s)).r
        XCTAssertGreaterThan(after, before + 10)
    }

    func testDesaturationMakesGray() {
        let img = TestImages.solid(0.9, 0.2, 0.2)
        var s = EditSettings(); s.saturation = -1
        let c = TestImages.average(ImageEditor.render(img, settings: s))
        XCTAssertEqual(c.r, c.g, accuracy: 4)
        XCTAssertEqual(c.g, c.b, accuracy: 4)
    }

    func testQuarterTurnSwapsDimensions() {
        let img = TestImages.solid(0.5, 0.5, 0.5, width: 64, height: 32)
        var s = EditSettings(); s.rotationQuarterTurns = 1
        let out = ImageEditor.render(img, settings: s).extent
        XCTAssertEqual(out.width, 32, accuracy: 0.5)
        XCTAssertEqual(out.height, 64, accuracy: 0.5)
    }

    func testSquareCrop() {
        let img = TestImages.solid(0.5, 0.5, 0.5, width: 64, height: 32)
        var s = EditSettings(); s.cropAspect = .r11
        let out = ImageEditor.render(img, settings: s).extent
        XCTAssertEqual(out.width, 32, accuracy: 0.5)
        XCTAssertEqual(out.height, 32, accuracy: 0.5)
    }

    func testStraightenCropsInside() {
        let img = TestImages.solid(0.5, 0.5, 0.5, width: 100, height: 100)
        var s = EditSettings(); s.straightenDegrees = 10
        let out = ImageEditor.render(img, settings: s).extent
        XCTAssertLessThan(out.width, 100)
        XCTAssertEqual(out.width, out.height, accuracy: 0.5)
    }

    func testGrainAndVignetteKeepExtent() {
        let img = TestImages.solid(0.5, 0.5, 0.5)
        var s = EditSettings(); s.grain = 0.6; s.vignette = 0.6
        XCTAssertEqual(ImageEditor.render(img, settings: s).extent.size, img.extent.size)
    }
}

final class FilterEngineTests: XCTestCase {
    func testLibraryContents() {
        XCTAssertEqual(FilterEngine.looks.count, 11)
        XCTAssertEqual(Set(FilterEngine.looks.map { $0.id }).count, 11)
        XCTAssertNotNil(FilterEngine.look(withID: "noir"))
    }

    func testAllLooksRenderWithSameExtent() {
        let img = TestImages.solid(0.6, 0.4, 0.3)
        for look in FilterEngine.looks {
            let out = FilterEngine.apply(look, to: img)
            XCTAssertEqual(out.extent.size, img.extent.size, "Rendu \(look.name)")
        }
    }

    func testCurveEndpointsAndMonotonicity() {
        let pts = FilterEngine.curvePoints(contrast: 0.5, fade: 0.05, highlightRoll: 0.04)
        XCTAssertEqual(pts.count, 5)
        XCTAssertEqual(pts.first!.y, 0.05, accuracy: 0.001)
        XCTAssertEqual(pts.last!.y, 0.96, accuracy: 0.001)
        for i in 1..<pts.count { XCTAssertGreaterThanOrEqual(pts[i].y, pts[i - 1].y) }
    }

    func testZeroIntensityLeavesImageUnchanged() {
        let img = TestImages.solid(0.6, 0.4, 0.3)
        let out = FilterEngine.apply(FilterEngine.look(withID: "vintage")!, to: img, intensity: 0)
        let a = TestImages.average(img), b = TestImages.average(out)
        XCTAssertEqual(a.r, b.r, accuracy: 1)
        XCTAssertEqual(a.g, b.g, accuracy: 1)
    }

    func testNoirIsGray() {
        let img = TestImages.solid(0.8, 0.3, 0.2)
        let c = TestImages.average(FilterEngine.apply(FilterEngine.look(withID: "noir")!, to: img))
        XCTAssertEqual(c.r, c.g, accuracy: 6)
        XCTAssertEqual(c.g, c.b, accuracy: 6)
    }
}

final class CodecAndMetadataTests: XCTestCase {
    func testJPEGRoundTrip() throws {
        let img = TestImages.solid(0.4, 0.5, 0.6, width: 80, height: 40)
        let encoded = try ImageCodec.encode(img, heif: false, quality: 0.9)
        XCTAssertFalse(encoded.isHEIF)
        let decoded = try XCTUnwrap(ImageCodec.decode(encoded.data))
        XCTAssertEqual(decoded.image.extent.width, 80, accuracy: 0.5)
        XCTAssertEqual(decoded.image.extent.height, 40, accuracy: 0.5)
    }

    func testMetadataParsing() {
        let props: [String: Any] = [
            kCGImagePropertyPixelWidth as String: 4032,
            kCGImagePropertyPixelHeight as String: 3024,
            kCGImagePropertyTIFFDictionary as String: [kCGImagePropertyTIFFMake as String: "Apple", kCGImagePropertyTIFFModel as String: "iPhone 11"],
            kCGImagePropertyExifDictionary as String: [
                kCGImagePropertyExifISOSpeedRatings as String: [100],
                kCGImagePropertyExifExposureTime as String: 0.008,
                kCGImagePropertyExifFNumber as String: 1.8,
                kCGImagePropertyExifFocalLength as String: 4.25
            ]
        ]
        let m = PhotoMetadata.parse(properties: props, byteCount: 2_000_000, uti: "public.jpeg")
        XCTAssertEqual(m.camera, "Apple iPhone 11")
        XCTAssertEqual(m.iso, 100)
        XCTAssertEqual(m.exposure, "1/125 s")
        XCTAssertEqual(m.aperture, "f/1.8")
        XCTAssertTrue(m.dimensions?.contains("4032 × 3024") ?? false)
    }

    func testPostProcessorKeepsOriginalFor43() throws {
        let img = TestImages.solid(0.4, 0.5, 0.6, width: 80, height: 60)
        let jpeg = try ImageCodec.encode(img, heif: false)
        let photo = CapturedPhoto(data: jpeg.data, isHEIF: false)
        let out = try PhotoPostProcessor.process(photo, aspect: .r34, portrait: false)
        XCTAssertEqual(out.data, jpeg.data)
    }

    func testPostProcessorCropsTo11() throws {
        let img = TestImages.solid(0.4, 0.5, 0.6, width: 80, height: 60)
        let jpeg = try ImageCodec.encode(img, heif: false)
        let out = try PhotoPostProcessor.process(CapturedPhoto(data: jpeg.data, isHEIF: false), aspect: .r11, portrait: false)
        let decoded = try XCTUnwrap(ImageCodec.decode(out.data))
        XCTAssertEqual(decoded.image.extent.width, decoded.image.extent.height, accuracy: 1)
    }
}


final class FramesAndCaptionTests: XCTestCase {
    func testDefaultsHaveNoFrame() {
        let s = EditSettings()
        XCTAssertEqual(s.frame, .none)
        XCTAssertFalse(s.dateStamp)
        var edited = s; edited.frame = .card
        XCTAssertFalse(edited.isIdentity)
    }

    func testCodableKeepsFrame() throws {
        var s = EditSettings(); s.frame = .paper; s.dateStamp = true; s.halo = 0.3; s.fade = 0.2
        let decoded = try JSONDecoder().decode(EditSettings.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(decoded, s)
    }

    func testCaptionFromExif() {
        let props: [String: Any] = [
            kCGImagePropertyTIFFDictionary as String: [kCGImagePropertyTIFFMake as String: "Apple", kCGImagePropertyTIFFModel as String: "iPhone 11"],
            kCGImagePropertyExifDictionary as String: [
                kCGImagePropertyExifFocalLenIn35mmFilm as String: 26.0,
                kCGImagePropertyExifFNumber as String: 1.8,
                kCGImagePropertyExifExposureTime as String: 0.008,
                kCGImagePropertyExifISOSpeedRatings as String: [64]
            ]
        ]
        let c = PhotoCaption.from(properties: props)
        XCTAssertEqual(c.title, "Shot on iPhone 11 Apple")
        XCTAssertEqual(c.device, "iPhone 11")
        XCTAssertEqual(c.details, "26mm   f/1.8   1/125s   ISO 64")
    }

    func testDateStampFormat() throws {
        let date = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 13, hour: 12)))
        XCTAssertEqual(DateStamp.format(date), "'26  12  13")
        let props: [String: Any] = [kCGImagePropertyExifDictionary as String: [kCGImagePropertyExifDateTimeOriginal as String: "2026:03:05 10:20:30"]]
        XCTAssertEqual(DateStamp.text(from: props), "'26  03  05")
    }

    func testWhiteFrameAddsBorders() {
        let img = TestImages.solid(0.5, 0.5, 0.5, width: 100, height: 100)
        let out = FrameRenderer.apply(.white, to: img, caption: PhotoCaption(title: "", device: "", details: ""))
        XCTAssertEqual(out.extent.width, 110, accuracy: 0.5)
        XCTAssertEqual(out.extent.height, 110, accuracy: 0.5)
    }

    func testCardFrameAddsCaptionSpace() {
        let img = TestImages.solid(0.5, 0.5, 0.5, width: 100, height: 100)
        let out = FrameRenderer.apply(.card, to: img, caption: PhotoCaption(title: "Shot on iPhone 11 Apple", device: "iPhone 11", details: "26mm"))
        XCTAssertGreaterThan(out.extent.height, out.extent.width)
    }

    func testDateStampKeepsExtent() {
        let img = TestImages.solid(0.5, 0.5, 0.5, width: 64, height: 64)
        XCTAssertEqual(FrameRenderer.addDateStamp(to: img, text: "'26  12  13").extent.size, img.extent.size)
    }

    func testRenderFinalAppliesFrame() {
        let img = TestImages.solid(0.5, 0.5, 0.5, width: 100, height: 100)
        var s = EditSettings(); s.frame = .black
        let out = ImageEditor.renderFinal(img, settings: s, properties: [:])
        XCTAssertGreaterThan(out.extent.width, 100)
    }

    func testFadeLiftsBlacks() {
        let img = TestImages.solid(0.0, 0.0, 0.0)
        var s = EditSettings(); s.fade = 1
        XCTAssertGreaterThan(TestImages.average(ImageEditor.render(img, settings: s)).r, 5)
    }
}
