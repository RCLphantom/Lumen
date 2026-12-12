import CoreGraphics
import XCTest
@testable import Lumen

final class LumenFrameGeometryTests: XCTestCase {

    func testVisionToTopLeftAndBack() {
        let vision = CGRect(x: 0.2, y: 0.1, width: 0.3, height: 0.4)
        let topLeft = LumenFrameGeometry.visionToTopLeft(vision)
        XCTAssertEqual(topLeft.minX, 0.2, accuracy: 0.0001)
        XCTAssertEqual(topLeft.minY, 0.5, accuracy: 0.0001)
        XCTAssertEqual(topLeft.width, 0.3, accuracy: 0.0001)
        XCTAssertEqual(topLeft.height, 0.4, accuracy: 0.0001)

        let roundTrip = LumenFrameGeometry.topLeftToVision(topLeft)
        XCTAssertEqual(roundTrip.minX, vision.minX, accuracy: 0.0001)
        XCTAssertEqual(roundTrip.minY, vision.minY, accuracy: 0.0001)
        XCTAssertEqual(roundTrip.width, vision.width, accuracy: 0.0001)
        XCTAssertEqual(roundTrip.height, vision.height, accuracy: 0.0001)
    }

    func testAspectFillImageToViewfinder43In169() {
        // Capteur 3:4 portrait (3000x4000) dans un viseur 9:16 portrait (225x400).
        // Le recadrage aspectFill coupe 12,5% à gauche et 12,5% à droite de l'image.
        let imageSize = CGSize(width: 3000, height: 4000)
        let viewSize = CGSize(width: 225, height: 400)
        let centered = CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)

        let viewRect = LumenFrameGeometry.imageToViewfinder(centered, imageSize: imageSize, viewSize: viewSize)
        XCTAssertNotNil(viewRect)
        XCTAssertEqual(viewRect!.midX, 0.5, accuracy: 0.001)
        XCTAssertEqual(viewRect!.midY, 0.5, accuracy: 0.001)
        XCTAssertEqual(viewRect!.width, 2.0 / 3.0, accuracy: 0.001)
        XCTAssertEqual(viewRect!.height, 0.5, accuracy: 0.001)

        // Round-trip inverse.
        let back = LumenFrameGeometry.viewfinderToImage(viewRect!, imageSize: imageSize, viewSize: viewSize)
        XCTAssertNotNil(back)
        XCTAssertEqual(back!.minX, centered.minX, accuracy: 0.001)
        XCTAssertEqual(back!.minY, centered.minY, accuracy: 0.001)
        XCTAssertEqual(back!.width, centered.width, accuracy: 0.001)
        XCTAssertEqual(back!.height, centered.height, accuracy: 0.001)
    }

    func testAspectFillImageToViewfinder43In11() {
        // Capteur 3:4 portrait (3000x4000) dans un viseur carré 1:1 (300x300).
        // aspectFill rogne en haut et en bas (300x400 -> 300x300, 12,5% haut/bas).
        let imageSize = CGSize(width: 3000, height: 4000)
        let viewSize = CGSize(width: 300, height: 300)
        let imageCenter = CGRect(x: 0.2, y: 0.25, width: 0.6, height: 0.5)

        let viewRect = LumenFrameGeometry.imageToViewfinder(imageCenter, imageSize: imageSize, viewSize: viewSize)
        XCTAssertNotNil(viewRect)
        XCTAssertEqual(viewRect!.width, 0.6, accuracy: 0.001)
        XCTAssertEqual(viewRect!.height, 2.0 / 3.0, accuracy: 0.001)
        XCTAssertEqual(viewRect!.midY, 0.5, accuracy: 0.001)
    }

    func testAspectFillCroppedOutSubjectReturnsNil() {
        let imageSize = CGSize(width: 3000, height: 4000)
        let viewSize = CGSize(width: 225, height: 400)
        // Complètement dans la bande rognée à gauche (< 0.125).
        let edge = CGRect(x: 0.01, y: 0.4, width: 0.08, height: 0.2)
        XCTAssertNil(LumenFrameGeometry.imageToViewfinder(edge, imageSize: imageSize, viewSize: viewSize))
    }

    func testFrontCameraMirrorConversion() {
        let imageSize = CGSize(width: 300, height: 400)
        let viewSize = CGSize(width: 300, height: 400)
        let leftSubject = CGRect(x: 0.1, y: 0.2, width: 0.2, height: 0.3)

        let mirrored = LumenFrameGeometry.imageToViewfinder(
            leftSubject, imageSize: imageSize, viewSize: viewSize, isMirrored: true
        )
        XCTAssertNotNil(mirrored)
        XCTAssertEqual(mirrored!.minX, 0.7, accuracy: 0.001)
        XCTAssertEqual(mirrored!.minY, 0.2, accuracy: 0.001)
    }

    func testCompositionRectPreservesPhotoAspectAndBounds() {
        let viewSize = CGSize(width: 300, height: 400) // 4:3 portrait
        let tinyCornerFace = CGRect(x: 0.02, y: 0.02, width: 0.12, height: 0.10)
        let frame = LumenFrameGeometry.compositionRect(
            forViewfinderSubject: tinyCornerFace,
            kind: .face,
            aspect: .r43,
            viewSize: viewSize
        )
        let pts = LumenFrameGeometry.viewfinderNormalizedToPoints(frame, viewSize: viewSize)
        XCTAssertEqual(pts.width / pts.height, CaptureAspect.r43.portraitRatio, accuracy: 0.01)
        XCTAssertGreaterThanOrEqual(frame.minX, 0.019)
        XCTAssertGreaterThanOrEqual(frame.minY, 0.019)
        XCTAssertLessThanOrEqual(frame.maxX, 0.981)
        XCTAssertLessThanOrEqual(frame.maxY, 0.981)
    }
}

