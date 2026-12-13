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
    @Published var lookThumbnails: [String: UIImage] = [:]
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false

    private(set) var originalData: Data?
    private(set) var sourceIsHEIF = false
    private var original: CIImage?
    private var proxy: CIImage?
    private(set) var properties: [String: Any] = [:]
    private let renderQueue = DispatchQueue(label: "lumen.render", qos: .userInteractive)
    private var token = 0
    private var committed = EditSettings()
    private var undoStack: [EditSettings] = []
    private var redoStack: [EditSettings] = []

    var hasEdits: Bool { !settings.isIdentity }

    // MARK: Chargement

    func load(asset: PHAsset, library: PhotoLibraryManager) async {
        guard let data = await library.originalData(for: asset) else { await fail(); return }
        let uti = data.uti ?? ""
        await setup(data: data.data, isHEIF: uti.contains("heic") || uti.contains("heif"),
                    initial: EditStore.load(for: asset.localIdentifier))
    }

    func load(captured: PendingPhoto, frame: FrameStyle) async {
        var initial = EditSettings()
        initial.frame = frame
        await setup(data: captured.data, isHEIF: captured.isHEIF, initial: initial)
    }

    private func fail() async {
        await MainActor.run { failed = true; isLoading = false }
    }

    private func setup(data: Data, isHEIF: Bool, initial: EditSettings?) async {
        guard let decoded = ImageCodec.decode(data) else { await fail(); return }
        original = decoded.image
        proxy = ImageEditor.proxy(of: decoded.image)
        properties = decoded.properties
        originalData = data
        sourceIsHEIF = isHEIF

        let thumbBase = ImageEditor.proxy(of: decoded.image, maxDimension: 240)
        var thumbs: [String: UIImage] = [:]
        var none = EditSettings()
        none.filterID = nil
        if let img = ImageEditor.uiImage(from: ImageEditor.render(thumbBase, settings: none)) { thumbs["none"] = img }
        for look in FilterEngine.looks {
            var s = EditSettings()
            s.filterID = look.id
            if let img = ImageEditor.uiImage(from: ImageEditor.render(thumbBase, settings: s)) { thumbs[look.id] = img }
        }
        await MainActor.run {
            lookThumbnails = thumbs
            isLoading = false
            committed = initial ?? EditSettings()
            settings = committed
            scheduleRender()
        }
    }

    // MARK: Rendu

    private func scheduleRender() {
        guard let proxy else { return }
        token += 1
        let current = token
        let s = showOriginal ? EditSettings() : settings
        let props = properties
        renderQueue.async { [weak self] in
            let image = ImageEditor.renderFinal(proxy, settings: s, properties: props)
            let ui = ImageEditor.uiImage(from: image)
            DispatchQueue.main.async {
                guard let self, current == self.token else { return }
                self.preview = ui
            }
        }
    }

    // MARK: Historique

    func apply(_ change: (inout EditSettings) -> Void) {
        var s = settings
        change(&s)
        settings = s
        commit()
    }

    func commit() {
        guard settings != committed else { return }
        undoStack.append(committed)
        redoStack.removeAll()
        committed = settings
        refreshFlags()
    }

    func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(committed)
        committed = previous
        settings = previous
        refreshFlags()
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(committed)
        committed = next
        settings = next
        refreshFlags()
    }

    private func refreshFlags() {
        canUndo = !undoStack.isEmpty
        canRedo = !redoStack.isEmpty
    }

    // MARK: Export

    func exportData(heif: Bool) async throws -> (data: Data, isHEIF: Bool) {
        guard let original else { throw LumenError.noData }
        let s = settings
        let props = properties
        return try await Task.detached(priority: .userInitiated) {
            let image = ImageEditor.renderFinal(original, settings: s, properties: props)
            return try ImageCodec.encode(image, heif: heif, quality: 0.97, properties: props)
        }.value
    }
}

enum EditorSource {
    case asset(PHAsset)
    case captured(PendingPhoto)
}

/// Éditeur : Looks, Réglages, Effets, Bordures. Sert à la revue après la prise de vue et à la retouche depuis la galerie.
struct EditorView: View {
    let source: EditorSource
    @EnvironmentObject var library: PhotoLibraryManager
    @EnvironmentObject var appSettings: AppSettings
    @Environment(\.dismiss) private var dismiss
    @StateObject private var session = EditSession()

