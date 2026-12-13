import AVFoundation
import SwiftUI

/// Écran principal : viseur, cadrage guidé, déclencheur. Interface sobre, noir profond, accent jaune.
struct CameraScreen: View {
    @EnvironmentObject var camera: CameraManager
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var library: PhotoLibraryManager
    @Binding var showGallery: Bool
    @Binding var showSettings: Bool
    @State private var showPro = false

    var body: some View {
        VStack(spacing: 0) {
            TopBar(showPro: $showPro, showGallery: $showGallery, showSettings: $showSettings)

            GeometryReader { geo in
                let ratio = camera.aspect.portraitRatio
                let maxW = geo.size.width - 28
                let w = min(maxW, geo.size.height * ratio)
                let h = w / ratio
                Viewfinder(size: CGSize(width: w, height: h))
                    .frame(width: w, height: h)
                    .position(x: geo.size.width / 2, y: geo.size.height / 2)
                    .animation(.easeInOut(duration: 0.25), value: camera.aspect)
            }

            if showPro {
                ProPanel()
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            } else {
                HintLine(framing: camera.framing, live: camera.live)
                QuickRow()
            }
            ShutterRow(showGallery: $showGallery, framing: camera.framing)
        }
        .background(Theme.background.ignoresSafeArea())
        .animation(.easeInOut(duration: 0.22), value: showPro)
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
    @EnvironmentObject var settings: AppSettings
    @Binding var showPro: Bool
    @Binding var showGallery: Bool
    @Binding var showSettings: Bool

    var body: some View {
        HStack(spacing: 4) {
            // Format
            Menu {
                ForEach(CaptureAspect.allCases) { a in
                    Button { camera.setAspect(a) } label: {
                        if camera.aspect == a { Label(a.rawValue, systemImage: "checkmark") } else { Text(a.rawValue) }
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "iphone").font(.system(size: 13, weight: .light))
                    Text(camera.aspect.rawValue).font(Theme.font(13, .medium))
                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
                }
                .foregroundStyle(Theme.textPrimary)
                .padding(.horizontal, 10).frame(height: 40)
            }
            .disabled(camera.mode.isVideo)

            Spacer()

            // Flash / torche
            if camera.mode.isVideo {
                IconButton(systemName: camera.torchOn ? "flashlight.on.fill" : "flashlight.off.fill", active: camera.torchOn,
                           disabled: !camera.capabilities.hasTorch, size: 16) { camera.toggleTorch() }
            } else {
                IconButton(systemName: camera.flash.icon, active: camera.flash != .off,
                           disabled: !camera.capabilities.hasFlash, size: 16) { camera.cycleFlash() }
            }

            // Mode
            Menu {
                ForEach(CameraMode.allCases) { m in
                    let available = camera.capabilities.availability(for: m).isAvailable
                    Button { camera.setMode(m) } label: {
                        Label(m.rawValue.capitalized + (available ? "" : " (indisponible)"), systemImage: icon(for: m))
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: icon(for: camera.mode)).font(.system(size: 16, weight: .light))
                    if camera.mode != .photo { Text(camera.mode.rawValue).font(Theme.font(10, .bold)).tracking(0.8) }
                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
                }
                .foregroundStyle(camera.mode == .photo ? Theme.textPrimary : Theme.accent)
                .padding(.horizontal, 8).frame(height: 40)
            }

            // Plus
            Menu {
                Toggle("Grille", isOn: $settings.showGrid)
                Toggle("Niveau", isOn: $settings.showLevel)
                Toggle("Histogramme", isOn: $settings.showHistogram)
                Toggle("Zones surexposées", isOn: $settings.showZebra)
                Toggle("Focus peaking", isOn: $settings.showPeaking)
                Toggle("Assistant IA", isOn: $settings.aiAssistantEnabled)
                Divider()
                Button { withAnimation { showPro.toggle() } } label: { Label("Réglages PRO", systemImage: "slider.horizontal.3") }
                Button { camera.toggleAEAFLock() } label: {
                    Label(camera.aeafLocked ? "Déverrouiller AE/AF" : "Verrouiller AE/AF", systemImage: camera.aeafLocked ? "lock.open" : "lock")
                }
                Button { showGallery = true } label: { Label("Galerie", systemImage: "photo.on.rectangle") }
                Button { showSettings = true } label: { Label("Réglages", systemImage: "gearshape") }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(camera.aeafLocked ? Theme.accent : Theme.textPrimary)
                    .frame(width: 40, height: 40)
            }
        }
        .padding(.horizontal, 6)
        .frame(height: 46)
    }

    private func icon(for mode: CameraMode) -> String {
        switch mode {
        case .photo: return "camera.aperture"
        case .portrait: return "person.crop.circle"
        case .night: return "moon.stars"
        case .pro: return "slider.horizontal.3"
        case .macro: return "camera.macro"
        case .video: return "video"
        }
    }
}

// MARK: - Viseur

private struct Viewfinder: View {
    let size: CGSize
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
            FramingOverlay(framing: camera.framing)
            FocusSquare()

