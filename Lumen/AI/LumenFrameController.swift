import CoreGraphics
import Foundation

/// Commande de zoom émise par le moteur LUMEN FRAME vers `CameraManager`.
struct FrameZoomCommand: Equatable {
    let targetDisplayZoom: CGFloat
    let animated: Bool
    let isDigital: Bool
    let wasClamped: Bool
}

/// Moteur pur et déterministe de LUMEN FRAME :
/// - Sélection automatique du sujet principal (visage > silhouette > saillance)
/// - Suivi temporel lissé (EMA + zone morte contre les micro-oscillations)
/// - Tolérance aux pertes momentanées puis état de recherche et ré-acquisition
/// - Calcul et régulation anti-oscillation de l'Auto Zoom
final class LumenFrameEngine {

    // MARK: - Paramètres de lissage et de stabilité

    struct Config {
        var positionEMAAlpha: CGFloat = 0.28
        var sizeEMAAlpha: CGFloat = 0.18
        var jitterDeadband: CGFloat = 0.008
        var zoomChangeDeadband: CGFloat = 0.08
        var zoomCooldownSeconds: TimeInterval = 0.45
        var maxTrackZoomStepRatio: CGFloat = 1.35
        var graceLossDuration: TimeInterval = 0.65
        var postZoomStabilizeSeconds: TimeInterval = 0.35
        var minCandidateMatchScore: CGFloat = 0.22
    }

    let config: Config

    // MARK: - Environnement courant

    var aspect: CaptureAspect = .r43
    var viewSize: CGSize = .zero
    var imageSize: CGSize = .zero
    var isMirrored: Bool = false
    var zoomCapabilities: ZoomCapabilities = ZoomCapabilities()
    var currentDisplayZoom: CGFloat = 1.0

    // MARK: - État interne

    private(set) var state = LumenFrameState()
    private var smoothedSubjectImageRect: CGRect?
    private var trackedKind: SubjectKind?
    private var userOverrodeAutoRect = false
    private var targetSubjectCoverage: CGFloat?
    private var lastSeenTimestamp: TimeInterval?
    private var lastZoomCommandTimestamp: TimeInterval = -.infinity
    private var lastCommandedZoom: CGFloat?
    private var isInterrupted = false

    /// Rectangle normalisé dans l'image (origine en haut à gauche) utilisé pour amorcer `VNTrackObjectRequest`.
    var activeTrackingSeedImageRect: CGRect? {
        guard state.mode == .track else { return nil }
        return smoothedSubjectImageRect ?? currentImageRectFromViewfinder()
    }

    init(config: Config = Config()) {
        self.config = config
    }

    // MARK: - Contrôles utilisateur

    /// Change de mode (`off`, `auto`, `manual`, `track`).
    @discardableResult
    func setMode(_ newMode: LumenFrameMode, timestamp: TimeInterval = 0) -> LumenFrameState {
        if newMode == .off {
            resetToOff()
            return state
        }

        let previousMode = state.mode
        let previousRect = state.viewfinderRect
        let wasLocked = state.isLocked

        state.mode = newMode
        userOverrodeAutoRect = false

        switch newMode {
        case .off:
            break

        case .auto:
            state.isLocked = false
            targetSubjectCoverage = nil
            lastSeenTimestamp = nil
            if let smoothed = smoothedSubjectImageRect,
               let vRect = imageToViewfinder(smoothed) {
                let kind = trackedKind ?? .salient
                state.viewfinderRect = LumenFrameGeometry.compositionRect(
                    forViewfinderSubject: vRect, kind: kind, aspect: aspect, viewSize: viewSize
                )
                state.status = .detecting
            } else {
                state.status = .idle
                state.viewfinderRect = nil
            }

        case .manual:
            state.isLocked = false
            targetSubjectCoverage = nil
            smoothedSubjectImageRect = nil
            trackedKind = .manual
            state.subjectKind = .manual
            state.status = .idle
            let seed = previousRect ?? CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
            state.viewfinderRect = LumenFrameGeometry.fitToAspect(seed, aspect: aspect, viewSize: viewSize)

        case .track:
            // Conserve le cadrage existant si l'utilisateur vient d'AUTO ou MANUAL.
            let seedViewRect = previousRect ?? CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
            let fitted = LumenFrameGeometry.fitToAspect(seedViewRect, aspect: aspect, viewSize: viewSize)
            state.viewfinderRect = fitted

            if previousMode == .manual || smoothedSubjectImageRect == nil {
                smoothedSubjectImageRect = viewfinderToImage(fitted)
                trackedKind = previousMode == .manual ? .manual : trackedKind
            }
            lastSeenTimestamp = timestamp
            if wasLocked {
                state.isLocked = true
                state.status = .tracking
                updateTargetCoverageFromCurrentSelection()
            } else {
                state.isLocked = false
                state.status = .tracking
            }
        }

        return state
    }

