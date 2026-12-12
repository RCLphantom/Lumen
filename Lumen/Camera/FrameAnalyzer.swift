import CoreImage
import QuartzCore
import SwiftUI

/// Données d'analyse en direct, observées uniquement par les surcouches du viseur
/// (pour ne pas redessiner tout l'écran à chaque image).
final class LiveAnalysis: ObservableObject {
    @Published var histogram: [Float] = []
    @Published var clippedFraction: Double = 0
    @Published var peakingImage: CGImage?
    @Published var zebraImage: CGImage?
    @Published var iso: Float = 0
    @Published var shutterSeconds: Double = 0
    @Published var scene: SceneAnalysis?
    @Published var tips: [PhotoTip] = []
    @Published var displayedTip: String?
    @Published var refinedTip: String?
}

struct AnalysisOptions {
    var histogram = false
    var peaking = false
    var zebra = false
    var ai = true
    var smartFrame = false
}

/// Analyse les images du viseur (~8 fois par seconde) : histogramme, surexposition,
/// focus peaking, assistant IA (~1 fois par seconde) et suivi sujet LUMEN FRAME (~8 Hz si actif).
final class FrameAnalyzer {
    let live: LiveAnalysis
    private let assistant = AIPhotoAssistant()
    private let lock = NSLock()
    private var storedOptions = AnalysisOptions()
    private var lastTick: CFTimeInterval = 0
    private var lastAI: CFTimeInterval = 0
    private var lastTipChange: CFTimeInterval = 0
    private var lastRefine: CFTimeInterval = 0
    private let foundationAvailable = DeviceCapabilities.foundationModelsAvailability().isAvailable

    var deviceReadout: (() -> (iso: Float, shutter: Double)?)?
    var levelProvider: (() -> (roll: Double?, pitch: Double?)?)?
    var trackSeedProvider: (() -> CGRect?)?
    var subjectObserver: ((SubjectFrameObservation) -> Void)?

    init(live: LiveAnalysis) {
        self.live = live
    }

    var options: AnalysisOptions {
        get { lock.lock(); defer { lock.unlock() }; return storedOptions }
        set { lock.lock(); storedOptions = newValue; lock.unlock() }
    }

    func resetObjectTracker() {
        assistant.resetObjectTracker()
    }