            ZoomPills()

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
                        Text(String(format: "%02d:%02d", camera.recordingSeconds / 60, camera.recordingSeconds % 60))
                            .font(Theme.font(14, .medium)).monospacedDigit()
                    }
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(.black.opacity(0.5), in: Capsule())
                    .padding(.top, 10)
                    Spacer()
                }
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
            DragGesture(minimumDistance: 14)
                .onChanged { camera.framingDrag(start: $0.startLocation, current: $0.location, size: size, ended: false) }
                .onEnded { camera.framingDrag(start: $0.startLocation, current: $0.location, size: size, ended: true) }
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

// MARK: - Zoom

private struct ZoomPills: View {
    @EnvironmentObject var camera: CameraManager

    var body: some View {
        let activeID = camera.lenses.min(by: {
            abs(camera.displayZoom(for: $0) - camera.zoomDisplay) < abs(camera.displayZoom(for: $1) - camera.zoomDisplay)
        })?.id
        VStack {
            Spacer()
            HStack(spacing: 6) {
                ForEach(camera.lenses) { lens in
                    let active = lens.id == activeID
                    Button { camera.selectLens(lens) } label: {
                        Text(active ? CameraManager.formatZoom(camera.zoomDisplay) + "×" : lens.label + "×")
                            .font(Theme.font(11, .semibold))
                            .minimumScaleFactor(0.7)
                            .foregroundStyle(active ? Theme.accent : Theme.textPrimary)
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(Color.black.opacity(0.5)))
                    }
                    .buttonStyle(.plain)
                }
                Button { camera.flipCamera() } label: {
                    Image(systemName: "camera.rotate").font(.system(size: 12, weight: .regular))
                        .foregroundStyle(Theme.textPrimary)
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(Color.black.opacity(0.5)))
                }
                .buttonStyle(.plain)
                .disabled(camera.isRecording || camera.isCapturing)
            }
            .padding(.bottom, 10)
        }
        .animation(.easeInOut(duration: 0.15), value: camera.zoomDisplay)
    }
}

// MARK: - Surcouches du viseur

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
            .stroke(Color.white.opacity(0.28), lineWidth: 0.5)
        }
        .allowsHitTesting(false)
    }
}

/// Cadre jaune dessiné ou trouvé par le scan, puis croix verte de guidage.
private struct FramingOverlay: View {
    @ObservedObject var framing: FramingGuide