    /// Désactive immédiatement toute assistance LUMEN FRAME.
    @discardableResult
    func disableImmediately() -> LumenFrameState {
        resetToOff()
        return state
    }

    private func resetToOff() {
        state = LumenFrameState()
        smoothedSubjectImageRect = nil
        trackedKind = nil
        userOverrodeAutoRect = false
        targetSubjectCoverage = nil
        lastSeenTimestamp = nil
        lastCommandedZoom = nil
        lastZoomCommandTimestamp = -.infinity
    }

    /// Verrouille le cadre actuel et calcule la commande d'Auto Zoom associée.
    func lockCurrentFrame(timestamp: TimeInterval = 0) -> (state: LumenFrameState, zoomCommand: FrameZoomCommand?) {
        guard state.mode.isActive else { return (state, nil) }

        let selection = state.viewfinderRect ?? CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
        let fitted = LumenFrameGeometry.fitToAspect(selection, aspect: aspect, viewSize: viewSize)
        state.viewfinderRect = fitted
        state.isLocked = true
        state.status = (state.mode == .track) ? .tracking : .locked

        let decision = FrameZoomCalculator.autoZoomDecision(
            forViewfinderSelection: fitted,
            currentDisplayZoom: currentDisplayZoom,
            capabilities: zoomCapabilities
        )
        state.targetZoomDisplay = decision.targetDisplayZoom
        state.isDigitalZoomTarget = decision.isDigital
        state.wasZoomClamped = decision.wasClamped

        // Enregistre la couverture cible du sujet après application du zoom.
        let zoomRatio = decision.targetDisplayZoom / max(currentDisplayZoom, 0.01)
        if let subjImg = smoothedSubjectImageRect,
           let subjView = imageToViewfinder(subjImg) {
            let projectedSubjectHeight = min(0.92, subjView.height * zoomRatio)
            targetSubjectCoverage = max(0.10, projectedSubjectHeight)
        } else {
            // Pour un cadre manuel : après zoom, le cadre sélectionné remplit le viseur.
            let projectedWidth = min(0.95, fitted.width * zoomRatio)
            let projectedHeight = min(0.95, fitted.height * zoomRatio)
            targetSubjectCoverage = max(0.15, max(projectedWidth, projectedHeight) * 0.72)
        }

        // Après verrouillage en AUTO/MANUAL, le cadre jaune reflète la taille réelle obtenue après zoom.
        if state.mode == .auto || state.mode == .manual {
            let settledW = min(0.92, max(0.16, fitted.width * zoomRatio))
            let settledH = min(0.92, max(0.16, fitted.height * zoomRatio))
            let settled = LumenFrameGeometry.fitToAspect(
                CGRect(x: 0.5 - settledW / 2, y: 0.5 - settledH / 2, width: settledW, height: settledH),
                aspect: aspect,
                viewSize: viewSize
            )
            state.viewfinderRect = settled
        } else {
            lastSeenTimestamp = timestamp
        }

        lastZoomCommandTimestamp = timestamp
        lastCommandedZoom = decision.targetDisplayZoom

        let needsZoom = abs(decision.targetDisplayZoom - currentDisplayZoom) > 0.02
        let cmd = needsZoom ? FrameZoomCommand(
            targetDisplayZoom: decision.targetDisplayZoom,
            animated: true,
            isDigital: decision.isDigital,
            wasClamped: decision.wasClamped
        ) : nil
        return (state, cmd)
    }

    /// Déverrouille le cadre tout en conservant le mode courant.
    @discardableResult
    func unlockFrame() -> LumenFrameState {
        guard state.mode.isActive else { return state }
        state.isLocked = false
        state.targetZoomDisplay = nil
        state.wasZoomClamped = false
        targetSubjectCoverage = nil
        if state.mode == .auto {
            userOverrodeAutoRect = false
            state.status = smoothedSubjectImageRect != nil ? .detecting : .idle
        } else if state.mode == .manual {
            state.status = .idle
        } else if state.mode == .track {
            state.status = smoothedSubjectImageRect != nil ? .tracking : .searching
        }
        return state
    }

