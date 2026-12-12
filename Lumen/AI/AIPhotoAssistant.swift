import CoreImage
import Foundation
import Vision
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Observation légère produite par Vision pour LUMEN FRAME (AUTO / TRACK).
struct SubjectFrameObservation {
    let candidates: [SubjectCandidate]
    let imageSize: CGSize
    let timestamp: TimeInterval
}

/// Assistant photo : Vision (toujours disponible) + Foundation Models (si Apple Intelligence est actif).
/// Tout est traité localement, aucune donnée ne quitte l'appareil.
final class AIPhotoAssistant {
    private let queue = DispatchQueue(label: "lumen.vision", qos: .userInitiated)
    private var busy = false
    private var runCount = 0
    private var lastLabels: [String] = []

    // Suivi d'objet générique Vision (`VNTrackObjectRequest`) pour cibles manuelles arbitraires.
    private var sequenceHandler = VNSequenceRequestHandler()
    private var activeObjectTrackRequest: VNTrackObjectRequest?
    private var lastTrackedRect: CGRect?

    /// Réinitialise le suivi `VNTrackObjectRequest` (ex. changement de mode, caméra, ou nouveau tracé).
    func resetObjectTracker() {
        queue.async { [weak self] in
            self?.activeObjectTrackRequest = nil
            self?.lastTrackedRect = nil
            self?.sequenceHandler = VNSequenceRequestHandler()
        }
    }