    enum Tab: String, CaseIterable, Identifiable {
        case looks = "Looks", adjust = "Réglages", effects = "Effets", frames = "Bordures"
        var id: String { rawValue }
    }

    @State private var tab: Tab = .looks
    @State private var saving = false
    @State private var errorText: String?
    @State private var dragStart: CGPoint?

    private var isReview: Bool { if case .captured = source { return true } else { return false } }

    var body: some View {
        VStack(spacing: 0) {
            preview
            tabBar
            controls.frame(height: 176)
            bottomBar
        }
        .background(Theme.background.ignoresSafeArea())
        .task {
            switch source {
            case .asset(let asset): await session.load(asset: asset, library: library)
            case .captured(let photo): await session.load(captured: photo, frame: appSettings.lastFrame)
            }
        }
        .alert("Erreur", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(errorText ?? "") }
    }

    // MARK: Aperçu

    private var preview: some View {
        ZStack {
            if session.isLoading {
                ProgressView()
            } else if session.failed {
                Text("Impossible de charger cette photo.").foregroundStyle(Theme.textSecondary)
            } else if let img = session.preview {
                GeometryReader { geo in
                    Image(uiImage: img).resizable().scaledToFit()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .shadow(color: .black.opacity(0.4), radius: 8)
                        .gesture(panGesture(in: geo.size))
                }
                .padding(.horizontal, 14).padding(.top, 10)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottomTrailing) {
            Image(systemName: "eye")
                .font(.system(size: 17, weight: .light))
                .frame(width: 42, height: 42)
                .background(.black.opacity(0.55), in: Circle())
                .padding(10)
                .onLongPressGesture(minimumDuration: 0, maximumDistance: 60, pressing: { session.showOriginal = $0 }, perform: {})
        }
        .overlay(alignment: .topLeading) {
            if session.showOriginal {
                Text("ORIGINAL").font(Theme.font(10, .bold)).padding(6)
                    .background(.black.opacity(0.6), in: Capsule()).padding(14)
            }
        }
    }

    /// Glisser l'image déplace le cadre quand un recadrage ou un zoom est actif.
    private func panGesture(in size: CGSize) -> some Gesture {
        DragGesture()
            .onChanged { value in
                let s = session.settings
                guard s.cropZoom > 1 || s.cropAspect != .original, size.width > 0, size.height > 0 else { return }
                if dragStart == nil { dragStart = CGPoint(x: s.cropOffsetX, y: s.cropOffsetY) }
                let start = dragStart ?? .zero
                session.settings.cropOffsetX = max(-1, min(1, Double(start.x) - Double(value.translation.width / size.width) * 2))
                session.settings.cropOffsetY = max(-1, min(1, Double(start.y) + Double(value.translation.height / size.height) * 2))
            }
            .onEnded { _ in dragStart = nil; session.commit() }
    }

    // MARK: Onglets

    private var tabBar: some View {
        HStack(spacing: 6) {
            ForEach(Tab.allCases) { t in
                Button { Haptics.select(); tab = t } label: {
                    HStack(alignment: .top, spacing: 2) {
                        Text(t.rawValue).font(Theme.font(13, .medium))
                        if modified(t) { Circle().fill(Theme.accent).frame(width: 4, height: 4).offset(y: 2) }
                    }
                    .foregroundStyle(tab == t ? Theme.textPrimary : Theme.textSecondary)
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(Capsule().fill(tab == t ? Theme.buttonFill : Color.clear))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 8)
    }

    private func modified(_ t: Tab) -> Bool {
        let s = session.settings
        switch t {
        case .looks: return false
        case .adjust:
            return [s.exposure, s.contrast, s.brightness, s.highlights, s.shadows, s.saturation, s.vibrance,
                    s.temperature, s.tint, s.sharpness, s.clarity, s.straightenDegrees].contains { $0 != 0 }
                || s.cropAspect != .original || s.cropZoom != 1 || s.rotationQuarterTurns != 0
        case .effects: return [s.grain, s.vignette, s.halo, s.fade].contains { $0 != 0 }
        case .frames: return s.frame != .none || s.dateStamp
        }
    }

    // MARK: Contenu

    @ViewBuilder
    private var controls: some View {
        switch tab {
        case .looks: looksTab
        case .adjust: adjustTab
        case .effects: effectsTab
        case .frames: framesTab
        }
    }

    private var looksTab: some View {
        VStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    lookItem(id: nil, name: "CLEAN")
                    ForEach(FilterEngine.looks) { look in lookItem(id: look.id, name: look.name.uppercased()) }
                }
                .padding(.horizontal, 16)
            }
            if session.settings.filterID != nil {
                LumenSlider(title: "Intensité",
                            value: Binding(get: { session.settings.filterIntensity }, set: { session.settings.filterIntensity = $0 }),
                            range: 0...1, format: { String(format: "%.0f%%", $0 * 100) },
                            onEditingChanged: { if !$0 { session.commit() } })
                    .padding(.horizontal, 20)
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 6)
    }

    private func lookItem(id: String?, name: String) -> some View {
        let selected = session.settings.filterID == id
        return Button { Haptics.select(); session.apply { $0.filterID = id } } label: {
            VStack(spacing: 5) {
                Group {
                    if let t = session.lookThumbnails[id ?? "none"] {
                        Image(uiImage: t).resizable().scaledToFill()
                    } else {
                        Color(white: 0.15)
                    }
                }
                .frame(width: 64, height: 80)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(selected ? Theme.accent : Color.clear, lineWidth: 2))
                Text(name).font(.system(size: 8, weight: .medium)).tracking(0.8)
                    .lineLimit(1).frame(width: 66)
                    .foregroundStyle(selected ? Theme.accent : Theme.textSecondary)
            }
        }
        .buttonStyle(.plain)
    }

