import AVKit
import Photos
import SwiftUI

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

struct AssetBox: Identifiable {
    let asset: PHAsset
    var id: String { asset.localIdentifier }
}

struct ViewerContext: Identifiable {
    let id = UUID()
    let assets: [PHAsset]
    let index: Int
}

struct ShareItem: Identifiable {
    let id = UUID()
    let url: URL
}

// MARK: - Galerie

struct GalleryView: View {
    @EnvironmentObject var library: PhotoLibraryManager
    @Environment(\.dismiss) private var dismiss

    enum Segment: String, CaseIterable, Identifiable {
        case recent = "Récentes", favorites = "Favoris", albums = "Albums"
        var id: String { rawValue }
    }

    @State private var segment: Segment = .recent
    @State private var viewer: ViewerContext?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("", selection: $segment) {
                    ForEach(Segment.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16).padding(.vertical, 8)

                if !library.hasReadAccess {
                    AccessNeeded()
                } else {
                    switch segment {
                    case .recent: AssetGrid(assets: library.recent, viewer: $viewer, emptyText: "Aucune photo.")
                    case .favorites: AssetGrid(assets: library.favorites, viewer: $viewer, emptyText: "Aucun favori.")
                    case .albums: AlbumList()
                    }
                }
            }
            .background(Theme.background)
            .navigationTitle("Galerie")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Fermer") { dismiss() }.tint(Theme.accent) }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Toggle("Plus récentes d'abord", isOn: $library.newestFirst)
                    } label: {
                        Image(systemName: "arrow.up.arrow.down").tint(Theme.accent)
                    }
                }
            }
        }
        .fullScreenCover(item: $viewer) { ctx in
            PhotoViewer(assets: ctx.assets, index: ctx.index)
                .environmentObject(library)
        }
    }
}

private struct AccessNeeded: View {
    @EnvironmentObject var library: PhotoLibraryManager
    var body: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "photo.on.rectangle.angled").font(.system(size: 40, weight: .ultraLight)).foregroundStyle(Theme.accent)
            Text("Accès à la photothèque requis").font(Theme.font(17, .semibold))
            Button(library.authorization == .notDetermined ? "Autoriser" : "Ouvrir les Réglages") {
                if library.authorization == .notDetermined {
                    Task { await library.requestAuthorization() }
                } else if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            .buttonStyle(.borderedProminent).tint(Theme.accent).foregroundStyle(.black)
            Spacer()
        }
    }
}

private struct AssetGrid: View {
    let assets: [PHAsset]
    @Binding var viewer: ViewerContext?
    let emptyText: String
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 3)

    var body: some View {
        if assets.isEmpty {
            VStack { Spacer(); Text(emptyText).foregroundStyle(Theme.textSecondary); Spacer() }
        } else {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 2) {
                    ForEach(Array(assets.enumerated()), id: \.element.localIdentifier) { index, asset in
                        ThumbnailView(asset: asset)
                            .onTapGesture { Haptics.tap(); viewer = ViewerContext(assets: assets, index: index) }
                    }
                }
            }
        }
    }
}

private struct AlbumList: View {
    @EnvironmentObject var library: PhotoLibraryManager

    var body: some View {
        List(library.albums) { album in
            NavigationLink {
                AlbumDetail(album: album)
            } label: {
                HStack {
                    Text(album.title)
                    Spacer()
                    Text("\(album.count)").foregroundStyle(Theme.textSecondary)
                }
            }
            .listRowBackground(Theme.surface)
        }
        .scrollContentBackground(.hidden)
        .overlay { if library.albums.isEmpty { Text("Aucun album.").foregroundStyle(Theme.textSecondary) } }
    }
}

private struct AlbumDetail: View {
    @EnvironmentObject var library: PhotoLibraryManager
    let album: AlbumInfo
    @State private var viewer: ViewerContext?

    var body: some View {
        AssetGrid(assets: library.assets(in: album), viewer: $viewer, emptyText: "Album vide.")
            .background(Theme.background)
            .navigationTitle(album.title)
            .navigationBarTitleDisplayMode(.inline)
            .fullScreenCover(item: $viewer) { ctx in
                PhotoViewer(assets: ctx.assets, index: ctx.index).environmentObject(library)
            }
    }
}

struct ThumbnailView: View {
    let asset: PHAsset
    @EnvironmentObject var library: PhotoLibraryManager
    @State private var image: UIImage?

    var body: some View {
        Color(white: 0.1)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image { Image(uiImage: image).resizable().scaledToFill() }
            }
            .clipped()
            .overlay(alignment: .bottomTrailing) {
                HStack(spacing: 4) {
                    if asset.isFavorite { Image(systemName: "heart.fill").font(.system(size: 10)) }
                    if asset.mediaType == .video {
                        Text(String(format: "%d:%02d", Int(asset.duration) / 60, Int(asset.duration) % 60)).font(.system(size: 10, weight: .medium))
                    }
                }
                .foregroundStyle(.white).shadow(radius: 2).padding(4)
            }
            .contentShape(Rectangle())
            .task(id: asset.localIdentifier) {
                image = await library.image(for: asset, targetSize: CGSize(width: 260, height: 260))
            }
    }
}

// MARK: - Aperçu plein écran

struct PhotoViewer: View {
    @EnvironmentObject var library: PhotoLibraryManager
    @Environment(\.dismiss) private var dismiss
    @State var assets: [PHAsset]
    @State var index: Int

    @State private var shareItem: ShareItem?
    @State private var infoAsset: AssetBox?
    @State private var editAsset: AssetBox?
    @State private var errorText: String?

