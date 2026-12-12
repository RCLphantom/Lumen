import CoreImage
import Photos
import SwiftUI

/// État d'une session de retouche. L'original n'est jamais modifié : les réglages sont ré-appliqués à chaque rendu.
final class EditSession: ObservableObject {
    @Published var settings = EditSettings() { didSet { scheduleRender() } }
    @Published var showOriginal = false { didSet { scheduleRender() } }
    @Published var preview: UIImage?
    @Published var isLoading = true
    @Published var failed = false

    private var original: CIImage?
    private var proxy: CIImage?
    private var properties: [String: Any] = [:]
    private var sourceIsHEIF = false
    private let renderQueue = DispatchQueue(label: "lumen.render", qos: .userInteractive)
    private var token = 0

    func load(asset: PHAsset, library: PhotoLibraryManager) async {
        guard let data = await library.originalData(for: asset),
              let decoded = ImageCodec.decode(data.data) else {
            await MainActor.run { failed = true; isLoading = false }
            return
        }
        original = decoded.image
        proxy = ImageEditor.proxy(of: decoded.image)
        properties = decoded.properties
        sourceIsHEIF = (data.uti ?? "").contains("heic") || (data.uti ?? "").contains("heif")
        let saved = EditStore.load(for: asset.localIdentifier)
        await MainActor.run {
            isLoading = false
            if let saved { settings = saved } else { scheduleRender() }
        }
    }

    private func scheduleRender() {
        guard let proxy else { return }
        token += 1
        let current = token
        let s = showOriginal ? EditSettings() : settings
        renderQueue.async { [weak self] in
            let image = ImageEditor.render(proxy, settings: s)
            let ui = ImageEditor.uiImage(from: image)
            DispatchQueue.main.async {
                guard let self, current == self.token else { return }
                self.preview = ui
            }
        }
    }

    /// Rend l'image pleine résolution et l'enregistre comme NOUVELLE photo (l'original reste intact).
    func export(heif: Bool, library: PhotoLibraryManager, sourceID: String) async throws {
        guard let original else { throw LumenError.noData }
        let s = settings
        let props = properties
        let encoded = try await Task.detached(priority: .userInitiated) { () -> (data: Data, isHEIF: Bool) in
            let image = ImageEditor.render(original, settings: s)
            return try ImageCodec.encode(image, heif: heif, quality: 0.97, properties: props)
        }.value
        let newID = try await library.save(photoData: encoded.data, isHEIF: encoded.isHEIF, addToLumenAlbum: true)
        if !newID.isEmpty { EditStore.save(s, for: newID) }
        EditStore.save(s, for: sourceID)
    }
}

struct EditorView: View {
    let asset: PHAsset
    @EnvironmentObject var library: PhotoLibraryManager
    @Environment(\.dismiss) private var dismiss
    @StateObject private var session = EditSession()

    enum Tool: String, CaseIterable, Identifiable {
        case filters = "Filtres", light = "Lumière", color = "Couleur", detail = "Détails", crop = "Recadrer"
        var id: String { rawValue }
    }

    @State private var tool: Tool = .filters
    @State private var saving = false
    @State private var errorText: String?
    @State private var dragStart: CGPoint?

