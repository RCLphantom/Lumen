import AVFoundation
import SwiftUI

struct CameraScreen: View {
    @EnvironmentObject var camera: CameraManager
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var library: PhotoLibraryManager
    @Binding var showGallery: Bool
    @Binding var showSettings: Bool
    @State private var showPro = false

    var body: some View {
        VStack(spacing: 0) {
            TopBar(showPro: $showPro, showSettings: $showSettings)

            GeometryReader { geo in
                let ratio = camera.aspect.portraitRatio
                let w = min(geo.size.width, geo.size.height * ratio)
                let h = w / ratio
                Viewfinder()
                    .frame(width: w, height: h)
                    .position(x: geo.size.width / 2, y: geo.size.height / 2)
                    .animation(.easeInOut(duration: 0.25), value: camera.aspect)
            }

            if showPro {
                ProPanel()
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            } else {
                if camera.frameState.mode.isActive {
                    FrameControlBar()
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                LensRow()
                    .transition(.opacity)
            }
            ModePicker()
            ShutterRow(showGallery: $showGallery)
        }
        .background(Theme.background.ignoresSafeArea())
        .animation(.easeInOut(duration: 0.22), value: showPro)
        .animation(.easeInOut(duration: 0.20), value: camera.frameState.mode)
        .onChange(of: camera.mode) { _, mode in
            if mode == .pro { withAnimation { showPro = true } }
        }
        .overlay(alignment: .top) {
            if let toast = camera.toast {
                Text(toast)
                    .font(Theme.font(13, .medium))
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.top, 60)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: camera.toast)
    }
}

// MARK: - Barre du haut

private struct TopBar: View {
    @EnvironmentObject var camera: CameraManager
    @Binding var showPro: Bool
    @Binding var showSettings: Bool

    var body: some View {
        HStack(spacing: 0) {
            if camera.mode.isVideo {
                IconButton(systemName: camera.torchOn ? "flashlight.on.fill" : "flashlight.off.fill", active: camera.torchOn,
                           disabled: !camera.capabilities.hasTorch) { camera.toggleTorch() }
            } else {
                IconButton(systemName: camera.flash.icon, active: camera.flash != .off,
                           disabled: !camera.capabilities.hasFlash) { camera.cycleFlash() }
            }
            Spacer()
            Button { camera.cycleTimer() } label: {
                HStack(spacing: 3) {
                    Image(systemName: "timer").font(.system(size: 17, weight: .light))
                    if camera.timerSeconds > 0 { Text("\(camera.timerSeconds)s").font(Theme.font(12, .medium)) }
                }
                .foregroundStyle(camera.timerSeconds > 0 ? Theme.accent : Theme.textPrimary)
                .frame(height: 40).padding(.horizontal, 8)
            }
            .buttonStyle(.plain)
            .disabled(camera.mode.isVideo)
            .opacity(camera.mode.isVideo ? 0.3 : 1)
            Spacer()
            Button { camera.cycleAspect() } label: {
                Text(camera.aspect.rawValue).font(Theme.font(13, .medium)).foregroundStyle(Theme.textPrimary)
                    .frame(height: 40).padding(.horizontal, 8)
            }
            .buttonStyle(.plain)
            .disabled(camera.mode.isVideo)
            .opacity(camera.mode.isVideo ? 0.3 : 1)
            Spacer()
            IconButton(systemName: camera.aeafLocked ? "lock.fill" : "lock.open", active: camera.aeafLocked) { camera.toggleAEAFLock() }
            Spacer()
            IconButton(systemName: "slider.horizontal.3", active: showPro) { withAnimation { showPro.toggle() } }
            IconButton(systemName: "gearshape") { showSettings = true }
        }
        .padding(.horizontal, 8)
        .frame(height: 48)
    }
}

// MARK: - Viseur

private struct Viewfinder: View {
    @EnvironmentObject var camera: CameraManager
    @EnvironmentObject var settings: AppSettings
    @State private var pinching = false
    @State private var flashOpacity = 0.0

