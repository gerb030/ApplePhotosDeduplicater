import AppKit
import Photos

/// Everything that touches the Photos library (PhotoKit).
struct PhotoLibraryService: Sendable {
    struct Album: Identifiable, Hashable, Sendable {
        let id: String
        let title: String
        let count: Int
    }

    struct BatchQuery: Sendable {
        var limit: Int
        /// Only photos taken before this date (newest-first paging). nil = start at the newest photo.
        var before: Date?
        var albumID: String?
        var includeScreenshots: Bool
    }

    /// The photos kept from a group (possibly none) and the photos to move to Recently Deleted.
    struct Resolution: Sendable {
        let keeperIDs: [String]
        let deleteIDs: [String]
    }

    enum LibraryError: LocalizedError {
        case accessDenied
        var errorDescription: String? {
            "Photo Deduplicater has no access to your Photos library. Allow it in System Settings › Privacy & Security › Photos."
        }
    }

    // MARK: Access

    func authorizationStatus() -> PHAuthorizationStatus {
        PHPhotoLibrary.authorizationStatus(for: .readWrite)
    }

    func requestAccess() async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard status == .authorized || status == .limited else { throw LibraryError.accessDenied }
    }

    // MARK: Reading

    func albums() -> [Album] {
        var albums: [Album] = []
        let result = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: nil)
        result.enumerateObjects { collection, _, _ in
            albums.append(Album(
                id: collection.localIdentifier,
                title: collection.localizedTitle ?? "Untitled album",
                count: collection.estimatedAssetCount == NSNotFound ? 0 : collection.estimatedAssetCount
            ))
        }
        return albums.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    /// Photos (no videos), newest first, at most `query.limit`.
    func fetchBatch(_ query: BatchQuery) -> [PhotoItem] {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.includeAssetSourceTypes = [.typeUserLibrary]
        var predicates = [NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)]
        if let before = query.before {
            predicates.append(NSPredicate(format: "creationDate < %@", before as NSDate))
        }
        options.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: predicates)

        let result: PHFetchResult<PHAsset>
        if let albumID = query.albumID,
           let album = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [albumID], options: nil).firstObject {
            result = PHAsset.fetchAssets(in: album, options: options)
        } else {
            result = PHAsset.fetchAssets(with: options)
        }

        var items: [PhotoItem] = []
        items.reserveCapacity(query.limit)
        result.enumerateObjects { asset, _, stop in
            if !query.includeScreenshots && asset.mediaSubtypes.contains(.photoScreenshot) { return }
            guard let date = asset.creationDate else { return }
            items.append(PhotoItem(
                id: asset.localIdentifier,
                creationDate: date,
                burstIdentifier: asset.burstIdentifier,
                isFavorite: asset.isFavorite,
                pixelWidth: asset.pixelWidth,
                pixelHeight: asset.pixelHeight
            ))
            if items.count >= query.limit { stop.pointee = true }
        }
        return items
    }

    /// The photo scaled to fit `maxPixel`, downloading from iCloud when the original isn't on this Mac.
    func image(for id: String, maxPixel: CGFloat) async -> CGImage? {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else { return nil }
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .exact
        options.isNetworkAccessAllowed = true
        options.version = .current
        let target = CGSize(width: maxPixel, height: maxPixel)
        return await withCheckedContinuation { continuation in
            // With .highQualityFormat the handler is called exactly once.
            PHImageManager.default().requestImage(
                for: asset, targetSize: target, contentMode: .aspectFit, options: options
            ) { image, _ in
                var rect = CGRect(origin: .zero, size: image?.size ?? .zero)
                continuation.resume(returning: image?.cgImage(forProposedRect: &rect, context: nil, hints: nil))
            }
        }
    }

    // MARK: Writing

    /// Moves every `deleteIDs` photo to Recently Deleted in one change, so macOS asks for confirmation once.
    /// With `transferMetadata`, each kept photo of a group first becomes a favourite if any deleted photo of that
    /// group was one, and joins the regular albums those photos were in. Groups deleted entirely have no keeper,
    /// so nothing is transferred. All or nothing: if you decline the macOS prompt, nothing changes.
    func apply(_ resolutions: [Resolution], transferMetadata: Bool) async throws {
        let plan = ChangePlan(resolutions: resolutions, transferMetadata: transferMetadata)
        try await PHPhotoLibrary.shared().performChanges {
            plan.perform()
        }
    }
}

/// PhotoKit objects for one `performChanges` call. PhotoKit objects aren't Sendable, but these are only read inside
/// the change block, after being fully built.
private final class ChangePlan: @unchecked Sendable {
    private let toDelete: PHFetchResult<PHAsset>
    private var favourites: [PHAsset] = []
    private var albumAdditions: [(album: PHAssetCollection, keeper: PHAsset)] = []

    init(resolutions: [PhotoLibraryService.Resolution], transferMetadata: Bool) {
        toDelete = PHAsset.fetchAssets(withLocalIdentifiers: resolutions.flatMap(\.deleteIDs), options: nil)
        guard transferMetadata else { return }
        for resolution in resolutions where !resolution.keeperIDs.isEmpty {
            var anyFavourite = false
            var albums: [String: PHAssetCollection] = [:]
            PHAsset.fetchAssets(withLocalIdentifiers: resolution.deleteIDs, options: nil).enumerateObjects { asset, _, _ in
                if asset.isFavorite { anyFavourite = true }
                for (id, album) in Self.regularAlbums(containing: asset) { albums[id] = album }
            }
            PHAsset.fetchAssets(withLocalIdentifiers: resolution.keeperIDs, options: nil).enumerateObjects { keeper, _, _ in
                if anyFavourite && !keeper.isFavorite { self.favourites.append(keeper) }
                let keeperAlbums = Self.regularAlbums(containing: keeper)
                for (id, album) in albums where keeperAlbums[id] == nil {
                    self.albumAdditions.append((album: album, keeper: keeper))
                }
            }
        }
    }

    func perform() {
        for keeper in favourites {
            PHAssetChangeRequest(for: keeper).isFavorite = true
        }
        for addition in albumAdditions {
            PHAssetCollectionChangeRequest(for: addition.album)?.addAssets([addition.keeper] as NSArray)
        }
        PHAssetChangeRequest.deleteAssets(toDelete)
    }

    private static func regularAlbums(containing asset: PHAsset) -> [String: PHAssetCollection] {
        var albums: [String: PHAssetCollection] = [:]
        PHAssetCollection.fetchAssetCollectionsContaining(asset, with: .album, options: nil).enumerateObjects { album, _, _ in
            if album.assetCollectionSubtype == .albumRegular && album.canPerform(.addContent) {
                albums[album.localIdentifier] = album
            }
        }
        return albums
    }
}
