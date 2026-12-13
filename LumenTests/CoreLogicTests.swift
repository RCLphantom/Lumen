import AVFoundation
import XCTest
@testable import Lumen

final class DeviceCapabilitiesTests: XCTestCase {
    func testMacroUnavailableByDefaultWithReason() {
        let caps = DeviceCapabilities()
        let a = caps.availability(for: .macro)
        XCTAssertFalse(a.isAvailable)
        XCTAssertNotNil(a.reason)
    }

    func testMacroAvailableWhenSupported() {
        var caps = DeviceCapabilities()
        caps.supportsMacro = true
        XCTAssertTrue(caps.availability(for: .macro).isAvailable)
    }

    func testProRequiresManualExposure() {
        var caps = DeviceCapabilities()
        XCTAssertFalse(caps.availability(for: .pro).isAvailable)
        caps.supportsManualExposure = true
        XCTAssertTrue(caps.availability(for: .pro).isAvailable)
    }

    func testPhotoAndVideoAlwaysAvailable() {
        let caps = DeviceCapabilities()
        XCTAssertTrue(caps.availability(for: .photo).isAvailable)
        XCTAssertTrue(caps.availability(for: .video).isAvailable)
    }

    func testVideoQualitiesFollowCapabilities() {
        var caps = DeviceCapabilities()
        caps.supports1080Video = true
        caps.supports4KVideo = false
        XCTAssertEqual(caps.availableVideoQualities, [.hd720, .hd1080])
        caps.supports4KVideo = true
        XCTAssertEqual(caps.availableVideoQualities, [.hd720, .hd1080, .uhd4k])
    }

    func testFriendlyModelNames() {
        XCTAssertEqual(DeviceCapabilities.friendlyModelName("iPhone12,1"), "iPhone 11")
        XCTAssertEqual(DeviceCapabilities.friendlyModelName("iPhone17,5"), "iPhone 16e")
    }
}

final class CaptureAspectTests: XCTestCase {
    func testLandscape169() {
        let r = CaptureAspect.r916.cropRect(for: CGSize(width: 4000, height: 3000))
        XCTAssertEqual(r.width, 4000, accuracy: 0.5)
        XCTAssertEqual(r.height, 2250, accuracy: 0.5)
        XCTAssertEqual(r.minY, 375, accuracy: 0.5)
    }

    func testPortraitSquare() {
        let r = CaptureAspect.r11.cropRect(for: CGSize(width: 3000, height: 4000))
        XCTAssertEqual(r.width, 3000, accuracy: 0.5)
        XCTAssertEqual(r.height, 3000, accuracy: 0.5)
        XCTAssertEqual(r.minY, 500, accuracy: 0.5)
    }

    func testPortrait169() {
        let r = CaptureAspect.r916.cropRect(for: CGSize(width: 3000, height: 4000))
        XCTAssertEqual(r.width, 2250, accuracy: 0.5)
        XCTAssertEqual(r.height, 4000, accuracy: 0.5)
    }

    func testFourFiveCropsHeight() {
        let r = CaptureAspect.r45.cropRect(for: CGSize(width: 3000, height: 4000))
        XCTAssertEqual(r.width, 3000, accuracy: 0.5)
        XCTAssertEqual(r.height, 3750, accuracy: 0.5)
    }

    func testCycle() {
        XCTAssertEqual(CaptureAspect.r34.next, .r45)
        XCTAssertEqual(CaptureAspect.r916.next, .r34)
    }
}

final class ExposureControllerTests: XCTestCase {
    func testShutterLabels() {
        XCTAssertEqual(ExposureController.shutterLabel(1.0 / 125.0), "1/125")
        XCTAssertEqual(ExposureController.shutterLabel(0.5), "1/2")
        XCTAssertEqual(ExposureController.shutterLabel(2), "2\"")
    }

    func testAvailableSpeedsRespectRange() {
        let speeds = ExposureController.availableShutterSpeeds(in: (1.0 / 1000.0)...(1.0 / 30.0))
        XCTAssertTrue(speeds.contains(1.0 / 125.0))
        XCTAssertFalse(speeds.contains(1.0 / 8000.0))
        XCTAssertFalse(speeds.contains(1.0))
    }

    func testISOClamp() {
        XCTAssertEqual(ExposureController.clamp(iso: 10, in: 25...1600), 25)
        XCTAssertEqual(ExposureController.clamp(iso: 5000, in: 25...1600), 1600)
        XCTAssertEqual(ExposureController.clamp(iso: 200, in: 25...1600), 200)
    }
}