    var body: some View {
        ZStack {
            CameraPreview(layer: camera.previewLayer)

            if settings.showGrid { GridOverlay() }
            AnalysisOverlays(live: camera.live)
            if settings.showLevel { LevelOverlay(level: camera.level) }
            FocusSquare()
            SmartFrameOverlay(camera: camera)

            if camera.isInterrupted {
                Text("CAMÉRA EN PAUSE")
                    .font(Theme.font(11, .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(.black.opacity(0.65), in: Capsule())
            }

            if let n = camera.countdown {
                Text("\(n)")
                    .font(.system(size: 120, weight: .ultraLight))
                    .foregroundStyle(.white)
                    .shadow(radius: 8)
                    .transition(.scale.combined(with: .opacity))
                    .id(n)
            }
            if camera.isRecording {
                VStack {
                    HStack(spacing: 6) {
                        Circle().fill(Theme.danger).frame(width: 8, height: 8)
                        Text(timeString(camera.recordingSeconds)).font(Theme.font(14, .medium)).monospacedDigit()
                    }
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(.black.opacity(0.5), in: Capsule())
                    .padding(.top, 10)
                    Spacer()
                }
            }
            if camera.isDigitalZoom {
                VStack { Spacer(); HStack { Text("ZOOM NUM.").font(Theme.font(10, .medium)).foregroundStyle(Theme.accent)
                    .padding(.horizontal, 8).padding(.vertical, 3).background(.black.opacity(0.5), in: Capsule()); Spacer() }.padding(8) }
            }
            Color.white.opacity(flashOpacity).allowsHitTesting(false)
        }
        .clipped()
        .contentShape(Rectangle())
        .gesture(
            SpatialTapGesture(count: 2).onEnded { camera.lockAEAF(atLayerPoint: $0.location) }
                .exclusively(before: SpatialTapGesture().onEnded { camera.focus(atLayerPoint: $0.location) })
        )
        .simultaneousGesture(
            MagnifyGesture()
                .onChanged { value in
                    if !pinching { pinching = true; camera.beginPinch() }
                    camera.updatePinch(scale: value.magnification)
                }
                .onEnded { _ in pinching = false }
        )
        .onChange(of: camera.shutterFlashToken) { _, _ in
            flashOpacity = 0.75
            withAnimation(.easeOut(duration: 0.25)) { flashOpacity = 0 }
        }
        .animation(.easeInOut(duration: 0.2), value: camera.countdown)
    }

    private func timeString(_ s: Int) -> String {
        String(format: "%02d:%02d", s / 60, s % 60)
    }
}

struct CameraPreview: UIViewRepresentable {
    let layer: AVCaptureVideoPreviewLayer

    func makeUIView(context: Context) -> PreviewHostView {
        let v = PreviewHostView()
        v.attach(layer)
        return v
    }
    func updateUIView(_ uiView: PreviewHostView, context: Context) {}
}

final class PreviewHostView: UIView {
    private var previewLayer: AVCaptureVideoPreviewLayer?

    func attach(_ l: AVCaptureVideoPreviewLayer) {
        previewLayer = l
        backgroundColor = .black
        layer.addSublayer(l)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        previewLayer?.frame = bounds
        CATransaction.commit()
    }
}

// MARK: - Surcouches

private struct GridOverlay: View {
    var body: some View {
        GeometryReader { geo in
            Path { p in
                for i in 1...2 {
                    let x = geo.size.width * CGFloat(i) / 3
                    let y = geo.size.height * CGFloat(i) / 3
                    p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: geo.size.height))
                    p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: geo.size.width, y: y))
                }
            }
            .stroke(Color.white.opacity(0.35), lineWidth: 0.5)
        }
        .allowsHitTesting(false)
    }
}

