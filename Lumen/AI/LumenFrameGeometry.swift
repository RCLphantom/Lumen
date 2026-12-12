import CoreGraphics
import Foundation

/// Utilitaires géométriques purs et déterministes pour la synchronisation entre
/// Apple Vision, le flux vidéo (`aspectFill`) et le viseur SwiftUI, ainsi que
/// pour le calcul d'Auto Zoom.
enum LumenFrameGeometry {

    // MARK: - Conversions de coordonnées

    /// Convertit un rectangle Vision normalisé (origine en bas à gauche) vers
    /// des coordonnées image normalisées (origine en haut à gauche).
    static func visionToTopLeft(_ visionRect: CGRect) -> CGRect {
        CGRect(
            x: visionRect.minX,
            y: 1.0 - visionRect.maxY,
            width: visionRect.width,
            height: visionRect.height
        )
    }

    /// Convertit un rectangle normalisé image (origine en haut à gauche) vers
    /// l'espace Vision normalisé (origine en bas à gauche).
    static func topLeftToVision(_ topLeftRect: CGRect) -> CGRect {
        CGRect(
            x: topLeftRect.minX,
            y: 1.0 - topLeftRect.maxY,
            width: topLeftRect.width,
            height: topLeftRect.height
        )
    }

    /// Convertit un rectangle image normalisé (origine en haut à gauche) en rectangle
    /// normalisé dans le viseur (`0...1`), en tenant compte du recadrage `.resizeAspectFill`
    /// et du miroir éventuel (caméra frontale).
    static func imageToViewfinder(
        _ imageRect: CGRect,
        imageSize: CGSize,
        viewSize: CGSize,
        isMirrored: Bool = false
    ) -> CGRect? {
        guard imageSize.width > 0, imageSize.height > 0,
              viewSize.width > 0, viewSize.height > 0,
              imageRect.width > 0, imageRect.height > 0 else {
            return nil
        }

        let scale = max(viewSize.width / imageSize.width, viewSize.height / imageSize.height)
        let scaledW = imageSize.width * scale
        let scaledH = imageSize.height * scale
        let offsetX = (viewSize.width - scaledW) / 2.0
        let offsetY = (viewSize.height - scaledH) / 2.0

        let mx = isMirrored ? (1.0 - imageRect.maxX) : imageRect.minX
        let vx = mx * scaledW + offsetX
        let vy = imageRect.minY * scaledH + offsetY
        let vw = imageRect.width * scaledW
        let vh = imageRect.height * scaledH

        let normalized = CGRect(
            x: vx / viewSize.width,
            y: vy / viewSize.height,
            width: vw / viewSize.width,
            height: vh / viewSize.height
        )
        let unit = CGRect(x: 0, y: 0, width: 1, height: 1)
        let visible = normalized.intersection(unit)
        guard !visible.isNull, visible.width > 0.001, visible.height > 0.001 else {
            return nil
        }
        return visible
    }

    /// Convertit un rectangle normalisé du viseur (`0...1`) en rectangle normalisé image
    /// (origine en haut à gauche), en inversant `.resizeAspectFill` et le miroir éventuel.
    static func viewfinderToImage(
        _ viewRect: CGRect,
        imageSize: CGSize,
        viewSize: CGSize,
        isMirrored: Bool = false
    ) -> CGRect? {
        guard imageSize.width > 0, imageSize.height > 0,
              viewSize.width > 0, viewSize.height > 0,
              viewRect.width > 0, viewRect.height > 0 else {
            return nil
        }

        let scale = max(viewSize.width / imageSize.width, viewSize.height / imageSize.height)
        let scaledW = imageSize.width * scale
        let scaledH = imageSize.height * scale
        let offsetX = (viewSize.width - scaledW) / 2.0
        let offsetY = (viewSize.height - scaledH) / 2.0

        let vx = viewRect.minX * viewSize.width
        let vy = viewRect.minY * viewSize.height
        let vw = viewRect.width * viewSize.width
        let vh = viewRect.height * viewSize.height

        let mx = (vx - offsetX) / scaledW
        let my = (vy - offsetY) / scaledH
        let mw = vw / scaledW
        let mh = vh / scaledH

        let ix = isMirrored ? (1.0 - (mx + mw)) : mx
        let raw = CGRect(x: ix, y: my, width: mw, height: mh)
        let unit = CGRect(x: 0, y: 0, width: 1, height: 1)
        let clamped = raw.intersection(unit)
        guard !clamped.isNull, clamped.width > 0.001, clamped.height > 0.001 else {
            return nil
        }
        return clamped
    }

