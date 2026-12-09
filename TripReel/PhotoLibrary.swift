import Photos

/// An album the reel can be made from.
struct AlbumInfo: Identifiable, Equatable {
    let id: String
    let title: String
    let count: Int
    let cover: PHAsset?
    let start: Date?
    let end: Date?
    let isSmart: Bool
}

/// Finds the photos and videos taken during the trip.
enum PhotoLibrary {
    /// Images and videos created in [start, end), oldest first.
    static func fetchAssets(from start: Date, to end: Date) -> [PHAsset] {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(
            format: "creationDate >= %@ AND creationDate < %@",
            start as NSDate, end as NSDate
        )
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        return collect(PHAsset.fetchAssets(with: options))
    }

    /// Images and videos in an album, oldest first.
    static func fetchAssets(inAlbum id: String) -> [PHAsset] {
        guard let album = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [id], options: nil).firstObject else {
            return []
        }
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        return collect(PHAsset.fetchAssets(in: album, options: options))
    }

    /// The user's own albums (newest first), then a few useful smart albums.
    static func albums() -> [AlbumInfo] {
        var found: [AlbumInfo] = []
        let mine = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: nil)
        mine.enumerateObjects { collection, _, _ in
            if let info = info(for: collection, smart: false) { found.append(info) }
        }
        found.sort { ($0.end ?? .distantPast) > ($1.end ?? .distantPast) }
        let smart: [PHAssetCollectionSubtype] = [.smartAlbumFavorites, .smartAlbumVideos, .smartAlbumRecentlyAdded]
        for subtype in smart {
            let result = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: subtype, options: nil)
            result.enumerateObjects { collection, _, _ in
                if let info = info(for: collection, smart: true) { found.append(info) }
            }
        }
        return found
    }

    private static func info(for collection: PHAssetCollection, smart: Bool) -> AlbumInfo? {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "mediaType == %d OR mediaType == %d",
                                        PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue)
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        let assets = PHAsset.fetchAssets(in: collection, options: options)
        guard assets.count > 0 else { return nil }
        // Cover: the album's own key photo, else the middle shot.
        let key = PHAsset.fetchKeyAssets(in: collection, options: nil)?.firstObject
        return AlbumInfo(id: collection.localIdentifier,
                         title: collection.localizedTitle ?? "Album",
                         count: assets.count,
                         cover: key ?? assets.object(at: assets.count / 2),
                         start: assets.firstObject?.creationDate,
                         end: assets.lastObject?.creationDate,
                         isSmart: smart)
    }

    private static func collect(_ result: PHFetchResult<PHAsset>) -> [PHAsset] {
        var found: [PHAsset] = []
        result.enumerateObjects { asset, _, _ in
            if asset.mediaType == .image || asset.mediaType == .video {
                found.append(asset)
            }
        }
        return found
    }
}