private struct FocusSquare: View {
    @EnvironmentObject var camera: CameraManager
    var body: some View {
        ZStack {
            if let ind = camera.focusIndicator {
                RoundedRectangle(cornerRadius: 4)
                    .stroke(Theme.accent, lineWidth: 1.2)
                    .frame(width: 72, height: 72)
                    .overlay(alignment: .bottom) {
                        if ind.locked {
                            Text("AE/AF").font(Theme.font(9, .bold)).foregroundStyle(.black)
                                .padding(.horizontal, 4).background(Theme.accent).offset(y: 14)
                        }
                    }
                    .position(ind.point)
                    .transition(.scale(scale: 1.4).combined(with: .opacity))
                    .id(ind.id)
            }
        }
        .animation(.easeOut(duration: 0.2), value: camera.focusIndicator)
        .allowsHitTesting(false)
    }
}

private struct AnalysisOverlays: View {
    @ObservedObject var live: LiveAnalysis
    @EnvironmentObject var settings: AppSettings

    var body: some View {
        ZStack {
            if settings.showZebra, let img = live.zebraImage {
                Image(decorative: img, scale: 1).resizable().scaledToFill().opacity(0.55).allowsHitTesting(false)
            }
            if settings.showPeaking, let img = live.peakingImage {
                Image(decorative: img, scale: 1).resizable().scaledToFill().allowsHitTesting(false)
            }
            VStack(alignment: .leading) {
                HStack(alignment: .top) {
                    if settings.showHistogram { HistogramView(values: live.histogram) }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 4) {
                        if (settings.showZebra || settings.showHistogram) && live.clippedFraction > 0.02 {
                            Text(String(format: "SURÉXPOSÉ %.0f%%", live.clippedFraction * 100))
                                .font(Theme.font(10, .bold)).foregroundStyle(.black)
                                .padding(.horizontal, 6).padding(.vertical, 2).background(Theme.danger, in: Capsule())
                        }
                        if (settings.showHistogram || settings.showZebra || settings.showPeaking) && live.iso > 0 {
                            Text("ISO \(Int(live.iso)) · \(ExposureController.shutterLabel(live.shutterSeconds))")
                                .font(Theme.font(10, .medium)).monospacedDigit()
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(.black.opacity(0.5), in: Capsule())
                        }
                    }
                }
                Spacer()
                if settings.aiAssistantEnabled, let tip = live.refinedTip ?? live.displayedTip {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkle").font(.system(size: 11, weight: .light)).foregroundStyle(Theme.accent)
                        Text(tip).font(Theme.font(12, .medium)).multilineTextAlignment(.leading)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(.black.opacity(0.55), in: Capsule())
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, 8)
                    .transition(.opacity)
                    .id(tip)
                }
            }
            .padding(8)
            .animation(.easeInOut(duration: 0.25), value: live.displayedTip)
        }
        .allowsHitTesting(false)
    }
}

private struct HistogramView: View {
    let values: [Float]
    var body: some View {
        Canvas { ctx, size in
            guard !values.isEmpty else { return }
            let bw = size.width / CGFloat(values.count)
            for (i, v) in values.enumerated() {
                let h = max(1, CGFloat(v) * size.height)
                let rect = CGRect(x: CGFloat(i) * bw, y: size.height - h, width: max(1, bw - 0.5), height: h)
                ctx.fill(Path(rect), with: .color(.white.opacity(0.85)))
            }
        }
        .frame(width: 110, height: 44)
        .padding(4)
        .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 6))
    }
}

private struct LevelOverlay: View {
    @ObservedObject var level: LevelMonitor