final class LumenFrameZoomAndCompatibilityTests: XCTestCase {

    func testAutoZoomFactorFromHalfSelection() {
        let caps = ZoomCapabilities.iPhone16eBack()
        let halfBox = CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
        let decision = FrameZoomCalculator.autoZoomDecision(
            forViewfinderSelection: halfBox,
            currentDisplayZoom: 1.0,
            capabilities: caps
        )
        XCTAssertEqual(decision.targetDisplayZoom, 2.0, accuracy: 0.001)
        XCTAssertTrue(decision.isDigital)
        XCTAssertFalse(decision.wasClamped)
    }

    func testAutoZoomFromExistingZoomMultipliesScale() {
        let caps = ZoomCapabilities.iPhone16eBack()
        let halfBox = CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
        let decision = FrameZoomCalculator.autoZoomDecision(
            forViewfinderSelection: halfBox,
            currentDisplayZoom: 2.0,
            capabilities: caps
        )
        XCTAssertEqual(decision.targetDisplayZoom, 4.0, accuracy: 0.001)
        XCTAssertTrue(decision.isDigital)
        XCTAssertFalse(decision.wasClamped)
    }

    func testAutoZoomRespectsMaximumCap() {
        let caps = ZoomCapabilities.iPhone11Back(hardwareMaxDisplayZoom: 5.0)
        let tinyBox = CGRect(x: 0.45, y: 0.45, width: 0.1, height: 0.1) // demanderait 10x
        let decision = FrameZoomCalculator.autoZoomDecision(
            forViewfinderSelection: tinyBox,
            currentDisplayZoom: 1.0,
            capabilities: caps
        )
        XCTAssertEqual(decision.targetDisplayZoom, 5.0, accuracy: 0.001)
        XCTAssertTrue(decision.wasClamped)
        XCTAssertTrue(decision.isDigital)
    }