    /// Met à jour le rectangle jaune suite à un geste utilisateur (déplacement, redimensionnement ou tracé).
    @discardableResult
    func setManualViewfinderRect(_ rawRect: CGRect, timestamp: TimeInterval = 0) -> LumenFrameState {
        guard state.mode.isActive else { return state }
        let fitted = LumenFrameGeometry.fitToAspect(rawRect, aspect: aspect, viewSize: viewSize)
        state.viewfinderRect = fitted
        if state.mode == .auto {
            userOverrodeAutoRect = true
        }
        if state.isLocked {
            state.isLocked = false
            targetSubjectCoverage = nil
            state.targetZoomDisplay = nil
        }
        if state.mode == .track {
            smoothedSubjectImageRect = viewfinderToImage(fitted)
            trackedKind = .manual
            state.subjectKind = .manual
            state.status = .tracking
            lastSeenTimestamp = timestamp
        } else if state.mode == .manual {
            state.status = .idle
        }
        return state
    }

    /// Réadapte le rectangle courant lorsque l'utilisateur change le format photo (`4:3`, `16:9`, `1:1`).
    @discardableResult
    func refreshAspect(_ newAspect: CaptureAspect, viewSize newViewSize: CGSize) -> LumenFrameState {
        aspect = newAspect
        viewSize = newViewSize
        if let rect = state.viewfinderRect {
            state.viewfinderRect = LumenFrameGeometry.fitToAspect(rect, aspect: newAspect, viewSize: newViewSize)
        }
        return state
    }

    func pauseForInterruption() {
        isInterrupted = true
    }

    func resumeFromInterruption(timestamp: TimeInterval = 0) {
        isInterrupted = false
        if state.mode == .track {
            lastSeenTimestamp = timestamp
        }
    }

    // MARK: - Traitement des trames Vision

    /// Traite les candidats détectés sur une nouvelle image vidéo.
    func processFrame(
        candidates: [SubjectCandidate],
        imageSize: CGSize,
        timestamp: TimeInterval
    ) -> (state: LumenFrameState, zoomCommand: FrameZoomCommand?) {
        self.imageSize = imageSize

        guard state.mode.isActive, !isInterrupted else {
            return (state, nil)
        }

        switch state.mode {
        case .off:
            return (state, nil)

        case .manual:
            // En manuel, l'utilisateur contrôle librement son cadre ; l'IA ne le déplace pas.
            return (state, nil)

        case .auto:
            guard !state.isLocked, !userOverrodeAutoRect else {
                return (state, nil)
            }
            return handleAutoFrame(candidates: candidates, timestamp: timestamp)

        case .track:
            return handleTrackFrame(candidates: candidates, timestamp: timestamp)
        }
    }

    // MARK: - AUTO FRAME

    private func handleAutoFrame(
        candidates: [SubjectCandidate],
        timestamp: TimeInterval
    ) -> (state: LumenFrameState, zoomCommand: FrameZoomCommand?) {
        guard let best = Self.pickPrimarySubject(from: candidates) else {
            if let lastSeen = lastSeenTimestamp, timestamp - lastSeen <= config.graceLossDuration {
                return (state, nil)
            }
            smoothedSubjectImageRect = nil
            trackedKind = nil
            state.subjectKind = nil
            state.status = .idle
            state.viewfinderRect = nil
            return (state, nil)
        }

        lastSeenTimestamp = timestamp
        let smoothed = smoothRect(previous: smoothedSubjectImageRect, target: best.rect)
        smoothedSubjectImageRect = smoothed
        trackedKind = best.kind
        state.subjectKind = best.kind
        state.status = .detecting

        if let vRect = imageToViewfinder(smoothed) {
            state.viewfinderRect = LumenFrameGeometry.compositionRect(
                forViewfinderSubject: vRect,
                kind: best.kind,
                aspect: aspect,
                viewSize: viewSize
            )
        }
        return (state, nil)
    }

    // MARK: - TRACK FRAME