    var body: some View {
        GeometryReader { geo in
            if let t = framing.target {
                let rect = CGRect(x: t.minX * geo.size.width, y: t.minY * geo.size.height,
                                  width: t.width * geo.size.width, height: t.height * geo.size.height)
                let color = framing.aligned ? Theme.ok : Theme.accent
                ZStack {
                    if framing.phase == .sizing || t.width < 0.85 {
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(color, lineWidth: 2)
                            .frame(width: rect.width, height: rect.height)
                            .position(x: rect.midX, y: rect.midY)
                        if framing.phase == .sizing {
                            Circle().fill(color).frame(width: 12, height: 12)
                                .overlay(Circle().stroke(Color.black.opacity(0.5), lineWidth: 1))
                                .position(x: rect.maxX, y: rect.maxY)
                        }
                    }
                    if framing.phase == .locked {
                        Path { p in
                            p.move(to: CGPoint(x: rect.midX - 8, y: rect.midY)); p.addLine(to: CGPoint(x: rect.midX + 8, y: rect.midY))
                            p.move(to: CGPoint(x: rect.midX, y: rect.midY - 8)); p.addLine(to: CGPoint(x: rect.midX, y: rect.midY + 8))
                        }
                        .stroke(Theme.ok, lineWidth: 1.6)
                    }
                }
                .animation(.easeOut(duration: 0.12), value: framing.target)
            }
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
            }
            .padding(8)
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

// MARK: - Sous le viseur

/// Ligne d'aide : guidage du cadre en jaune, conseil de l'assistant, ou invitation à scanner.
private struct HintLine: View {
    @ObservedObject var framing: FramingGuide
    @ObservedObject var live: LiveAnalysis
    @EnvironmentObject var settings: AppSettings

    var body: some View {
        let (text, color) = content()
        Text(text)
            .font(Theme.font(12, .medium))
            .foregroundStyle(color)
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .frame(maxWidth: .infinity, minHeight: 32)
            .padding(.horizontal, 24)
            .animation(.easeInOut(duration: 0.2), value: text)
    }

    private func content() -> (String, Color) {
        if let hint = framing.hint {
            return (hint, framing.aligned ? Theme.ok : Theme.accent)
        }
        if settings.aiAssistantEnabled, let tip = live.refinedTip ?? live.displayedTip {
            return (tip, Theme.textPrimary.opacity(0.85))
        }
        return ("Touche ✦ pour scanner une scène", Theme.textSecondary)
    }
}

private struct QuickRow: View {
    @EnvironmentObject var camera: CameraManager

    var body: some View {
        HStack(spacing: 26) {
            Button { camera.cycleTimer() } label: {
                HStack(spacing: 3) {
                    Image(systemName: "timer").font(.system(size: 17, weight: .light))
                    if camera.timerSeconds > 0 { Text("\(camera.timerSeconds)s").font(Theme.font(11, .semibold)) }
                }
                .foregroundStyle(camera.timerSeconds > 0 ? Theme.accent : Theme.textPrimary)
            }
            .buttonStyle(.plain)
            .disabled(camera.mode.isVideo)
            .opacity(camera.mode.isVideo ? 0.3 : 1)

            Button { camera.setMode(camera.mode == .portrait ? .photo : .portrait) } label: {
                Image(systemName: camera.mode == .portrait ? "figure.stand" : "figure.stand")
                    .font(.system(size: 17, weight: .light))
                    .foregroundStyle(camera.mode == .portrait ? Theme.accent : Theme.textPrimary)
            }
            .buttonStyle(.plain)
        }
        .frame(height: 30)
    }
}

private struct ShutterRow: View {
    @EnvironmentObject var camera: CameraManager
    @EnvironmentObject var library: PhotoLibraryManager
    @Binding var showGallery: Bool
    @ObservedObject var framing: FramingGuide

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
                .frame(width: 46, height: 46)
                .background(Theme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .frame(width: 80)

            Spacer()
            ShutterButton(aligned: framing.aligned)
            Spacer()

            // ✦ scanner  →  ✕ annuler  →  ↻ recommencer
            Button { camera.scanScene() } label: {
                ZStack {
                    Circle().fill(Theme.buttonFill).frame(width: 46, height: 46)
                    if framing.scanning {
                        ProgressView().tint(Theme.accent)
                    } else {
                        switch framing.phase {
                        case .idle: Image(systemName: "sparkles").font(.system(size: 18, weight: .regular)).foregroundStyle(Theme.accent)
                        case .sizing: Image(systemName: "xmark").font(.system(size: 17, weight: .regular)).foregroundStyle(.white)
                        case .locked: Image(systemName: "arrow.counterclockwise").font(.system(size: 17, weight: .regular)).foregroundStyle(Theme.accent)
                        }
                    }
                }
            }
            .buttonStyle(.plain)
            .disabled(framing.scanning || camera.isRecording)
            .frame(width: 80)
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 10)
    }
}

private struct ShutterButton: View {
    @EnvironmentObject var camera: CameraManager
    let aligned: Bool

    var body: some View {
        Button { camera.shutterPressed() } label: {
            ZStack {
                Circle().stroke(aligned ? Theme.ok : Color.white, lineWidth: 3).frame(width: 74, height: 74)
                    .shadow(color: aligned ? Theme.ok.opacity(0.8) : .clear, radius: 8)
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
            .animation(.easeInOut(duration: 0.2), value: aligned)
        }
        .buttonStyle(.plain)
        .disabled(camera.isCapturing && camera.countdown == nil)
    }
}