    /// Convertit un rectangle normalisé du viseur (`0...1`) en points SwiftUI.
    static func viewfinderNormalizedToPoints(_ normalizedRect: CGRect, viewSize: CGSize) -> CGRect {
        CGRect(
            x: normalizedRect.minX * viewSize.width,
            y: normalizedRect.minY * viewSize.height,
            width: normalizedRect.width * viewSize.width,
            height: normalizedRect.height * viewSize.height
        )
    }

    /// Convertit un rectangle en points SwiftUI vers l'espace normalisé du viseur (`0...1`).
    static func pointsToViewfinderNormalized(_ pointRect: CGRect, viewSize: CGSize) -> CGRect {
        guard viewSize.width > 0, viewSize.height > 0 else { return .zero }
        return CGRect(
            x: pointRect.minX / viewSize.width,
            y: pointRect.minY / viewSize.height,
            width: pointRect.width / viewSize.width,
            height: pointRect.height / viewSize.height
        )
    }

    // MARK: - Proportions & cadrage

    /// Ajuste un rectangle normalisé du viseur pour respecter le rapport `aspect` dans `viewSize`,
    /// tout en le maintenant dans `[inset, 1 - inset]`.
    static func fitToAspect(
        _ rect: CGRect,
        aspect: CaptureAspect,
        viewSize: CGSize,
        minNormalizedSide: CGFloat = 0.16,
        maxNormalizedSide: CGFloat = 0.94,
        inset: CGFloat = 0.02
    ) -> CGRect {
        let ratioInPoints: CGFloat
        if viewSize.width > 0, viewSize.height > 0 {
            let isLandscape = viewSize.width > viewSize.height
            let photoRatio = isLandscape ? (1.0 / aspect.portraitRatio) : aspect.portraitRatio
            let viewRatio = viewSize.width / viewSize.height
            // Dans le viseur normalisé, w_norm / h_norm = photoRatio / viewRatio.
            ratioInPoints = photoRatio / max(viewRatio, 0.001)
        } else {
            ratioInPoints = 1.0
        }

        // Choisit la taille de base à partir de la dimension la plus contraignante.
        var w = max(rect.width, minNormalizedSide)
        var h = w / max(ratioInPoints, 0.001)
        if h < rect.height {
            h = max(rect.height, minNormalizedSide)
            w = h * ratioInPoints
        }

        // Applique les bornes min/max.
        if w < minNormalizedSide {
            w = minNormalizedSide
            h = w / ratioInPoints
        }
        if h < minNormalizedSide {
            h = minNormalizedSide
            w = h * ratioInPoints
        }
        let maxW = min(maxNormalizedSide, 1.0 - 2 * inset)
        let maxH = min(maxNormalizedSide, 1.0 - 2 * inset)
        if w > maxW {
            w = maxW
            h = w / ratioInPoints
        }
        if h > maxH {
            h = maxH
            w = h * ratioInPoints
        }

        let cx = min(max(rect.midX, inset + w / 2), 1.0 - inset - w / 2)
        let cy = min(max(rect.midY, inset + h / 2), 1.0 - inset - h / 2)
        return CGRect(x: cx - w / 2, y: cy - h / 2, width: w, height: h)
    }

