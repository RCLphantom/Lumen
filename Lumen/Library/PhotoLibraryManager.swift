import Photos
import UIKit
import UniformTypeIdentifiers
import ImageIO

struct AlbumInfo: Identifiable {
    let id: String
    let title: String
    let count: Int
    let collection: PHAssetCollection
}

/// Métadonnées EXIF affichables.
struct PhotoMetadata: Equatable {
    var camera: String?
    var lens: String?
    var iso: Int?
    var exposure: String?
    var aperture: String?
    var focalLength: String?
    var dimensions: String?
    var date: String?
    var fileSize: String?
    var format: String?

    /// Construit les métadonnées à partir du dictionnaire ImageIO (pur, testable).
    static func parse(properties: [String: Any], byteCount: Int? = nil, uti: String? = nil) -> PhotoMetadata {
        var m = PhotoMetadata()
        let exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any] ?? [:]
        let tiff = properties[kCGImagePropertyTIFFDictionary as String] as? [String: Any] ?? [:]

        let make = tiff[kCGImagePropertyTIFFMake as String] as? String
        let model = tiff[kCGImagePropertyTIFFModel as String] as? String
        m.camera = [make, model].compactMap { $0 }.joined(separator: " ").nilIfEmpty
        m.lens = exif[kCGImagePropertyExifLensModel as String] as? String

        if let isos = exif[kCGImagePropertyExifISOSpeedRatings as String] as? [Int], let first = isos.first { m.iso = first }
        if let t = exif[kCGImagePropertyExifExposureTime as String] as? Double, t > 0 {
            m.exposure = t >= 1 ? String(format: "%.1f s", t) : "1/\(Int((1 / t).rounded())) s"
        }
        if let f = exif[kCGImagePropertyExifFNumber as String] as? Double { m.aperture = String(format: "f/%.1f", f) }
        if let fl = exif[kCGImagePropertyExifFocalLength as String] as? Double { m.focalLength = String(format: "%.1f mm", fl) }

        let w = properties[kCGImagePropertyPixelWidth as String] as? Int
        let h = properties[kCGImagePropertyPixelHeight as String] as? Int
        if let w, let h { m.dimensions = "\(w) × \(h) (\(String(format: "%.1f", Double(w * h) / 1_000_000)) Mpx)" }
        m.date = exif[kCGImagePropertyExifDateTimeOriginal as String] as? String
        if let b = byteCount { m.fileSize = ByteCountFormatter.string(fromByteCount: Int64(b), countStyle: .file) }
        if let uti, let t = UTType(uti) { m.format = t.preferredFilenameExtension?.uppercased() }
        return m
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

/// Accès à la photothèque (Photos Framework) : lecture, tri, favoris, albums, export, suppression.
final class PhotoLibraryManager: NSObject, ObservableObject, PHPhotoLibraryChangeObserver {
    static let shared = PhotoLibraryManager()

    @Published var authorization: PHAuthorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @Published private(set) var recent: [PHAsset] = []
    @Published private(set) var favorites: [PHAsset] = []
    @Published private(set) var albums: [AlbumInfo] = []
    @Published private(set) var lastThumbnail: UIImage?
    @Published var newestFirst = true { didSet { reload() } }

    private let imageManager = PHCachingImageManager()
    private var observing = false

    override init() {
        super.init()
        if hasReadAccess { startObserving(); reload() }
    }

    var hasReadAccess: Bool { authorization == .authorized || authorization == .limited }

    private func startObserving() {
        guard !observing else { return }
        PHPhotoLibrary.shared().register(self)
        observing = true
    }

    // MARK: Autorisations

    @discardableResult
    func requestAuthorization() async -> PHAuthorizationStatus {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        await MainActor.run {
            authorization = status
            if hasReadAccess { startObserving(); reload() }
        }
        return status
    }

    func photoLibraryDidChange(_ changeInstance: PHChange) {
        DispatchQueue.main.async { self.reload() }
    }

    // MARK: Lecture