    private func handleTrackFrame(
        candidates: [SubjectCandidate],
        timestamp: TimeInterval
    ) -> (state: LumenFrameState, zoomCommand: FrameZoomCommand?) {
        // Pendant une rampe de zoom récente, on laisse la géométrie se stabiliser brièvement.
        let inZoomStabilizeWindow = (timestamp - lastZoomCommandTimestamp) < config.postZoomStabilizeSeconds

        let matched: SubjectCandidate?
        if let anchor = smoothedSubjectImageRect {
            matched = Self.matchTrackedSubject(
                in: candidates,
                near: anchor,
                preferredKind: trackedKind,
                minScore: config.minCandidateMatchScore
            )
        } else {
            matched = Self.pickPrimarySubject(from: candidates)
        }

        guard let target = matched else {
            return handleLostSubject(timestamp: timestamp)
        }

        // Sujet retrouvé / suivi continu.
        lastSeenTimestamp = timestamp
        let smoothed = smoothRect(previous: smoothedSubjectImageRect, target: target.rect)
        smoothedSubjectImageRect = smoothed
        if target.kind != .manual {
            trackedKind = target.kind
            state.subjectKind = target.kind
        }
        state.status = .tracking

        guard let vSubject = imageToViewfinder(smoothed) else {
            return (state, nil)
        }

        let composed = LumenFrameGeometry.compositionRect(
            forViewfinderSubject: vSubject,
            kind: trackedKind ?? target.kind,
            aspect: aspect,
            viewSize: viewSize
        )
        state.viewfinderRect = composed

        // Adaptation du zoom uniquement si le cadrage est verrouillé et hors fenêtre de stabilisation.
        guard state.isLocked, !inZoomStabilizeWindow else {
            return (state, nil)
        }
        let cmd = evaluateTrackZoom(subjectViewfinderRect: vSubject, timestamp: timestamp)
        return (state, cmd)
    }

    private func handleLostSubject(timestamp: TimeInterval) -> (state: LumenFrameState, zoomCommand: FrameZoomCommand?) {
        guard let lastSeen = lastSeenTimestamp else {
            state.status = .searching
            return (state, nil)
        }
        let elapsed = timestamp - lastSeen
        if elapsed <= config.graceLossDuration {
            // Tolérance momentanée : on garde exactement le dernier cadre sans bouger.
            state.status = .temporarilyLost
        } else {
            // Sujet disparu : on conserve le dernier cadre connu et on passe en état de recherche.
            state.status = .searching
        }
        return (state, nil)
    }

    private func evaluateTrackZoom(subjectViewfinderRect: CGRect, timestamp: TimeInterval) -> FrameZoomCommand? {
        guard let targetCoverage = targetSubjectCoverage else { return nil }
        guard timestamp - lastZoomCommandTimestamp >= config.zoomCooldownSeconds else { return nil }

        let currentCoverage = max(subjectViewfinderRect.height, subjectViewfinderRect.width)
        let referenceZoom = lastCommandedZoom ?? currentDisplayZoom
        let decision = FrameZoomCalculator.trackingZoomDecision(
            currentSubjectCoverage: currentCoverage,
            targetCoverage: targetCoverage,
            currentDisplayZoom: referenceZoom,
            capabilities: zoomCapabilities
        )

        let relDelta = abs(decision.targetDisplayZoom - referenceZoom) / max(referenceZoom, 0.01)
        guard relDelta >= config.zoomChangeDeadband else { return nil }

        // Évite toute variation brutale en bornant le ratio de zoom par palier.
        let minStepZoom = referenceZoom / config.maxTrackZoomStepRatio
        let maxStepZoom = referenceZoom * config.maxTrackZoomStepRatio
        let steppedRaw = min(max(decision.targetDisplayZoom, minStepZoom), maxStepZoom)
        let finalDecision = FrameZoomCalculator.clampZoom(steppedRaw, capabilities: zoomCapabilities, isAutoZoom: true)

        guard abs(finalDecision.targetDisplayZoom - referenceZoom) / max(referenceZoom, 0.01) >= config.zoomChangeDeadband * 0.5 else {
            return nil
        }

        lastZoomCommandTimestamp = timestamp
        lastCommandedZoom = finalDecision.targetDisplayZoom
        state.targetZoomDisplay = finalDecision.targetDisplayZoom
        state.isDigitalZoomTarget = finalDecision.isDigital
        state.wasZoomClamped = finalDecision.wasClamped

        return FrameZoomCommand(
            targetDisplayZoom: finalDecision.targetDisplayZoom,
            animated: true,
            isDigital: finalDecision.isDigital,
            wasClamped: finalDecision.wasClamped
        )
    }

    // MARK: - Sélection et correspondance des sujets

    /// Choisit le sujet principal (visage > silhouette > objet saillant), pondéré par taille et centrage.
    static func pickPrimarySubject(from candidates: [SubjectCandidate]) -> SubjectCandidate? {
        guard !candidates.isEmpty else { return nil }
        return candidates.max { a, b in
            priorityScore(for: a) < priorityScore(for: b)
        }
    }