    /// Calcule un rectangle de cadrage jaune harmonieux autour d'un sujet détecté dans le viseur.
    static func compositionRect(
        forViewfinderSubject subject: CGRect,
        kind: SubjectKind,
        aspect: CaptureAspect,
        viewSize: CGSize
    ) -> CGRect {
        let padding: CGFloat
        let verticalShift: CGFloat
        switch kind {
        case .face:
            padding = 2.4
            // Laisse un peu d'air au-dessus de la tête et inclut le haut du buste.
            verticalShift = 0.08 * subject.height
        case .human:
            padding = 1.32
            verticalShift = 0.0
        case .salient, .manual:
            padding = 1.40
            verticalShift = 0.0
        }

        let expanded = CGRect(
            x: subject.midX - (subject.width * padding) / 2,
            y: (subject.midY + verticalShift) - (subject.height * padding) / 2,
            width: subject.width * padding,
            height: subject.height * padding
        )
        return fitToAspect(expanded, aspect: aspect, viewSize: viewSize)
    }

    /// Intersection sur Union (IoU) entre deux rectangles.
    static func iou(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let inter = a.intersection(b)
        guard !inter.isNull, inter.width > 0, inter.height > 0 else { return 0 }
        let interArea = inter.width * inter.height
        let unionArea = a.width * a.height + b.width * b.height - interArea
        guard unionArea > 0 else { return 0 }
        return interArea / unionArea
    }
}

/// Calculateur pur du facteur d'Auto Zoom à partir d'un rectangle de sélection et des capacités matérielles.
enum FrameZoomCalculator {

    /// Calcule le facteur de zoom affiché cible lorsque l'utilisateur verrouille `selectionRect`
    /// (normalisé `0...1` dans le viseur) depuis `currentDisplayZoom`.
    static func autoZoomDecision(
        forViewfinderSelection selectionRect: CGRect,
        currentDisplayZoom: CGFloat,
        capabilities: ZoomCapabilities
    ) -> AutoZoomDecision {
        let safeW = min(max(selectionRect.width, 0.05), 1.0)
        let safeH = min(max(selectionRect.height, 0.05), 1.0)
        // On garantit que tout le cadre sélectionné reste visible sans rogner le sujet.
        let relativeScale = min(1.0 / safeW, 1.0 / safeH)
        let rawTarget = max(0.1, currentDisplayZoom) * relativeScale
        return clampZoom(rawTarget, capabilities: capabilities, isAutoZoom: true)
    }

    /// Calcule le zoom souhaité en mode TRACK pour maintenir le sujet à la couverture cible (`targetCoverage`).
    static func trackingZoomDecision(
        currentSubjectCoverage: CGFloat,
        targetCoverage: CGFloat,
        currentDisplayZoom: CGFloat,
        capabilities: ZoomCapabilities
    ) -> AutoZoomDecision {
        let safeCurrent = max(currentSubjectCoverage, 0.03)
        let safeTarget = min(max(targetCoverage, 0.08), 0.90)
        let ratio = safeTarget / safeCurrent
        let rawTarget = max(0.1, currentDisplayZoom) * ratio
        return clampZoom(rawTarget, capabilities: capabilities, isAutoZoom: true)
    }

    /// Borne un zoom aux limites physiques réelles de l'appareil (optique puis numérique raisonnable).
    static func clampZoom(
        _ rawZoom: CGFloat,
        capabilities: ZoomCapabilities,
        isAutoZoom: Bool
    ) -> AutoZoomDecision {
        let minZ = capabilities.minDisplayZoom
        let maxZ = capabilities.effectiveMaxZoom(isAutoZoom: isAutoZoom)
        let clamped = min(max(rawZoom, minZ), maxZ)
        let wasClamped = rawZoom < minZ - 0.001 || rawZoom > maxZ + 0.001
        return AutoZoomDecision(
            targetDisplayZoom: clamped,
            isDigital: capabilities.isDigital(displayZoom: clamped),
            wasClamped: wasClamped
        )
    }
}