    private var current: PHAsset? { assets.indices.contains(index) ? assets[index] : nil }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            TabView(selection: $index) {
                ForEach(Array(assets.enumerated()), id: \.element.localIdentifier) { i, asset in
                    ViewerPage(asset: asset).tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .ignoresSafeArea()

            VStack {
                HStack {
                    IconButton(systemName: "chevron.down") { dismiss() }
                    Spacer()
                    if let a = current, let d = a.creationDate {
                        Text(d.formatted(date: .abbreviated, time: .shortened)).font(Theme.font(12)).foregroundStyle(Theme.textSecondary)
                    }
                    Spacer()
                    Color.clear.frame(width: 40, height: 40)
                }
                .padding(.horizontal, 8)
                Spacer()
                if let asset = current {
                    HStack {
                        IconButton(systemName: asset.isFavorite ? "heart.fill" : "heart", active: asset.isFavorite) { toggleFavorite() }
                        Spacer()
                        IconButton(systemName: "square.and.arrow.up") { share() }
                        Spacer()
                        IconButton(systemName: "slider.horizontal.3", disabled: asset.mediaType != .image) { editAsset = AssetBox(asset: asset) }
                        Spacer()
                        IconButton(systemName: "info.circle") { infoAsset = AssetBox(asset: asset) }
                        Spacer()
                        IconButton(systemName: "trash") { deleteCurrent() }
                    }
                    .padding(.horizontal, 24).padding(.vertical, 6)
                    .background(.black.opacity(0.6))
                }
            }
        }
        .sheet(item: $shareItem) { ShareSheet(items: [$0.url]) }
        .sheet(item: $infoAsset) { box in InfoSheet(asset: box.asset).environmentObject(library).presentationDetents([.medium]) }
        .fullScreenCover(item: $editAsset) { box in
            EditorView(source: .asset(box.asset)).environmentObject(library)
        }
        .alert("Erreur", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(errorText ?? "") }
    }

    private func refresh(_ id: String) {
        if let fresh = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject,
           let i = assets.firstIndex(where: { $0.localIdentifier == id }) {
            assets[i] = fresh
        }
    }

    private func toggleFavorite() {
        guard let asset = current else { return }
        Haptics.tap()
        Task {
            do {
                try await library.toggleFavorite(asset)
                refresh(asset.localIdentifier)
            } catch { errorText = error.localizedDescription }
        }
    }

    private func share() {
        guard let asset = current else { return }
        Task {
            if let url = await library.shareURL(for: asset) { shareItem = ShareItem(url: url) }
            else { errorText = "Impossible de préparer le partage." }
        }
    }

    private func deleteCurrent() {
        guard let asset = current else { return }
        Task {
            do {
                try await library.delete([asset])
                assets.removeAll { $0.localIdentifier == asset.localIdentifier }
                if assets.isEmpty { dismiss() } else { index = min(index, assets.count - 1) }
            } catch {
                // L'utilisateur a probablement refusé la suppression : rien à signaler.
            }
        }
    }
}

private struct ViewerPage: View {
    let asset: PHAsset
    @EnvironmentObject var library: PhotoLibraryManager
    @State private var image: UIImage?
    @State private var player: AVPlayer?
    @State private var scale: CGFloat = 1
    @State private var baseScale: CGFloat = 1

    var body: some View {
        ZStack {
            if asset.mediaType == .video {
                if let player { VideoPlayer(player: player).ignoresSafeArea() } else { ProgressView() }
            } else if let image {
                Image(uiImage: image).resizable().scaledToFit()
                    .scaleEffect(scale)
                    .gesture(
                        MagnifyGesture()
                            .onChanged { scale = max(1, baseScale * $0.magnification) }
                            .onEnded { _ in baseScale = scale; if scale < 1.05 { scale = 1; baseScale = 1 } }
                    )
                    .onTapGesture(count: 2) { withAnimation { scale = 1; baseScale = 1 } }
            } else {
                ProgressView()
            }
        }
        .task(id: asset.localIdentifier) {
            if asset.mediaType == .video {
                if let box = await library.playerItem(for: asset) { player = AVPlayer(playerItem: box.item) }
            } else {
                image = await library.image(for: asset, targetSize: CGSize(width: 2000, height: 2000), aspectFill: false)
            }
        }
        .onDisappear { player?.pause() }
    }
}

private struct InfoSheet: View {
    let asset: PHAsset
    @EnvironmentObject var library: PhotoLibraryManager
    @State private var meta: PhotoMetadata?
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            List {
                if let m = meta {
                    row("Appareil", m.camera)
                    row("Objectif", m.lens)
                    row("ISO", m.iso.map { String($0) })
                    row("Vitesse", m.exposure)
                    row("Ouverture", m.aperture)
                    row("Focale", m.focalLength)
                    row("Dimensions", m.dimensions)
                    row("Prise de vue", m.date)
                    row("Format", m.format)
                    row("Taille", m.fileSize)
                } else if loaded {
                    Text("Aucune information EXIF disponible.").foregroundStyle(Theme.textSecondary)
                } else {
                    ProgressView()
                }
            }
            .navigationTitle("Informations")
            .navigationBarTitleDisplayMode(.inline)
        }
        .task {
            meta = asset.mediaType == .image ? await library.metadata(for: asset) : nil
            loaded = true
        }
    }

    @ViewBuilder
    private func row(_ title: String, _ value: String?) -> some View {
        if let value { LabeledContent(title, value: value) }
    }
}