    func testIPhone11And16eHardwareProfiles() {
        let ip11 = ZoomCapabilities.iPhone11Back()
        XCTAssertTrue(ip11.hasUltraWide)
        XCTAssertFalse(ip11.hasTelephoto)
        XCTAssertEqual(ip11.minDisplayZoom, 0.5, accuracy: 0.001)
        XCTAssertEqual(ip11.maxOpticalDisplayZoom, 1.0, accuracy: 0.001)
        XCTAssertFalse(ip11.isDigital(displayZoom: 0.5))
        XCTAssertFalse(ip11.isDigital(displayZoom: 1.0))
        XCTAssertTrue(ip11.isDigital(displayZoom: 1.5))

        let ip16e = ZoomCapabilities.iPhone16eBack()
        XCTAssertFalse(ip16e.hasUltraWide)
        XCTAssertFalse(ip16e.hasTelephoto)
        XCTAssertEqual(ip16e.minDisplayZoom, 1.0, accuracy: 0.001)
        XCTAssertEqual(ip16e.maxOpticalDisplayZoom, 1.0, accuracy: 0.001)
        XCTAssertTrue(ip16e.isDigital(displayZoom: 2.0))

        // Un zoom arrière sous 1× est impossible sur iPhone 16e, mais possible à 0,5× sur iPhone 11.
        let zoomOut16e = FrameZoomCalculator.trackingZoomDecision(
            currentSubjectCoverage: 0.8,
            targetCoverage: 0.4,
            currentDisplayZoom: 1.0,
            capabilities: ip16e
        )
        XCTAssertEqual(zoomOut16e.targetDisplayZoom, 1.0, accuracy: 0.001)
        XCTAssertTrue(zoomOut16e.wasClamped)

        let zoomOut11 = FrameZoomCalculator.trackingZoomDecision(
            currentSubjectCoverage: 0.8,
            targetCoverage: 0.4,
            currentDisplayZoom: 1.0,
            capabilities: ip11
        )
        XCTAssertEqual(zoomOut11.targetDisplayZoom, 0.5, accuracy: 0.001)
        XCTAssertFalse(zoomOut11.isDigital)
        XCTAssertFalse(zoomOut11.wasClamped)
    }
}

final class LumenFrameTrackingTests: XCTestCase {

    private func makeEngine(capabilities: ZoomCapabilities = .iPhone11Back()) -> LumenFrameEngine {
        let engine = LumenFrameEngine()
        engine.aspect = .r43
        engine.viewSize = CGSize(width: 300, height: 400)
        engine.zoomCapabilities = capabilities
        engine.currentDisplayZoom = 1.0
        return engine
    }

    func testAutoFramePrioritizesFaceOverSalientObject() {
        let engine = makeEngine()
        engine.setMode(.auto, timestamp: 0)

        let salient = SubjectCandidate(rect: CGRect(x: 0.1, y: 0.1, width: 0.4, height: 0.4), kind: .salient, confidence: 0.9)
        let face = SubjectCandidate(rect: CGRect(x: 0.4, y: 0.3, width: 0.2, height: 0.2), kind: .face, confidence: 0.9)

        let res = engine.processFrame(
            candidates: [salient, face],
            imageSize: CGSize(width: 300, height: 400),
            timestamp: 0.1
        )
        XCTAssertEqual(res.state.status, .detecting)
        XCTAssertEqual(res.state.subjectKind, .face)
        XCTAssertNotNil(res.state.viewfinderRect)
        // Le cadre doit être centré autour du visage, pas de l'objet saillant en haut à gauche.
        XCTAssertGreaterThan(res.state.viewfinderRect!.midX, 0.35)
    }

    func testTrackingSmoothingIgnoresMicroJitterAndDampsMotion() {
        let engine = makeEngine()
        engine.setMode(.track, timestamp: 0)

        let imageSize = CGSize(width: 300, height: 400)
        let initial = SubjectCandidate(rect: CGRect(x: 0.4, y: 0.4, width: 0.2, height: 0.2), kind: .face, confidence: 0.95)
        let r1 = engine.processFrame(candidates: [initial], imageSize: imageSize, timestamp: 1.0)
        let rect1 = tryUnwrapRect(r1.state.viewfinderRect)

        // Micro-bruit (< jitterDeadband 0.008) -> le cadre ne doit pas vibrer.
        let jitter = SubjectCandidate(rect: CGRect(x: 0.402, y: 0.402, width: 0.201, height: 0.2), kind: .face, confidence: 0.95)
        let r2 = engine.processFrame(candidates: [jitter], imageSize: imageSize, timestamp: 1.125)
        XCTAssertEqual(r2.state.viewfinderRect, rect1)

        // Déplacement franc -> suivi lissé (le cadre progresse sans sauter instantanément).
        let moved = SubjectCandidate(rect: CGRect(x: 0.55, y: 0.4, width: 0.2, height: 0.2), kind: .face, confidence: 0.95)
        let r3 = engine.processFrame(candidates: [moved], imageSize: imageSize, timestamp: 1.25)
        let rect3 = tryUnwrapRect(r3.state.viewfinderRect)
        XCTAssertGreaterThan(rect3.midX, rect1.midX)
        XCTAssertLessThan(rect3.midX, 0.65)
    }