    var body: some View {
        VStack(spacing: 0) {
            header
            ZStack {
                if session.isLoading {
                    ProgressView()
                } else if session.failed {
                    Text("Impossible de charger cette photo.").foregroundStyle(Theme.textSecondary)
                } else if let img = session.preview {
                    GeometryReader { geo in
                        Image(uiImage: img).resizable().scaledToFit()
                            .frame(width: geo.size.width, height: geo.size.height)
                            .gesture(cropDrag(in: geo.size))
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: "eye")
                    .font(.system(size: 18, weight: .light))
                    .frame(width: 44, height: 44)
                    .background(.black.opacity(0.55), in: Circle())
                    .padding(10)
                    .onLongPressGesture(minimumDuration: 0, maximumDistance: 60, pressing: { session.showOriginal = $0 }, perform: {})
                    .accessibilityLabel("Maintenir pour comparer avec l'original")
            }
            .overlay(alignment: .topLeading) {
                if session.showOriginal {
                    Text("ORIGINAL").font(Theme.font(10, .bold)).padding(6).background(.black.opacity(0.6), in: Capsule()).padding(10)
                }
            }

            toolTabs
            controls
                .frame(height: 190)
                .background(Theme.surface)
        }
        .background(Theme.background.ignoresSafeArea())
        .task { await session.load(asset: asset, library: library) }
        .alert("Erreur", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(errorText ?? "") }
    }

    // MARK: En-tête

    private var header: some View {
        HStack {
            Button("Annuler") { dismiss() }.tint(Theme.textPrimary)
            Spacer()
            Text("Studio").font(Theme.font(15, .semibold))
            Spacer()
            Menu {
                Button("Enregistrer en JPEG") { save(heif: false) }
                Button("Enregistrer en HEIF") { save(heif: true) }
            } label: {
                if saving { ProgressView() } else { Text("Enregistrer").font(Theme.font(15, .semibold)).foregroundStyle(Theme.accent) }
            }
            .disabled(saving || session.isLoading || session.failed)
        }
        .padding(.horizontal, 16)
        .frame(height: 44)
    }

    private func save(heif: Bool) {
        saving = true
        Task {
            do {
                try await session.export(heif: heif, library: library, sourceID: asset.localIdentifier)
                Haptics.success()
                saving = false
                dismiss()
            } catch {
                saving = false
                errorText = error.localizedDescription
            }
        }
    }

    // MARK: Outils

    private var toolTabs: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 22) {
                ForEach(Tool.allCases) { t in
                    Button { Haptics.select(); tool = t } label: {
                        Text(t.rawValue.uppercased()).font(Theme.font(11, .bold)).tracking(1)
                            .foregroundStyle(tool == t ? Theme.accent : Theme.textSecondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity)
        }
        .frame(height: 38)
        .background(Theme.surface)
    }

    @ViewBuilder
    private var controls: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 10) {
                switch tool {
                case .filters: filterControls
                case .light:
                    slider("Exposition", \.exposure, -2...2) { String(format: "%+.1f EV", $0) }
                    slider("Contraste", \.contrast, -1...1)
                    slider("Luminosité", \.brightness, -1...1)
                    slider("Hautes lumières", \.highlights, -1...0)
                    slider("Ombres", \.shadows, -1...1)
                case .color:
                    slider("Saturation", \.saturation, -1...1)
                    slider("Vibrance", \.vibrance, -1...1)
                    slider("Température", \.temperature, -1...1)
                    slider("Teinte", \.tint, -1...1)
                case .detail:
                    slider("Netteté", \.sharpness, 0...1)
                    slider("Clarté", \.clarity, 0...1)
                    slider("Grain argentique", \.grain, 0...1)
                    slider("Vignettage", \.vignette, 0...1)
                case .crop: cropControls
                }
                Button("Tout réinitialiser") { Haptics.tap(); session.settings = EditSettings() }
                    .font(Theme.font(12)).tint(Theme.textSecondary)
                    .disabled(session.settings.isIdentity)
            }
            .padding(.horizontal, 20).padding(.vertical, 10)
        }
    }

    private func slider(_ title: String, _ keyPath: WritableKeyPath<EditSettings, Double>, _ range: ClosedRange<Double>,
                        format: @escaping (Double) -> String = { String(format: "%+.2f", $0) }) -> some View {
        LumenSlider(title: title,
                    value: Binding(get: { session.settings[keyPath: keyPath] }, set: { session.settings[keyPath: keyPath] = $0 }),
                    range: range, format: format)
    }

    private var filterControls: some View {
        VStack(spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    chip("Aucun", selected: session.settings.filterID == nil) { session.settings.filterID = nil }
                    ForEach(FilterEngine.looks) { look in
                        chip(look.name, selected: session.settings.filterID == look.id) {
                            session.settings.filterID = look.id
                        }
                    }
                }
            }
            LumenSlider(title: "Intensité du rendu",
                        value: Binding(get: { session.settings.filterIntensity }, set: { session.settings.filterIntensity = $0 }),
                        range: 0...1, format: { String(format: "%.0f%%", $0 * 100) },
                        disabled: session.settings.filterID == nil)
        }
    }

    private var cropControls: some View {
        VStack(spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(CropAspect.allCases) { a in
                        chip(a.rawValue, selected: session.settings.cropAspect == a) {
                            session.settings.cropAspect = a
                            session.settings.cropOffsetX = 0
                            session.settings.cropOffsetY = 0
                        }
                    }
                    Button { Haptics.tap(); session.settings.rotationQuarterTurns += 1 } label: {
                        Image(systemName: "rotate.right").font(.system(size: 16, weight: .light))
                            .padding(.horizontal, 12).padding(.vertical, 5)
                            .background(Capsule().fill(Theme.surfaceHigh))
                    }
                    .buttonStyle(.plain)
                }
            }
            slider("Redressement", \.straightenDegrees, -45...45) { String(format: "%+.1f°", $0) }
            slider("Zoom du cadre", \.cropZoom, 1...4) { String(format: "×%.1f", $0) }
            Text("Fais glisser l'image pour déplacer le cadre.").font(Theme.font(11)).foregroundStyle(Theme.textSecondary)
        }
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button { Haptics.select(); action() } label: {
            Text(title).font(Theme.font(12, .medium))
                .padding(.horizontal, 12).padding(.vertical, 6)
                .foregroundStyle(selected ? Color.black : Theme.textPrimary)
                .background(Capsule().fill(selected ? Theme.accent : Theme.surfaceHigh))
        }
        .buttonStyle(.plain)
    }

    /// Glisser sur l'image déplace le cadre de recadrage (outil « Recadrer »).
    private func cropDrag(in size: CGSize) -> some Gesture {
        DragGesture()
            .onChanged { value in
                guard tool == .crop, size.width > 0, size.height > 0 else { return }
                if dragStart == nil {
                    dragStart = CGPoint(x: session.settings.cropOffsetX, y: session.settings.cropOffsetY)
                }
                let start = dragStart ?? .zero
                session.settings.cropOffsetX = max(-1, min(1, Double(start.x) - Double(value.translation.width / size.width) * 2))
                session.settings.cropOffsetY = max(-1, min(1, Double(start.y) + Double(value.translation.height / size.height) * 2))
            }
            .onEnded { _ in dragStart = nil }
    }
}
