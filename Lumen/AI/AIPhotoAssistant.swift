import CoreImage
import Foundation
import Vision
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Assistant photo : Vision (toujours disponible) + Foundation Models (si Apple Intelligence est actif).
/// Tout est traité localement, aucune donnée ne quitte l'appareil.
final class AIPhotoAssistant {
    private let queue = DispatchQueue(label: "lumen.vision", qos: .utility)
    private var busy = false
    private var runCount = 0
    private var lastLabels: [String] = []

    /// Analyse une image. `completion` est appelée sur une file d'arrière-plan.
    func analyze(pixelBuffer: CVPixelBuffer, luma: LumaStats, completion: @escaping (SceneAnalysis) -> Void) {
        queue.async { [weak self] in
            guard let self, !self.busy else { return }
            self.busy = true
            defer { self.busy = false }

            var scene = SceneAnalysis()
            scene.luma = luma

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
            scene.personCount = humanRequest.results?.count ?? 0
            if let h = horizonRequest.results?.first {
                scene.horizonDegrees = Double(h.angle) * 180 / .pi
            }
            if let salient = saliencyRequest.results?.first?.salientObjects?.first {
                scene.subjectRect = Self.topLeft(salient.boundingBox)
            }
            if let face = scene.faces.max(by: { $0.width * $0.height < $1.width * $1.height }) {
                scene.subjectRect = face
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

    /// Cherche le sujet principal d'une image (visage, sinon zone la plus saillante).
    /// Retourne un rectangle normalisé, origine en haut à gauche. Appel bloquant : à lancer hors du thread principal.
    static func detectSubject(pixelBuffer: CVPixelBuffer) -> CGRect? {
        let faceRequest = VNDetectFaceRectanglesRequest()
        let saliencyRequest = VNGenerateAttentionBasedSaliencyImageRequest()
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up, options: [:])
        do { try handler.perform([faceRequest, saliencyRequest]) } catch { return nil }

        if let face = (faceRequest.results ?? []).max(by: { $0.boundingBox.width < $1.boundingBox.width }) {
            // Un visage : on élargit vers le buste pour cadrer un portrait.
            let f = topLeft(face.boundingBox)
            let w = f.width * 2.2
            let h = f.height * 3.0
            let rect = CGRect(x: f.midX - w / 2, y: f.minY - f.height * 0.5, width: w, height: h)
            return rect.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        if let salient = saliencyRequest.results?.first?.salientObjects?.first {
            return topLeft(salient.boundingBox)
        }
        return nil
    }

    /// Convertit un rectangle Vision (origine en bas à gauche) vers l'origine en haut à gauche.
    static func topLeft(_ rect: CGRect) -> CGRect {
        CGRect(x: rect.minX, y: 1 - rect.maxY, width: rect.width, height: rect.height)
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