    func process(_ buffer: CVPixelBuffer) {
        let now = CACurrentMediaTime()
        guard now - lastTick >= 0.125 else { return }
        lastTick = now
        let opts = options

        let needLuma = opts.histogram || opts.zebra || (opts.ai && now - lastAI >= 1.0)
        let needOverlay = opts.peaking || opts.zebra
        guard needLuma || needOverlay || opts.smartFrame || !opts.ai else { return }

        var stats = LumaStats()
        var peaking: CGImage?
        var zebra: CGImage?

        if needLuma || needOverlay {
            let image = CIImage(cvPixelBuffer: buffer)
            let extent = image.extent
            guard extent.width > 0, extent.height > 0 else { return }

            if needLuma {
                // Statistiques de lumière sur une miniature.
                let w = 96
                let h = max(1, Int((Double(w) * Double(extent.height / extent.width)).rounded()))
                let small = image.transformed(by: CGAffineTransform(scaleX: CGFloat(w) / extent.width, y: CGFloat(h) / extent.height))
                var pixels = [UInt8](repeating: 0, count: w * h * 4)
                SharedCI.context.render(small, toBitmap: &pixels, rowBytes: w * 4,
                                        bounds: CGRect(x: 0, y: 0, width: w, height: h),
                                        format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
                stats = LumaStats.compute(rgba: pixels, width: w, height: h)
            }

            peaking = opts.peaking ? Self.makePeaking(image) : nil
            zebra = opts.zebra ? Self.makeZebra(image) : nil
        }

        let readout = (opts.histogram || opts.peaking || opts.zebra) ? deviceReadout?() : nil

        if opts.histogram || opts.zebra || opts.peaking || live.peakingImage != nil || live.zebraImage != nil {
            DispatchQueue.main.async { [live] in
                if opts.histogram || opts.zebra {
                    live.histogram = stats.histogram
                    live.clippedFraction = stats.clipped
                }
                if peaking != nil || live.peakingImage != nil { live.peakingImage = peaking }
                if zebra != nil || live.zebraImage != nil { live.zebraImage = zebra }
                if let r = readout, opts.histogram || opts.peaking || opts.zebra {
                    live.iso = r.iso
                    live.shutterSeconds = r.shutter
                }
            }
        }

        if opts.ai && now - lastAI >= 1.0 {
            lastAI = now
            assistant.analyze(pixelBuffer: buffer, luma: stats) { [weak self] scene in
                self?.publish(scene)
                if opts.smartFrame {
                    let obs = SubjectFrameObservation(
                        candidates: scene.subjectCandidates,
                        imageSize: scene.frameSize,
                        timestamp: now
                    )
                    self?.subjectObserver?(obs)
                }
            }
        } else {
            if !opts.ai {
                DispatchQueue.main.async { [live] in
                    if live.displayedTip != nil || live.refinedTip != nil {
                        live.displayedTip = nil
                        live.refinedTip = nil
                        live.tips = []
                    }
                }
            }
            if opts.smartFrame {
                let seed = trackSeedProvider?()
                assistant.detectSubjects(pixelBuffer: buffer, timestamp: now, manualTrackTarget: seed) { [weak self] obs in
                    self?.subjectObserver?(obs)
                }
            }
        }
    }

    // MARK: Conseils

    private func publish(_ scene: SceneAnalysis) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let level = self.levelProvider?() ?? nil
            let tips = TipEngine.tips(for: scene, rollDegrees: level?.roll, pitchDegrees: level?.pitch)
            self.live.scene = scene
            self.live.tips = tips

            let candidate = TipEngine.liveTip(from: tips)
            let now = CACurrentMediaTime()
            if candidate?.text != self.live.displayedTip {
                let urgent = (candidate?.priority ?? 0) >= 5
                if self.live.displayedTip == nil || now - self.lastTipChange > 2.5 || urgent {
                    self.live.displayedTip = candidate?.text
                    self.live.refinedTip = nil
                    self.lastTipChange = now
                }
            }

            // Reformulation facultative par le modèle Apple local (iOS 26 + Apple Intelligence).
            if self.foundationAvailable, candidate != nil, now - self.lastRefine > 6 {
                self.lastRefine = now
                let shown = self.live.displayedTip
                Task { [weak self] in
                    guard let self else { return }
                    let text = await self.assistant.refine(tips: tips, scene: scene)
                    await MainActor.run {
                        if self.live.displayedTip == shown { self.live.refinedTip = text }
                    }
                }
            }
        }
    }

    // MARK: Surcouches

    /// Focus peaking : bords nets surlignés en rouge.
    private static func makePeaking(_ image: CIImage) -> CGImage? {
        let e = image.extent
        let s = image.transformed(by: CGAffineTransform(scaleX: 360 / e.width, y: 360 / e.width))
        let overlay = s
            .applyingFilter("CIPhotoEffectMono")
            .applyingFilter("CIEdges", parameters: [kCIInputIntensityKey: 7.0])
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputAVector": CIVector(x: 4, y: 0, z: 0, w: 0),
                "inputBiasVector": CIVector(x: 1, y: 0.15, z: 0.1, w: -1.0)
            ])
            .cropped(to: s.extent)
        return SharedCI.context.createCGImage(overlay, from: s.extent)
    }

    /// Zones sur-exposées (quasi blanches) colorées en rouge.
    private static func makeZebra(_ image: CIImage) -> CGImage? {
        let e = image.extent
        let s = image.transformed(by: CGAffineTransform(scaleX: 240 / e.width, y: 240 / e.width))
        let overlay = s
            .applyingFilter("CIPhotoEffectMono")
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputAVector": CIVector(x: 24, y: 0, z: 0, w: 0),
                "inputBiasVector": CIVector(x: 1, y: 0.2, z: 0.2, w: -22.56)
            ])
            .cropped(to: s.extent)
        return SharedCI.context.createCGImage(overlay, from: s.extent)
    }
}