final class WhiteBalanceControllerTests: XCTestCase {
    func testGainsAreClamped() {
        let g = AVCaptureDevice.WhiteBalanceGains(redGain: 0.5, greenGain: 1, blueGain: 9)
        let n = WhiteBalanceController.normalized(g, maxGain: 4)
        XCTAssertEqual(n.redGain, 1)
        XCTAssertEqual(n.greenGain, 1)
        XCTAssertEqual(n.blueGain, 4)
    }

    func testPresetKelvin() {
        XCTAssertNil(WhiteBalancePreset.auto.kelvin)
        XCTAssertEqual(WhiteBalancePreset.tungsten.kelvin, 3200)
    }
}

final class LevelMonitorTests: XCTestCase {
    func testUprightIsLevel() {
        let a = LevelMonitor.angles(gx: 0, gy: -1, gz: 0)
        XCTAssertEqual(a.roll, 0, accuracy: 0.01)
        XCTAssertEqual(a.pitch, 0, accuracy: 0.01)
    }

    func testClockwiseTiltIsPositive() {
        let t = 10.0 * .pi / 180
        let a = LevelMonitor.angles(gx: sin(t), gy: -cos(t), gz: 0)
        XCTAssertEqual(a.roll, 10, accuracy: 0.05)
    }

    func testLandscapeIsNormalizedToZero() {
        let a = LevelMonitor.angles(gx: -1, gy: 0, gz: 0)
        XCTAssertEqual(a.roll, 0, accuracy: 0.01)
    }

    func testFaceUpFlatPitch() {
        let a = LevelMonitor.angles(gx: 0, gy: 0, gz: -1)
        XCTAssertEqual(a.pitch, -90, accuracy: 0.01)
    }
}

final class LumaStatsTests: XCTestCase {
    private func image(width: Int, height: Int, value: (Int, Int) -> UInt8) -> [UInt8] {
        var px = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height { for x in 0..<width {
            let v = value(x, y); let i = (y * width + x) * 4
            px[i] = v; px[i + 1] = v; px[i + 2] = v; px[i + 3] = 255
        } }
        return px
    }

    func testAllWhite() {
        let s = LumaStats.compute(rgba: image(width: 8, height: 8) { _, _ in 255 }, width: 8, height: 8)
        XCTAssertEqual(s.mean, 1, accuracy: 0.01)
        XCTAssertEqual(s.clipped, 1, accuracy: 0.001)
        XCTAssertEqual(s.crushed, 0, accuracy: 0.001)
    }

    func testLeftBrighterThanRight() {
        let s = LumaStats.compute(rgba: image(width: 8, height: 8) { x, _ in x < 4 ? 220 : 40 }, width: 8, height: 8)
        XCTAssertGreaterThan(s.left, s.right + 0.5)
    }

    func testHistogramSize() {
        let s = LumaStats.compute(rgba: image(width: 4, height: 4) { _, _ in 128 }, width: 4, height: 4, bins: 32)
        XCTAssertEqual(s.histogram.count, 32)
        XCTAssertEqual(s.histogram.max() ?? 0, 1, accuracy: 0.001)
    }
}

final class TipEngineTests: XCTestCase {
    private func scene(mean: Double = 0.5, left: Double = 0.5, right: Double = 0.5, clipped: Double = 0) -> SceneAnalysis {
        var s = SceneAnalysis()
        s.luma.mean = mean; s.luma.left = left; s.luma.right = right; s.luma.clipped = clipped
        return s
    }

    func testBalancedSceneHasNoLiveTip() {
        XCTAssertNil(TipEngine.liveTip(from: TipEngine.tips(for: scene())))
    }

    func testDarkSceneSuggestsExposure() {
        let tips = TipEngine.tips(for: scene(mean: 0.1))
        XCTAssertTrue(tips.contains { $0.category == .exposure && $0.text.contains("sombre") })
    }

    func testClippedHighlights() {
        let tips = TipEngine.tips(for: scene(clipped: 0.2))
        XCTAssertTrue(tips.contains { $0.category == .exposure && $0.text.contains("brûlées") })
    }

    func testTiltedHorizon() {
        let tips = TipEngine.tips(for: scene(), rollDegrees: 5)
        XCTAssertTrue(tips.contains { $0.category == .level })
        XCTAssertFalse(TipEngine.tips(for: scene(), rollDegrees: 0.5).contains { $0.category == .level })
    }

    func testSmallFaceSuggestsGettingCloser() {
        var s = scene()
        s.faces = [CGRect(x: 0.4, y: 0.4, width: 0.03, height: 0.05)]
        XCTAssertTrue(TipEngine.tips(for: s).contains { $0.text.contains("Rapproche") })
    }