    private static func priorityScore(for c: SubjectCandidate) -> CGFloat {
        let kindWeight: CGFloat
        switch c.kind {
        case .face: kindWeight = 3.0
        case .human: kindWeight = 2.0
        case .salient: kindWeight = 1.0
        case .manual: kindWeight = 2.5
        }
        let dx = c.center.x - 0.5
        let dy = c.center.y - 0.5
        let centerFactor = max(0.2, 1.0 - hypot(dx, dy))
        let areaFactor = min(max(sqrt(max(c.area, 0.0001)), 0.15), 0.9)
        return kindWeight * centerFactor * areaFactor * CGFloat(max(0.3, c.confidence))
    }

    /// Retrouve le candidat correspondant le mieux au sujet suivi (`near`), en tolérant les variations d'échelle.
    static func matchTrackedSubject(
        in candidates: [SubjectCandidate],
        near anchor: CGRect,
        preferredKind: SubjectKind?,
        minScore: CGFloat = 0.22
    ) -> SubjectCandidate? {
        var bestCandidate: SubjectCandidate?
        var bestScore: CGFloat = 0

        let anchorCenter = CGPoint(x: anchor.midX, y: anchor.midY)
        let anchorSize = max(anchor.width * anchor.height, 0.0001)

        for candidate in candidates {
            let iou = LumenFrameGeometry.iou(candidate.rect, anchor)
            let dist = hypot(candidate.center.x - anchorCenter.x, candidate.center.y - anchorCenter.y)
            let centerScore = max(0, 1.0 - dist / 0.45)

            let candSize = max(candidate.rect.width * candidate.rect.height, 0.0001)
            let sizeRatio = min(candSize, anchorSize) / max(candSize, anchorSize)

            let kindBonus: CGFloat = (preferredKind != nil && candidate.kind == preferredKind) ? 0.12 : 0.0
            let score = iou * 0.45 + centerScore * 0.40 + sizeRatio * 0.15 + kindBonus

            if score >= minScore && score > bestScore {
                bestScore = score
                bestCandidate = candidate
            }
        }
        return bestCandidate
    }

    // MARK: - Lissage temporel (EMA + zone morte)

    private func smoothRect(previous: CGRect?, target: CGRect) -> CGRect {
        guard let prev = previous else { return target }

        let dx = target.midX - prev.midX
        let dy = target.midY - prev.midY
        let dw = target.width - prev.width
        let dh = target.height - prev.height

        // Zone morte contre le micro-bruit de détection.
        let effectiveDx = abs(dx) < config.jitterDeadband ? 0 : dx
        let effectiveDy = abs(dy) < config.jitterDeadband ? 0 : dy
        let effectiveDw = abs(dw) < config.jitterDeadband ? 0 : dw
        let effectiveDh = abs(dh) < config.jitterDeadband ? 0 : dh

        let cx = prev.midX + effectiveDx * config.positionEMAAlpha
        let cy = prev.midY + effectiveDy * config.positionEMAAlpha
        let w = max(0.03, prev.width + effectiveDw * config.sizeEMAAlpha)
        let h = max(0.03, prev.height + effectiveDh * config.sizeEMAAlpha)

        return CGRect(
            x: min(max(cx - w / 2, 0), 1 - w),
            y: min(max(cy - h / 2, 0), 1 - h),
            width: w,
            height: h
        )
    }

    // MARK: - Helpers de conversion

    private func imageToViewfinder(_ imageRect: CGRect) -> CGRect? {
        guard imageSize.width > 0, imageSize.height > 0, viewSize.width > 0, viewSize.height > 0 else {
            return imageRect
        }
        return LumenFrameGeometry.imageToViewfinder(
            imageRect,
            imageSize: imageSize,
            viewSize: viewSize,
            isMirrored: isMirrored
        )
    }

    private func viewfinderToImage(_ viewRect: CGRect) -> CGRect? {
        guard imageSize.width > 0, imageSize.height > 0, viewSize.width > 0, viewSize.height > 0 else {
            return viewRect
        }
        return LumenFrameGeometry.viewfinderToImage(
            viewRect,
            imageSize: imageSize,
            viewSize: viewSize,
            isMirrored: isMirrored
        )
    }

    private func currentImageRectFromViewfinder() -> CGRect? {
        guard let rect = state.viewfinderRect else { return nil }
        return viewfinderToImage(rect)
    }

    private func updateTargetCoverageFromCurrentSelection() {
        if let subjImg = smoothedSubjectImageRect, let subjView = imageToViewfinder(subjImg) {
            targetSubjectCoverage = max(0.10, max(subjView.height, subjView.width))
        } else if let rect = state.viewfinderRect {
            targetSubjectCoverage = max(0.15, max(rect.height, rect.width) * 0.72)
        }
    }
}