    private func fetchOptions() -> PHFetchOptions {
        let o = PHFetchOptions()
        o.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: !newestFirst)]
        o.predicate = NSPredicate(format: "mediaType == %d || mediaType == %d",
                                  PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue)
        return o
    }

    private func array(from result: PHFetchResult<PHAsset>) -> [PHAsset] {
        var out: [PHAsset] = []
        out.reserveCapacity(result.count)
        result.enumerateObjects { asset, _, _ in out.append(asset) }
        return out
    }

    func reload() {
        guard hasReadAccess else { return }
        let all = array(from: PHAsset.fetchAssets(with: fetchOptions()))
        recent = all

        var favs: [PHAsset] = []
        if let smart = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .smartAlbumFavorites, options: nil).firstObject {
            favs = array(from: PHAsset.fetchAssets(in: smart, options: fetchOptions()))
        }
        favorites = favs

        var infos: [AlbumInfo] = []
        let user = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: nil)
        user.enumerateObjects { collection, _, _ in
            let count = PHAsset.fetchAssets(in: collection, options: nil).count
            infos.append(AlbumInfo(id: collection.localIdentifier, title: collection.localizedTitle ?? "Album", count: count, collection: collection))
        }
        albums = infos.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }

        if let newest = (newestFirst ? all.first : all.last) {
            Task { [weak self] in
                let img = await self?.image(for: newest, targetSize: CGSize(width: 160, height: 160))
                await MainActor.run { self?.lastThumbnail = img }
            }
        } else {
            lastThumbnail = nil
        }
    }

    func assets(in album: AlbumInfo) -> [PHAsset] {
        array(from: PHAsset.fetchAssets(in: album.collection, options: fetchOptions()))
    }

    // MARK: Images

    func image(for asset: PHAsset, targetSize: CGSize, aspectFill: Bool = true) async -> UIImage? {
        await withCheckedContinuation { continuation in
            let options = PHImageRequestOptions()
            options.deliveryMode = .highQualityFormat
            options.resizeMode = .fast
            options.isNetworkAccessAllowed = true
            var resumed = false
            imageManager.requestImage(for: asset, targetSize: targetSize,
                                      contentMode: aspectFill ? .aspectFill : .aspectFit,
                                      options: options) { image, _ in
                guard !resumed else { return }
                resumed = true
                continuation.resume(returning: image)
            }
        }
    }

    /// Données d'origine (qualité maximale) et métadonnées.
    func originalData(for asset: PHAsset) async -> (data: Data, uti: String?)? {
        await withCheckedContinuation { continuation in
            let options = PHImageRequestOptions()
            options.version = .current
            options.isNetworkAccessAllowed = true
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, uti, _, _ in
                if let data { continuation.resume(returning: (data, uti)) } else { continuation.resume(returning: nil) }
            }
        }
    }

    func metadata(for asset: PHAsset) async -> PhotoMetadata? {
        guard let original = await originalData(for: asset),
              let src = CGImageSourceCreateWithData(original.data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [String: Any] else { return nil }
        return PhotoMetadata.parse(properties: props, byteCount: original.data.count, uti: original.uti)
    }

    func playerItem(for asset: PHAsset) async -> AVPlayerItemBox? {
        await withCheckedContinuation { continuation in
            let options = PHVideoRequestOptions()
            options.isNetworkAccessAllowed = true
            PHImageManager.default().requestPlayerItem(forVideo: asset, options: options) { item, _ in
                continuation.resume(returning: item.map(AVPlayerItemBox.init))
            }
        }
    }

    // MARK: Enregistrement

    private func ensureWriteAccess() async throws {
        let current = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        if current == .notDetermined {
            _ = await requestAuthorization()
        }
        let rw = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        let add = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        let ok = [rw, add].contains { $0 == .authorized || $0 == .limited }
        if !ok { throw LumenError.photosDenied }
    }

    @discardableResult
    func save(photoData: Data, isHEIF: Bool, addToLumenAlbum: Bool = true) async throws -> String {
        try await ensureWriteAccess()
        let box = IdentifierBox()
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                let options = PHAssetResourceCreationOptions()
                options.uniformTypeIdentifier = (isHEIF ? UTType.heic : UTType.jpeg).identifier
                request.addResource(with: .photo, data: photoData, options: options)
                request.creationDate = Date()
                if let placeholder = request.placeholderForCreatedAsset {
                    box.value = placeholder.localIdentifier
                    if addToLumenAlbum { Self.addToLumenAlbum(placeholder) }
                }
            }
        } catch {
            throw LumenError.saveFailed(error.localizedDescription)
        }
        return box.value
    }

    @discardableResult
    func saveVideo(at url: URL, addToLumenAlbum: Bool = true) async throws -> String {
        try await ensureWriteAccess()
        let box = IdentifierBox()
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                let options = PHAssetResourceCreationOptions()
                options.shouldMoveFile = false
                request.addResource(with: .video, fileURL: url, options: options)
                request.creationDate = Date()
                if let placeholder = request.placeholderForCreatedAsset {
                    box.value = placeholder.localIdentifier
                    if addToLumenAlbum { Self.addToLumenAlbum(placeholder) }
                }
            }
        } catch {
            throw LumenError.saveFailed(error.localizedDescription)
        }
        return box.value
    }

    /// À appeler dans un bloc `performChanges`.
    private static func addToLumenAlbum(_ placeholder: PHObjectPlaceholder) {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "title = %@", "LUMEN")
        let existing = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: options).firstObject
        if let existing, let change = PHAssetCollectionChangeRequest(for: existing) {
            change.addAssets([placeholder] as NSArray)
        } else {
            let create = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: "LUMEN")
            create.addAssets([placeholder] as NSArray)
        }
    }

    // MARK: Actions

    func toggleFavorite(_ asset: PHAsset) async throws {
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetChangeRequest(for: asset)
                request.isFavorite = !asset.isFavorite
            }
        } catch {
            throw LumenError.saveFailed(error.localizedDescription)
        }
    }

    func delete(_ assets: [PHAsset]) async throws {
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.deleteAssets(assets as NSArray)
            }
        } catch {
            throw LumenError.saveFailed(error.localizedDescription)
        }
    }

    /// Écrit les données d'origine dans un fichier temporaire pour le partage (qualité conservée).
    func shareURL(for asset: PHAsset) async -> URL? {
        if asset.mediaType == .video {
            return await withCheckedContinuation { continuation in
                let options = PHVideoRequestOptions()
                options.isNetworkAccessAllowed = true
                PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { avAsset, _, _ in
                    continuation.resume(returning: (avAsset as? AVURLAsset)?.url)
                }
            }
        }
        guard let original = await originalData(for: asset) else { return nil }
        let ext = UTType(original.uti ?? "")?.preferredFilenameExtension ?? "jpg"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("LUMEN-\(UUID().uuidString.prefix(8)).\(ext)")
        do { try original.data.write(to: url); return url } catch { return nil }
    }
}

import AVFoundation

/// Récupère un identifiant produit dans un bloc `performChanges` (exécuté hors du thread appelant).
final class IdentifierBox: @unchecked Sendable {
    var value = ""
}

/// Boîte pour transmettre un AVPlayerItem à travers une continuation.
struct AVPlayerItemBox: @unchecked Sendable {
    let item: AVPlayerItem
    init(_ item: AVPlayerItem) { self.item = item }
}