    func testSubjectLossGraceWindowSearchingAndRecovery() {
        let engine = makeEngine()
        engine.setMode(.track, timestamp: 0)
        let imageSize = CGSize(width: 300, height: 400)
        let subject = SubjectCandidate(rect: CGRect(x: 0.35, y: 0.35, width: 0.2, height: 0.2), kind: .human, confidence: 0.9)

        let first = engine.processFrame(candidates: [subject], imageSize: imageSize, timestamp: 1.0)
        XCTAssertEqual(first.state.status, .tracking)
        let lastRect = first.state.viewfinderRect

        // Perte momentanée (0.3s < graceLossDuration 0.65s) -> conserve le dernier cadre en tolérance.
        let briefLoss = engine.processFrame(candidates: [], imageSize: imageSize, timestamp: 1.3)
        XCTAssertEqual(briefLoss.state.status, .temporarilyLost)
        XCTAssertEqual(briefLoss.state.viewfinderRect, lastRect)
        XCTAssertNil(briefLoss.zoomCommand)

        // Perte prolongée (1.0s > 0.65s) -> passe en RECHERCHE tout en conservant le dernier cadre.
        let longLoss = engine.processFrame(candidates: [], imageSize: imageSize, timestamp: 2.0)
        XCTAssertEqual(longLoss.state.status, .searching)
        XCTAssertEqual(longLoss.state.viewfinderRect, lastRect)
        XCTAssertNil(longLoss.zoomCommand)

        // Réapparition du sujet -> reprise immédiate du suivi.
        let recovered = engine.processFrame(candidates: [subject], imageSize: imageSize, timestamp: 2.2)
        XCTAssertEqual(recovered.state.status, .tracking)
    }

    func testTrackZoomCooldownAndAntiOscillationDeadband() {
        let engine = makeEngine(capabilities: .iPhone16eBack())
        let imageSize = CGSize(width: 300, height: 400)

        // Sélection manuelle initiale puis bascule en TRACK + LOCK.
        engine.setMode(.track, timestamp: 0)
        let subject = SubjectCandidate(rect: CGRect(x: 0.35, y: 0.35, width: 0.30, height: 0.30), kind: .human, confidence: 0.9)
        _ = engine.processFrame(candidates: [subject], imageSize: imageSize, timestamp: 0.5)
        let locked = engine.lockCurrentFrame(timestamp: 1.0)
        XCTAssertTrue(locked.state.isLocked)

        // Juste après LOCK (< postZoomStabilizeSeconds 0.35s) : aucune nouvelle commande de zoom.
        let smaller = SubjectCandidate(rect: CGRect(x: 0.42, y: 0.42, width: 0.16, height: 0.16), kind: .human, confidence: 0.9)
        let duringPause = engine.processFrame(candidates: [smaller], imageSize: imageSize, timestamp: 1.15)
        XCTAssertNil(duringPause.zoomCommand)

        // Une fois la temporisation et le cooldown passés, le zoom s'adapte progressivement (borné par palier).
        let adapted = engine.processFrame(candidates: [smaller], imageSize: imageSize, timestamp: 1.6)
        XCTAssertNotNil(adapted.zoomCommand)
        XCTAssertGreaterThan(adapted.zoomCommand!.targetDisplayZoom, 1.0)
        XCTAssertTrue(adapted.zoomCommand!.animated)
    }

    func testDisableImmediatelyClearsState() {
        let engine = makeEngine()
        engine.setMode(.manual, timestamp: 0)
        _ = engine.lockCurrentFrame(timestamp: 0.2)
        let off = engine.disableImmediately()
        XCTAssertEqual(off.mode, .off)
        XCTAssertFalse(off.isLocked)
        XCTAssertEqual(off.status, .idle)
        XCTAssertNil(off.viewfinderRect)
    }

    private func tryUnwrapRect(_ rect: CGRect?, file: StaticString = #filePath, line: UInt = #line) -> CGRect {
        guard let rect else {
            XCTFail("Expected non-nil viewfinderRect", file: file, line: line)
            return .zero
        }
        return rect
    }
}