    var body: some View {
        ZStack {
            if level.isFlat {
                let centered = abs(level.bubble.x) < 0.05 && abs(level.bubble.y) < 0.05
                Circle().stroke(centered ? Theme.accent : Color.white.opacity(0.7), lineWidth: 1).frame(width: 64, height: 64)
                Circle().fill(centered ? Theme.accent : Color.white.opacity(0.8)).frame(width: 14, height: 14)
                    .offset(x: level.bubble.x * 26, y: level.bubble.y * 26)
                Rectangle().fill(Color.white.opacity(0.4)).frame(width: 90, height: 0.5)
                Rectangle().fill(Color.white.opacity(0.4)).frame(width: 0.5, height: 90)
            } else {
                let aligned = abs(level.rollDegrees) < 1
                HStack(spacing: 6) {
                    Rectangle().fill(Color.white.opacity(0.35)).frame(width: 22, height: 1)
                    Rectangle().fill(aligned ? Theme.accent : Color.white.opacity(0.85)).frame(width: 70, height: 1.4)
                        .rotationEffect(.degrees(-level.rollDegrees))
                    Rectangle().fill(Color.white.opacity(0.35)).frame(width: 22, height: 1)
                }
                if abs(level.rollDegrees) >= 1 {
                    Text(String(format: "%+.0f°", level.rollDegrees))
                        .font(Theme.font(10, .medium)).monospacedDigit().foregroundStyle(.white.opacity(0.8)).offset(y: 16)
                }
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Objectifs, LUMEN FRAME, modes, déclencheur

private struct FrameControlBar: View {
    @EnvironmentObject var camera: CameraManager

    private let activeModes: [LumenFrameMode] = [.auto, .manual, .track]

    var body: some View {
        let state = camera.frameState
        HStack(spacing: 6) {
            HStack(spacing: 4) {
                ForEach(activeModes) { m in
                    let selected = state.mode == m
                    Button { camera.setLumenFrameMode(m) } label: {
                        HStack(spacing: 3) {
                            if m == .track && state.mode == .track && state.status.isActivelyTracking {
                                Circle()
                                    .fill(selected ? Color.black : Color.green)
                                    .frame(width: 5, height: 5)
                            }
                            Text(m.rawValue)
                                .font(Theme.font(10, .bold))
                                .tracking(0.5)
                        }
                        .foregroundStyle(selected ? Color.black : Theme.textPrimary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(selected ? Theme.accent : Color.clear))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background(Capsule().fill(Theme.surface))

            Spacer(minLength: 4)

            if state.isLocked {
                Button { camera.resetLumenFrameZoom() } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Color.black)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(Theme.accent))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Réinitialiser le zoom LUMEN FRAME")
            }

            Button { camera.toggleLumenFrameLock() } label: {
                HStack(spacing: 4) {
                    Image(systemName: state.isLocked ? "lock.fill" : "lock.open")
                        .font(.system(size: 10, weight: .semibold))
                    Text(state.isLocked ? "UNLOCK" : "LOCK")
                        .font(Theme.font(10, .bold))
                        .tracking(0.6)
                }
                .foregroundStyle(state.isLocked ? Color.black : Theme.accent)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Capsule().fill(state.isLocked ? Theme.accent : Theme.surface))
                .overlay(Capsule().stroke(Theme.accent.opacity(state.isLocked ? 0 : 0.7), lineWidth: 0.9))
            }
            .buttonStyle(.plain)

            Button { camera.disableLumenFrame() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(Theme.surface))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Désactiver LUMEN FRAME")
        }
        .padding(.horizontal, 14)
        .frame(height: 38)
    }
}

private struct LensRow: View {
    @EnvironmentObject var camera: CameraManager

    var body: some View {
        let activeID = camera.lenses.min(by: { abs(camera.displayZoom(for: $0) - camera.zoomDisplay) < abs(camera.displayZoom(for: $1) - camera.zoomDisplay) })?.id
        let frameActive = camera.frameState.mode.isActive
        HStack(spacing: 10) {
            ForEach(camera.lenses) { lens in
                let active = lens.id == activeID
                Button { camera.selectLens(lens) } label: {
                    Text(active ? CameraManager.formatZoom(camera.zoomDisplay) + "×" : lens.label)
                        .font(Theme.font(active ? 13 : 12, .semibold))
                        .foregroundStyle(active ? Theme.accent : Theme.textPrimary)
                        .frame(width: 38, height: 38)
                        .background(Circle().fill(Color.black.opacity(0.55)))
                        .overlay(Circle().stroke(active ? Theme.accent.opacity(0.6) : Color.clear, lineWidth: 0.8))
                }
                .buttonStyle(.plain)
            }

            Button { camera.toggleLumenFrame() } label: {
                HStack(spacing: 4) {
                    Image(systemName: "viewfinder")
                        .font(.system(size: 11, weight: .semibold))
                    Text("FRAME")
                        .font(Theme.font(10, .bold))
                        .tracking(0.6)
                }
                .foregroundStyle(frameActive ? Color.black : Theme.textPrimary)
                .padding(.horizontal, 10)
                .frame(height: 34)
                .background(Capsule().fill(frameActive ? Theme.accent : Theme.surfaceHigh.opacity(0.8)))
                .overlay(Capsule().stroke(frameActive ? Theme.accent : Color.white.opacity(0.18), lineWidth: 0.8))
            }
            .buttonStyle(.plain)
        }
        .frame(height: 50)
        .animation(.easeInOut(duration: 0.2), value: camera.zoomDisplay)
        .animation(.easeInOut(duration: 0.2), value: frameActive)
    }
}

private struct ModePicker: View {
    @EnvironmentObject var camera: CameraManager

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 22) {
                ForEach(CameraMode.allCases) { mode in
                    let selected = camera.mode == mode
                    let available = camera.capabilities.availability(for: mode).isAvailable
                    Button { camera.setMode(mode) } label: {
                        Text(mode.rawValue)
                            .font(Theme.font(12, selected ? .bold : .medium))
                            .tracking(1.2)
                            .foregroundStyle(selected ? Theme.accent : Theme.textPrimary)
                            .opacity(available ? 1 : 0.35)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 24)
            .frame(maxWidth: .infinity)
        }
        .frame(height: 34)
    }
}

private struct ShutterRow: View {
    @EnvironmentObject var camera: CameraManager
    @EnvironmentObject var library: PhotoLibraryManager
    @Binding var showGallery: Bool

    var body: some View {
        HStack {
            Button { Haptics.tap(); showGallery = true } label: {
                Group {
                    if let img = library.lastThumbnail {
                        Image(uiImage: img).resizable().scaledToFill()
                    } else {
                        Image(systemName: "photo").font(.system(size: 18, weight: .light)).foregroundStyle(Theme.textSecondary)
                    }
                }
                .frame(width: 50, height: 50)
                .background(Theme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.25), lineWidth: 0.6))
            }
            .buttonStyle(.plain)
            .frame(width: 80)

            Spacer()
            ShutterButton()
            Spacer()

            IconButton(systemName: "arrow.triangle.2.circlepath.camera",
                       disabled: camera.isRecording || camera.isCapturing, size: 22) { camera.flipCamera() }
                .frame(width: 80)
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 10)
    }
}

private struct ShutterButton: View {
    @EnvironmentObject var camera: CameraManager

    var body: some View {
        Button { camera.shutterPressed() } label: {
            ZStack {
                Circle().stroke(Color.white, lineWidth: 3).frame(width: 74, height: 74)
                if camera.mode.isVideo {
                    RoundedRectangle(cornerRadius: camera.isRecording ? 6 : 30)
                        .fill(Theme.danger)
                        .frame(width: camera.isRecording ? 30 : 60, height: camera.isRecording ? 30 : 60)
                } else if camera.countdown != nil {
                    Image(systemName: "xmark").font(.system(size: 24, weight: .light)).foregroundStyle(.white)
                } else {
                    Circle().fill(Color.white).frame(width: camera.isCapturing ? 52 : 60, height: camera.isCapturing ? 52 : 60)
                }
            }
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: camera.isRecording)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: camera.isCapturing)
        }
        .buttonStyle(.plain)
        .disabled(camera.isCapturing && camera.countdown == nil)
    }
}
