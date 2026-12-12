import SwiftUI

/// Surcouche interactive du viseur pour LUMEN FRAME :
/// affiche le rectangle jaune animé, les poignées de redimensionnement,
/// le glisser-déposer, le tracé libre en mode MANUAL et l'indicateur d'état.
struct SmartFrameOverlay: View {
    @ObservedObject var camera: CameraManager

    @State private var dragStartNormRect: CGRect?
    @State private var isDraggingFrame = false
    @State private var isSizingFrame = false
    @State private var pulseOpacity: Double = 1.0

    private enum Corner {
        case topLeft, topRight, bottomLeft, bottomRight
    }

    var body: some View {
        GeometryReader { geo in
            let viewSize = geo.size
            let state = camera.frameState

            ZStack(alignment: .topLeading) {
                // Zone de tracé libre en mode MANUAL (déverrouillé) sans bloquer les taps de mise au point.
                if state.mode == .manual && !state.isLocked {
                    Color.clear
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 14)
                                .onChanged { value in
                                    isDraggingFrame = true
                                    isSizingFrame = true
                                    let p1 = value.startLocation
                                    let p2 = value.location
                                    let rawPoints = CGRect(
                                        x: min(p1.x, p2.x),
                                        y: min(p1.y, p2.y),
                                        width: max(24, abs(p2.x - p1.x)),
                                        height: max(24, abs(p2.y - p1.y))
                                    )
                                    let norm = LumenFrameGeometry.pointsToViewfinderNormalized(rawPoints, viewSize: viewSize)
                                    camera.updateSmartFrameRect(norm)
                                }
                                .onEnded { _ in
                                    isDraggingFrame = false
                                    isSizingFrame = false
                                    camera.lockLumenFrame()
                                }
                        )
                }

                if state.mode.isActive, let normRect = state.viewfinderRect {
                    let ptRect = LumenFrameGeometry.viewfinderNormalizedToPoints(normRect, viewSize: viewSize)
                    frameBox(state: state, normRect: normRect, ptRect: ptRect, viewSize: viewSize)
                }

                if state.mode.isActive && !state.isLocked && state.mode != .track {
                    VStack {
                        Spacer()
                        Text("Ajuste le cadre · verrouille au relâchement")
                            .font(Theme.font(11, .medium))
                            .foregroundStyle(Theme.textPrimary.opacity(0.9))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(.black.opacity(0.55), in: Capsule())
                            .padding(.bottom, 8)
                    }
                    .frame(maxWidth: .infinity)
                    .allowsHitTesting(false)
                }
            }
            .onAppear {
                camera.updateViewfinderSize(viewSize)
            }
            .onChange(of: viewSize) { _, newSize in
                camera.updateViewfinderSize(newSize)
            }
            .onChange(of: state.status) { _, status in
                if status == .searching {
                    withAnimation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true)) {
                        pulseOpacity = 0.45
                    }
                } else {
                    withAnimation(.easeOut(duration: 0.2)) {
                        pulseOpacity = 1.0
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func frameBox(state: LumenFrameState, normRect: CGRect, ptRect: CGRect, viewSize: CGSize) -> some View {
        let isSearching = state.status == .searching
        let lineWidth: CGFloat = isSizingFrame ? 2.5 : (state.isLocked ? 1.4 : 1.7)
        let strokeStyle = StrokeStyle(
            lineWidth: lineWidth,
            lineCap: .round,
            lineJoin: .round,
            dash: isSearching ? [6, 5] : []
        )

        ZStack(alignment: .topLeading) {
            // Corps principal du rectangle jaune (déplacement manuel).
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Theme.accent, style: strokeStyle)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Theme.accent.opacity(state.isLocked ? 0.04 : 0.02))
                )
                .shadow(color: .black.opacity(0.45), radius: 3, x: 0, y: 1)
                .opacity(isSearching ? pulseOpacity : 1.0)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 6)
                        .onChanged { value in
                            if dragStartNormRect == nil {
                                dragStartNormRect = normRect
                            }
                            isDraggingFrame = true
                            guard let start = dragStartNormRect, viewSize.width > 0, viewSize.height > 0 else { return }
                            let dx = value.translation.width / viewSize.width
                            let dy = value.translation.height / viewSize.height
                            let moved = CGRect(
                                x: start.minX + dx,
                                y: start.minY + dy,
                                width: start.width,
                                height: start.height
                            )
                            camera.updateSmartFrameRect(moved)
                        }
                        .onEnded { _ in
                            dragStartNormRect = nil
                            isDraggingFrame = false
                        }
                )

            // Poignées de coin élégantes (redimensionnement interactif).
            cornerHandle(.topLeft, normRect: normRect, ptRect: ptRect, viewSize: viewSize)
                .position(x: 0, y: 0)
            cornerHandle(.topRight, normRect: normRect, ptRect: ptRect, viewSize: viewSize)
                .position(x: ptRect.width, y: 0)
            cornerHandle(.bottomLeft, normRect: normRect, ptRect: ptRect, viewSize: viewSize)
                .position(x: 0, y: ptRect.height)
            cornerHandle(.bottomRight, normRect: normRect, ptRect: ptRect, viewSize: viewSize)
                .position(x: ptRect.width, y: ptRect.height)

            // Badge discret d'état (AUTO / MANUAL / LOCK / TRACK / RECHERCHE…).
            statusBadge(for: state)
                .offset(x: 6, y: ptRect.minY > 24 ? -22 : 6)
        }
        .frame(width: max(20, ptRect.width), height: max(20, ptRect.height))
        .position(x: ptRect.midX, y: ptRect.midY)
        .animation(isDraggingFrame ? nil : .spring(response: 0.24, dampingFraction: 0.84), value: normRect)
    }

    @ViewBuilder
    private func statusBadge(for state: LumenFrameState) -> some View {
        let label: String = {
            if state.status == .searching { return "RECHERCHE…" }
            if state.mode == .track && state.isLocked {
                return "TRACK · \(CameraManager.formatZoom(camera.zoomDisplay))×"
            }
            if state.isLocked {
                return "LOCK · \(CameraManager.formatZoom(camera.zoomDisplay))×"
            }
            return state.mode.rawValue
        }()

        HStack(spacing: 4) {
            if state.status.isActivelyTracking {
                Circle()
                    .fill(state.status == .tracking ? Color.green : Theme.accent)
                    .frame(width: 6, height: 6)
            } else if state.isLocked {
                Image(systemName: "lock.fill")
                    .font(.system(size: 8, weight: .bold))
            }
            Text(label)
                .font(Theme.font(10, .bold))
                .tracking(0.6)
                .monospacedDigit()
        }
        .foregroundStyle(state.isLocked ? Color.black : Theme.accent)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(
            Capsule().fill(state.isLocked ? Theme.accent : Color.black.opacity(0.65))
        )
        .overlay(
            Capsule().stroke(Theme.accent.opacity(state.isLocked ? 0 : 0.6), lineWidth: 0.8)
        )
        .allowsHitTesting(false)
    }

    private func cornerHandle(_ corner: Corner, normRect: CGRect, ptRect: CGRect, viewSize: CGSize) -> some View {
        ZStack {
            // Zone tactile généreuse (34x34) autour d'un coin fin et discret.
            Color.clear.frame(width: 34, height: 34)
            if corner == .bottomRight {
                Circle()
                    .fill(Theme.accent)
                    .frame(width: isSizingFrame ? 14 : 11, height: isSizingFrame ? 14 : 11)
                    .overlay(Circle().stroke(Color.black.opacity(0.6), lineWidth: 1))
                    .shadow(color: .black.opacity(0.45), radius: 2, x: 0, y: 1)
            } else {
                CornerBracket(corner: corner)
                    .stroke(Theme.accent, style: StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round))
                    .frame(width: 14, height: 14)
            }
        }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 2)
                .onChanged { value in
                    if dragStartNormRect == nil {
                        dragStartNormRect = normRect
                    }
                    isDraggingFrame = true
                    isSizingFrame = true
                    guard let start = dragStartNormRect, viewSize.width > 0, viewSize.height > 0 else { return }
                    let dx = value.translation.width / viewSize.width
                    let dy = value.translation.height / viewSize.height
                    let resized = resizeRect(start, corner: corner, dx: dx, dy: dy)
                    camera.updateSmartFrameRect(resized)
                }
                .onEnded { _ in
                    let shouldAutoLock = camera.frameState.mode == .manual || camera.frameState.mode == .auto
                    dragStartNormRect = nil
                    isDraggingFrame = false
                    isSizingFrame = false
                    if shouldAutoLock {
                        camera.lockLumenFrame()
                    }
                }
        )
    }

    private func resizeRect(_ start: CGRect, corner: Corner, dx: CGFloat, dy: CGFloat) -> CGRect {
        let minSide: CGFloat = 0.16
        var minX = start.minX
        var maxX = start.maxX
        var minY = start.minY
        var maxY = start.maxY

        switch corner {
        case .topLeft:
            minX = min(start.minX + dx, maxX - minSide)
            minY = min(start.minY + dy, maxY - minSide)
        case .topRight:
            maxX = max(start.maxX + dx, minX + minSide)
            minY = min(start.minY + dy, maxY - minSide)
        case .bottomLeft:
            minX = min(start.minX + dx, maxX - minSide)
            maxY = max(start.maxY + dy, minY + minSide)
        case .bottomRight:
            maxX = max(start.maxX + dx, minX + minSide)
            maxY = max(start.maxY + dy, minY + minSide)
        }

        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    private struct CornerBracket: Shape {
        let corner: Corner

        func path(in rect: CGRect) -> Path {
            var p = Path()
            let arm = min(rect.width, rect.height) * 0.85
            switch corner {
            case .topLeft:
                p.move(to: CGPoint(x: rect.minX, y: rect.minY + arm))
                p.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
                p.addLine(to: CGPoint(x: rect.minX + arm, y: rect.minY))
            case .topRight:
                p.move(to: CGPoint(x: rect.maxX - arm, y: rect.minY))
                p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
                p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + arm))
            case .bottomLeft:
                p.move(to: CGPoint(x: rect.minX, y: rect.maxY - arm))
                p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
                p.addLine(to: CGPoint(x: rect.minX + arm, y: rect.maxY))
            case .bottomRight:
                p.move(to: CGPoint(x: rect.maxX - arm, y: rect.maxY))
                p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
                p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - arm))
            }
            return p
        }
    }
}