    /// Analyse complète d'une image. `completion` est appelée sur une file d'arrière-plan.
    func analyze(pixelBuffer: CVPixelBuffer, luma: LumaStats, completion: @escaping (SceneAnalysis) -> Void) {
        queue.async { [weak self] in
            guard let self, !self.busy else { return }
            self.busy = true
            defer { self.busy = false }

            var scene = SceneAnalysis()
            scene.luma = luma
            scene.frameSize = CGSize(
                width: CVPixelBufferGetWidth(pixelBuffer),
                height: CVPixelBufferGetHeight(pixelBuffer)
            )

            let faceRequest = VNDetectFaceRectanglesRequest()
            let humanRequest = VNDetectHumanRectanglesRequest()
            let horizonRequest = VNDetectHorizonRequest()
            let saliencyRequest = VNGenerateAttentionBasedSaliencyImageRequest()
            var requests: [VNRequest] = [faceRequest, humanRequest, horizonRequest, saliencyRequest]

            // La classification est plus coûteuse : une fois sur trois.
            let classify = self.runCount % 3 == 0
            let classifyRequest = VNClassifyImageRequest()
            if classify { requests.append(classifyRequest) }
            self.runCount += 1

            let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up, options: [:])
            do { try handler.perform(requests) } catch { return }

            scene.faces = (faceRequest.results ?? []).map { Self.topLeft($0.boundingBox) }
            scene.humans = (humanRequest.results ?? []).map { Self.topLeft($0.boundingBox) }
            scene.salientRects = (saliencyRequest.results?.first?.salientObjects ?? []).map { Self.topLeft($0.boundingBox) }
            scene.personCount = max(scene.humans.count, scene.faces.count)

            if let h = horizonRequest.results?.first {
                scene.horizonDegrees = Double(h.angle) * 180 / .pi
            }
            if let salient = scene.salientRects.first {
                scene.subjectRect = salient
                scene.subjectKind = .salient
            }
            if let human = scene.humans.max(by: { $0.width * $0.height < $1.width * $1.height }), scene.faces.isEmpty {
                scene.subjectRect = human
                scene.subjectKind = .human
            }
            if let face = scene.faces.max(by: { $0.width * $0.height < $1.width * $1.height }) {
                scene.subjectRect = face
                scene.subjectKind = .face
            }
            if classify {
                let top = (classifyRequest.results ?? [])
                    .filter { $0.confidence > 0.3 }
                    .prefix(6)
                    .map { $0.identifier }
                self.lastLabels = Array(top)
            }
            scene.labels = self.lastLabels
            completion(scene)
        }
    }

    /// Passe légère (~8 Hz) dédiée à LUMEN FRAME (sans `VNClassifyImageRequest` ni horizon).
    /// Réutilise la file `lumen.vision` existante et le verrou `busy` pour ne jamais bloquer la session caméra.
    func detectSubjects(
        pixelBuffer: CVPixelBuffer,
        timestamp: TimeInterval,
        manualTrackTarget: CGRect?,
        completion: @escaping (SubjectFrameObservation) -> Void
    ) {
        queue.async { [weak self] in
            guard let self, !self.busy else { return }
            self.busy = true
            defer { self.busy = false }

            let imageSize = CGSize(
                width: CVPixelBufferGetWidth(pixelBuffer),
                height: CVPixelBufferGetHeight(pixelBuffer)
            )
            guard imageSize.width > 0, imageSize.height > 0 else { return }

            var candidates: [SubjectCandidate] = []

            let faceRequest = VNDetectFaceRectanglesRequest()
            let humanRequest = VNDetectHumanRectanglesRequest()
            let saliencyRequest = VNGenerateAttentionBasedSaliencyImageRequest()
            let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up, options: [:])
            do {
                try handler.perform([faceRequest, humanRequest, saliencyRequest])
            } catch {
                return
            }

            for face in faceRequest.results ?? [] {
                candidates.append(SubjectCandidate(rect: Self.topLeft(face.boundingBox), kind: .face, confidence: face.confidence))
            }
            for human in humanRequest.results ?? [] {
                candidates.append(SubjectCandidate(rect: Self.topLeft(human.boundingBox), kind: .human, confidence: human.confidence))
            }
            for obj in saliencyRequest.results?.first?.salientObjects ?? [] {
                candidates.append(SubjectCandidate(rect: Self.topLeft(obj.boundingBox), kind: .salient, confidence: obj.confidence))
            }

            // Suivi optique Vision en secours pour les cibles manuelles qui ne sont pas un visage/personne.
            if let seed = manualTrackTarget {
                if let tracked = self.performObjectTrack(on: pixelBuffer, seedTopLeft: seed) {
                    candidates.append(tracked)
                }
            } else {
                self.activeObjectTrackRequest = nil
                self.lastTrackedRect = nil
            }

            completion(SubjectFrameObservation(candidates: candidates, imageSize: imageSize, timestamp: timestamp))
        }
    }

    private func performObjectTrack(on pixelBuffer: CVPixelBuffer, seedTopLeft: CGRect) -> SubjectCandidate? {
        let shouldReset: Bool
        if let prevRect = lastTrackedRect {
            shouldReset = LumenFrameGeometry.iou(prevRect, seedTopLeft) < 0.20
        } else {
            shouldReset = true
        }

        if shouldReset || activeObjectTrackRequest == nil {
            let visionBox = LumenFrameGeometry.topLeftToVision(seedTopLeft)
            let observation = VNDetectedObjectObservation(boundingBox: visionBox)
            let req = VNTrackObjectRequest(detectedObjectObservation: observation)
            req.trackingLevel = .fast
            activeObjectTrackRequest = req
            lastTrackedRect = seedTopLeft
            sequenceHandler = VNSequenceRequestHandler()
        }

        guard let req = activeObjectTrackRequest else { return nil }
        do {
            try sequenceHandler.perform([req], on: pixelBuffer, orientation: .up)
        } catch {
            activeObjectTrackRequest = nil
            lastTrackedRect = nil
            return nil
        }

        guard let obs = req.results?.first as? VNDetectedObjectObservation, obs.confidence >= 0.3 else {
            activeObjectTrackRequest = nil
            lastTrackedRect = nil
            return nil
        }

        let updated = VNTrackObjectRequest(detectedObjectObservation: obs)
        updated.trackingLevel = .fast
        activeObjectTrackRequest = updated

        let rect = Self.topLeft(obs.boundingBox)
        lastTrackedRect = rect
        return SubjectCandidate(rect: rect, kind: .manual, confidence: obs.confidence)
    }

    /// Convertit un rectangle Vision (origine en bas à gauche) vers l'origine en haut à gauche.
    static func topLeft(_ rect: CGRect) -> CGRect {
        LumenFrameGeometry.visionToTopLeft(rect)
    }

    // MARK: Apple Foundation Models (facultatif)

    /// Reformule les conseils en une phrase courte avec le modèle Apple local, quand il est disponible.
    func refine(tips: [PhotoTip], scene: SceneAnalysis) async -> String? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            guard DeviceCapabilities.foundationModelsAvailability().isAvailable, !tips.isEmpty else { return nil }
            let facts = tips.prefix(3).map { "- \($0.text)" }.joined(separator: "\n")
            let objects = scene.labels.map(LabelTranslator.translate).joined(separator: ", ")
            let prompt = "Constats sur la scène :\n\(facts)\nObjets détectés : \(objects.isEmpty ? "aucun" : objects)."
            do {
                let session = LanguageModelSession(instructions: """
                Tu es un assistant de photographie dans une application d'appareil photo. \
                Réponds en français par UNE seule phrase de moins de 14 mots, à l'impératif, \
                qui combine les constats les plus importants. N'ajoute rien d'autre.
                """)
                let response = try await session.respond(to: prompt)
                let text = response.content.trimmingCharacters(in: .whitespacesAndNewlines)
                return text.isEmpty ? nil : text
            } catch {
                return nil
            }
        }
        #endif
        return nil
    }
}