    private var adjustTab: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 10) {
                section("Lumière")
                slider("Exposition", \.exposure, -2...2) { String(format: "%+.1f EV", $0) }
                slider("Contraste", \.contrast, -1...1)
                slider("Luminosité", \.brightness, -1...1)
                slider("Hautes lumières", \.highlights, -1...0)
                slider("Ombres", \.shadows, -1...1)
                section("Couleur")
                slider("Saturation", \.saturation, -1...1)
                slider("Vibrance", \.vibrance, -1...1)
                slider("Température", \.temperature, -1...1)
                slider("Teinte", \.tint, -1...1)
                section("Détails")
                slider("Netteté", \.sharpness, 0...1)
                slider("Clarté", \.clarity, 0...1)
                section("Cadrage")
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(CropAspect.allCases) { a in
                            chip(a.rawValue, selected: session.settings.cropAspect == a) {
                                session.apply { $0.cropAspect = a; $0.cropOffsetX = 0; $0.cropOffsetY = 0 }
                            }
                        }
                        Button { Haptics.tap(); session.apply { $0.rotationQuarterTurns += 1 } } label: {
                            Image(systemName: "rotate.right").font(.system(size: 16, weight: .light))
                                .padding(.horizontal, 12).padding(.vertical, 5)
                                .background(Capsule().fill(Theme.buttonFill))
                        }
                        .buttonStyle(.plain)
                    }
                }
                slider("Redressement", \.straightenDegrees, -45...45) { String(format: "%+.1f°", $0) }
                slider("Zoom du cadre", \.cropZoom, 1...4) { String(format: "×%.1f", $0) }
                Text("Fais glisser l'image pour déplacer le cadre.").font(Theme.font(11)).foregroundStyle(Theme.textSecondary)
            }
            .padding(.horizontal, 20).padding(.vertical, 8)
        }
    }

    private var effectsTab: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 10) {
                slider("Grain argentique", \.grain, 0...1)
                slider("Vignettage", \.vignette, 0...1)
                slider("Halo", \.halo, 0...1)
                slider("Délavé", \.fade, 0...1)
            }
            .padding(.horizontal, 20).padding(.vertical, 10)
        }
    }

    private var framesTab: some View {
        VStack(spacing: 12) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(FrameStyle.allCases) { f in
                        chip(f.rawValue, selected: session.settings.frame == f) {
                            session.apply { $0.frame = f }
                            appSettings.lastFrame = f
                        }
                    }
                }
                .padding(.horizontal, 16)
            }
            Toggle("Tampon dateur (jour de la prise de vue)", isOn: Binding(
                get: { session.settings.dateStamp },
                set: { v in session.apply { $0.dateStamp = v } }))
                .font(Theme.font(13)).tint(Theme.accent).padding(.horizontal, 20)
            Text("La bordure « Fiche » imprime l'appareil et les réglages de la prise de vue.")
                .font(Theme.font(11)).foregroundStyle(Theme.textSecondary).padding(.horizontal, 20)
            Spacer(minLength: 0)
        }
        .padding(.top, 10)
    }

    // MARK: Barre du bas

    private var bottomBar: some View {
        HStack(spacing: 14) {
            Button { Haptics.tap(); dismiss() } label: {
                Text(isReview ? "Supprimer" : "Annuler").font(Theme.font(14, .medium))
                    .padding(.horizontal, 22).padding(.vertical, 12)
                    .background(Capsule().fill(Theme.buttonFill))
            }
            .buttonStyle(.plain)

            Spacer()
            IconButton(systemName: "arrow.uturn.backward", disabled: !session.canUndo) { session.undo() }
            IconButton(systemName: "arrow.uturn.forward", disabled: !session.canRedo) { session.redo() }
            Spacer()

            Button { save() } label: {
                HStack(spacing: 6) {
                    if saving { ProgressView().tint(.black) } else { Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)) }
                    Text("Enregistrer").font(Theme.font(14, .semibold))
                }
                .foregroundStyle(.black)
                .padding(.horizontal, 22).padding(.vertical, 12)
                .background(Capsule().fill(Theme.accent))
            }
            .buttonStyle(.plain)
            .disabled(saving || session.isLoading || session.failed)
        }
        .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 10)
    }

    // MARK: Aides de construction

    private func section(_ title: String) -> some View {
        HStack {
            Text(title.uppercased()).font(Theme.font(10, .bold)).tracking(1).foregroundStyle(Theme.textSecondary)
            Spacer()
        }
        .padding(.top, 4)
    }

    private func slider(_ title: String, _ keyPath: WritableKeyPath<EditSettings, Double>, _ range: ClosedRange<Double>,
                        format: @escaping (Double) -> String = { String(format: "%+.2f", $0) }) -> some View {
        LumenSlider(title: title,
                    value: Binding(get: { session.settings[keyPath: keyPath] }, set: { session.settings[keyPath: keyPath] = $0 }),
                    range: range, format: format,
                    onEditingChanged: { if !$0 { session.commit() } })
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button { Haptics.select(); action() } label: {
            Text(title).font(Theme.font(12, .medium))
                .padding(.horizontal, 13).padding(.vertical, 7)
                .foregroundStyle(selected ? Color.black : Theme.textPrimary)
                .background(Capsule().fill(selected ? Theme.accent : Theme.buttonFill))
        }
        .buttonStyle(.plain)
    }

    // MARK: Enregistrement

    private func save() {
        saving = true
        Task {
            do {
                switch source {
                case .captured:
                    try await saveCaptured()
                case .asset(let asset):
                    let out = try await session.exportData(heif: session.sourceIsHEIF)
                    let id = try await library.save(photoData: out.data, isHEIF: out.isHEIF, addToLumenAlbum: appSettings.saveToLumenAlbum)
                    if !id.isEmpty { EditStore.save(session.settings, for: id) }
                    EditStore.save(session.settings, for: asset.localIdentifier)
                }
                Haptics.success()
                saving = false
                dismiss()
            } catch {
                saving = false
                errorText = error.localizedDescription
            }
        }
    }

    private func saveCaptured() async throws {
        let album = appSettings.saveToLumenAlbum
        guard session.hasEdits, let original = session.originalData else {
            if let data = session.originalData {
                try await library.save(photoData: data, isHEIF: session.sourceIsHEIF, addToLumenAlbum: album)
            }
            return
        }
        if appSettings.keepOriginal {
            try await library.save(photoData: original, isHEIF: session.sourceIsHEIF, addToLumenAlbum: album)
        }
        let out = try await session.exportData(heif: session.sourceIsHEIF)
        let id = try await library.save(photoData: out.data, isHEIF: out.isHEIF, addToLumenAlbum: album)
        if !id.isEmpty { EditStore.save(session.settings, for: id) }
    }
}