    func testBigFaceSuggestsStepBack() {
        var s = scene()
        s.faces = [CGRect(x: 0.2, y: 0.1, width: 0.5, height: 0.7)]
        XCTAssertTrue(TipEngine.tips(for: s).contains { $0.text.contains("Recule") })
    }

    func testLightDirection() {
        let tips = TipEngine.tips(for: scene(mean: 0.45, left: 0.7, right: 0.3))
        XCTAssertTrue(tips.contains { $0.category == .light && $0.text.contains("gauche") })
    }

    func testStyleForPeopleIsPortra() {
        var s = scene()
        s.faces = [CGRect(x: 0.3, y: 0.2, width: 0.2, height: 0.3)]
        XCTAssertEqual(TipEngine.suggestedStyle(for: s)?.id, "portra")
    }

    func testVisionRectConversion() {
        let r = AIPhotoAssistant.topLeft(CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4))
        XCTAssertEqual(r.minY, 0.4, accuracy: 0.0001)
        XCTAssertEqual(r.minX, 0.1, accuracy: 0.0001)
    }
}

final class FormattingTests: XCTestCase {
    func testZoomLabels() {
        XCTAssertEqual(CameraManager.formatZoom(0.5), "0,5")
        XCTAssertEqual(CameraManager.formatZoom(1), "1")
        XCTAssertEqual(CameraManager.formatZoom(2.0), "2")
        XCTAssertEqual(CameraManager.formatZoom(2.5), "2,5")
    }
}


final class FramingTests: XCTestCase {
    func testVisibleRectForTallView() {
        let v = ViewGeometry.visibleRect(bufferAspect: 0.75, viewAspect: 0.5625)
        XCTAssertEqual(v.width, 0.75, accuracy: 0.001)
        XCTAssertEqual(v.minX, 0.125, accuracy: 0.001)
        XCTAssertEqual(v.height, 1, accuracy: 0.001)
    }

    func testVisibleRectForSquareView() {
        let v = ViewGeometry.visibleRect(bufferAspect: 0.75, viewAspect: 1)
        XCTAssertEqual(v.height, 0.75, accuracy: 0.001)
        XCTAssertEqual(v.minY, 0.125, accuracy: 0.001)
    }

    func testBufferViewRoundTrip() {
        let visible = ViewGeometry.visibleRect(bufferAspect: 0.75, viewAspect: 0.8)
        let r = CGRect(x: 0.2, y: 0.3, width: 0.4, height: 0.4)
        let back = ViewGeometry.bufferToView(ViewGeometry.viewToBuffer(r, visible: visible), visible: visible)
        XCTAssertEqual(back.minX, r.minX, accuracy: 0.0001)
        XCTAssertEqual(back.height, r.height, accuracy: 0.0001)
    }

    func testPlannerStaysInsideView() {
        let f = CompositionPlanner.frame(forSubject: CGRect(x: 0.85, y: 0.8, width: 0.1, height: 0.15))
        XCTAssertGreaterThanOrEqual(f.minX, 0)
        XCTAssertLessThanOrEqual(f.maxX, 1.0001)
        XCTAssertLessThanOrEqual(f.maxY, 1.0001)
        XCTAssertGreaterThanOrEqual(f.width, 0.3)
        XCTAssertEqual(f.width, f.height, accuracy: 0.0001)
    }

    func testAdviceAlignedWhenFrameFillsView() {
        let a = FramingMath.advice(target: CGRect(x: 0, y: 0, width: 1, height: 1), zoom: 1, maxZoom: 10)
        XCTAssertTrue(a.aligned)
    }

    func testAdviceAsksToZoomWhenCentered() {
        let a = FramingMath.advice(target: CGRect(x: 0.375, y: 0.375, width: 0.25, height: 0.25), zoom: 1, maxZoom: 10)
        XCTAssertFalse(a.aligned)
        XCTAssertEqual(a.fitMultiplier, 4, accuracy: 0.001)
        XCTAssertEqual(a.safeMultiplier, 4, accuracy: 0.001)
        XCTAssertTrue(a.text.contains("Zoome"))
    }

    func testAdviceSaysWhereToMove() {
        let a = FramingMath.advice(target: CGRect(x: 0.6, y: 0.35, width: 0.3, height: 0.3), zoom: 1, maxZoom: 10)
        XCTAssertTrue(a.text.contains("droite"))
        XCTAssertLessThan(a.safeMultiplier, a.fitMultiplier)
    }

    func testAdviceTooFar() {
        let a = FramingMath.advice(target: CGRect(x: 0.45, y: 0.45, width: 0.1, height: 0.1), zoom: 5, maxZoom: 10)
        XCTAssertTrue(a.text.contains("Rapproche"))
    }
}
