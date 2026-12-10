import AVFoundation
import Photos
import UIKit

/// Every reel made is kept (its cut, words and settings, and the video for the recent ones),
/// so it can be opened and edited again any time. Files live in Documents/Reels/<id>/.
enum ReelLibrary {

    /// What the list of saved reels shows.
    struct Summary: Identifiable, Equatable {
        let id: String
        let title: String
        let style: String
        let created: Date
        let duration: Double
        let cover: URL?
        let hasVideo: Bool
    }

    /// The analysis of a shot, enough to cut and edit with it again.
    struct SavedItem: Codable {
        var id: String
        var sharpness: Double
        var detail: Double
        var brightness: Double
        var darkFraction: Double
        var brightFraction: Double
        var colorfulness: Double
        var aesthetics: Double?
        var isUtility: Bool
        var faceCount: Int
        var faceQuality: Double
        var motion: Double
        var focus: [Double]
        var subjectBox: [Double]?
        var highlightTime: Double
        var score: Double
        var rejectReason: String?

        init(_ item: MediaItem) {
            id = item.id
            sharpness = item.sharpness
            detail = item.detail
            brightness = item.brightness
            darkFraction = item.darkFraction
            brightFraction = item.brightFraction
            colorfulness = item.colorfulness
            aesthetics = item.aesthetics
            isUtility = item.isUtility
            faceCount = item.faceCount
            faceQuality = item.faceQuality
            motion = item.motion
            focus = [item.focus.x, item.focus.y]
            subjectBox = item.subjectBox.map { [$0.minX, $0.minY, $0.width, $0.height] }
            highlightTime = item.highlightTime
            score = item.score
            rejectReason = item.rejectReason
        }

        func restore(_ asset: PHAsset) -> MediaItem {
            var item = MediaItem(asset: asset)
            item.sharpness = sharpness
            item.detail = detail
            item.brightness = brightness
            item.darkFraction = darkFraction
            item.brightFraction = brightFraction
            item.colorfulness = colorfulness
            item.aesthetics = aesthetics
            item.isUtility = isUtility
            item.faceCount = faceCount
            item.faceQuality = faceQuality
            item.motion = motion
            if focus.count == 2 { item.focus = CGPoint(x: focus[0], y: focus[1]) }
            if let b = subjectBox, b.count == 4 { item.subjectBox = CGRect(x: b[0], y: b[1], width: b[2], height: b[3]) }
            item.highlightTime = highlightTime
            item.score = score
            item.rejectReason = rejectReason
            return item
        }
    }

    struct SavedSegment: Codable {
        var itemID: String
        var start: Double
        var duration: Double
        var motion: MotionKind
        var transitionIn: TransitionKind
        var sourceStart: Double
        var speed: SpeedCurve
        var isBurst: Bool
    }

    struct SavedReel: Codable {
        var id: String
        var created: Date
        var updated: Date
        // Settings
        var styleID: String
        var look: Look
        var lengthSeconds: Int
        var title: String
        var subtitle: String
        var caption: String
        var showDayLabels: Bool
        var seed: UInt64
        var titleFont: TitleFont?
        var titleColor: TitleColor?
        var openingID: String?
        var openerPicked: Bool?
        var titleMotion: TitleMotion?
        var startDate: Date
        var endDate: Date
        var albumID: String?
        var albumTitle: String?
        // Shots and places
        var items: [SavedItem]
        var included: [String]
        var placeNames: [Double: String]
        // The cut
        var segments: [SavedSegment]
        var texts: [TextOverlay]
        var duration: Double
        var beat: Double
        var beatBumps: Bool
        var titleLook: TitleLook
        var frame: FrameKind
        var monoHook: Bool
        var roles: [ReelPlanner.Role]
        var chapters: Bool
    }

    /// Videos are kept for this many of the most recent reels; older ones keep their cut and
    /// are rendered again when opened.
    static let videosKept = 12

    static var root: URL {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documents.appendingPathComponent("Reels", isDirectory: true)
    }

    static func folder(_ id: String) -> URL { root.appendingPathComponent(id, isDirectory: true) }
    static func videoURL(_ id: String) -> URL { folder(id).appendingPathComponent("reel.mp4") }
    static func coverURL(_ id: String) -> URL { folder(id).appendingPathComponent("cover.jpg") }
    static func dataURL(_ id: String) -> URL { folder(id).appendingPathComponent("reel.json") }

    // MARK: Saving

    /// Saves a rendered reel (moving its video into the library) and returns where the video now is.
    @discardableResult
    static func save(id: String, created: Date?, plan: ReelPlan, settings: ReelSettings, items: [MediaItem],
                     included: Set<String>, placeNames: [Date: String], video: URL?, cover: CGImage? = nil) -> URL? {
        let fm = FileManager.default
        try? fm.createDirectory(at: folder(id), withIntermediateDirectories: true)
        var albumID: String? = nil, albumTitle: String? = nil
        if case .album(let a, let t) = settings.source { albumID = a; albumTitle = t }
        // Keep the shots of the search that matter: the kept ones and the ones in the cut.
        let inCut = Set(plan.segments.map { $0.item.id })
        let keep = items.filter { included.contains($0.id) || inCut.contains($0.id) }
        let saved = SavedReel(
            id: id, created: created ?? Date(), updated: Date(),
            styleID: settings.style.id, look: settings.look, lengthSeconds: settings.lengthSeconds,
            title: settings.title, subtitle: settings.subtitle, caption: settings.caption,
            showDayLabels: settings.showDayLabels, seed: settings.seed,
            titleFont: settings.titleFont, titleColor: settings.titleColor, openingID: settings.openingID,
            openerPicked: settings.openerPicked, titleMotion: settings.titleMotion,
            startDate: settings.startDate, endDate: settings.endDate, albumID: albumID, albumTitle: albumTitle,
            items: keep.map(SavedItem.init), included: Array(included.intersection(Set(keep.map { $0.id }))),
            placeNames: Dictionary(uniqueKeysWithValues: placeNames.map { ($0.key.timeIntervalSince1970, $0.value) }),
            segments: plan.segments.map {
                SavedSegment(itemID: $0.item.id, start: $0.start, duration: $0.duration, motion: $0.motion,
                             transitionIn: $0.transitionIn, sourceStart: $0.sourceStart, speed: $0.speed,
                             isBurst: $0.isBurst)
            },
            texts: plan.texts, duration: plan.duration, beat: plan.beat, beatBumps: plan.beatBumps,
            titleLook: plan.titleLook, frame: plan.frame, monoHook: plan.monoHook, roles: plan.roles,
            chapters: plan.chapters)
        guard let data = try? JSONEncoder().encode(saved) else { return video }
        try? data.write(to: dataURL(id), options: .atomic)

        var kept = video
        if let video, video != videoURL(id) {
            try? fm.removeItem(at: videoURL(id))
            if (try? fm.moveItem(at: video, to: videoURL(id))) != nil || (try? fm.copyItem(at: video, to: videoURL(id))) != nil {
                kept = videoURL(id)
            }
        }
        if let cover {
            try? UIImage(cgImage: cover).jpegData(compressionQuality: 0.8)?.write(to: coverURL(id), options: .atomic)
        } else if let kept {
            writeCover(from: kept, id: id)
        }
        trimVideos()
        return kept
    }

    private static func writeCover(from video: URL, id: String) {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: video))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 360, height: 640)
        let duration = AVURLAsset(url: video).duration.seconds
        let at = CMTime(seconds: min(2.2, max(0, duration * 0.3)), preferredTimescale: 600)
        if let image = try? generator.copyCGImage(at: at, actualTime: nil) {
            try? UIImage(cgImage: image).jpegData(compressionQuality: 0.8)?.write(to: coverURL(id), options: .atomic)
        }
    }

    /// Deletes the videos of all but the most recent reels (their cuts stay).
    private static func trimVideos() {
        let all = list()
        for summary in all.dropFirst(videosKept) where summary.hasVideo {
            try? FileManager.default.removeItem(at: videoURL(summary.id))
        }
    }

    // MARK: Reading

    /// Saved reels, most recently changed first.
    static func list() -> [Summary] {
        let fm = FileManager.default
        guard let ids = try? fm.contentsOfDirectory(atPath: root.path) else { return [] }
        var found: [(Date, Summary)] = []
        let decoder = JSONDecoder()
        for id in ids {
            guard let data = try? Data(contentsOf: dataURL(id)),
                  let reel = try? decoder.decode(SavedReel.self, from: data) else { continue }
            let style = ReelStyle.named(reel.styleID)?.title ?? reel.styleID
            let cover = fm.fileExists(atPath: coverURL(id).path) ? coverURL(id) : nil
            found.append((reel.updated, Summary(id: id, title: reel.title.isEmpty ? "Trip" : reel.title, style: style,
                                                created: reel.created, duration: reel.duration, cover: cover,
                                                hasVideo: fm.fileExists(atPath: videoURL(id).path))))
        }
        return found.sorted { $0.0 > $1.0 }.map { $0.1 }
    }

    /// Everything needed to put a saved reel back on screen.
    struct Restored {
        var plan: ReelPlan
        var settings: ReelSettings
        var items: [MediaItem]
        var included: Set<String>
        var placeNames: [Date: String]
        var created: Date
        var video: URL?
        /// Shots that are no longer in the photo library were taken out of the cut.
        var missingShots: Int
    }

    static func load(_ id: String) -> Restored? {
        guard let data = try? Data(contentsOf: dataURL(id)),
              let reel = try? JSONDecoder().decode(SavedReel.self, from: data) else { return nil }
        let ids = Array(Set(reel.items.map { $0.id } + reel.segments.map { $0.itemID }))
        var assets: [String: PHAsset] = [:]
        PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil).enumerateObjects { asset, _, _ in
            assets[asset.localIdentifier] = asset
        }
        var items: [MediaItem] = []
        var byID: [String: MediaItem] = [:]
        for saved in reel.items {
            guard let asset = assets[saved.id] else { continue }
            let item = saved.restore(asset)
            items.append(item)
            byID[item.id] = item
        }
        items.sort { $0.date < $1.date }

        var settings = ReelSettings()
        settings.style = ReelStyle.named(reel.styleID) ?? .cinematic
        settings.look = reel.look
        settings.lengthSeconds = reel.lengthSeconds
        settings.title = reel.title
        settings.subtitle = reel.subtitle
        settings.caption = reel.caption
        settings.showDayLabels = reel.showDayLabels
        settings.seed = reel.seed
        settings.titleFont = reel.titleFont
        settings.titleColor = reel.titleColor
        settings.openingID = reel.openingID
        settings.openerPicked = reel.openerPicked ?? false
        settings.titleMotion = reel.titleMotion
        settings.startDate = reel.startDate
        settings.endDate = reel.endDate
        if let album = reel.albumID { settings.source = .album(id: album, title: reel.albumTitle ?? "") }

        var segments: [Segment] = []
        var roles: [ReelPlanner.Role] = []
        var missing = 0
        for (i, saved) in reel.segments.enumerated() {
            guard let item = byID[saved.itemID] ?? assets[saved.itemID].map({ MediaItem(asset: $0) }) else {
                missing += 1
                continue
            }
            segments.append(Segment(item: item, start: saved.start, duration: saved.duration, motion: saved.motion,
                                    transitionIn: saved.transitionIn, sourceStart: saved.sourceStart,
                                    speed: saved.speed, isBurst: saved.isBurst))
            if reel.roles.indices.contains(i) { roles.append(reel.roles[i]) }
        }
        guard !segments.isEmpty else { return nil }
        let places = Dictionary(uniqueKeysWithValues: reel.placeNames.map { (Date(timeIntervalSince1970: $0.key), $0.value) })
        var plan = ReelPlan(segments: segments, texts: reel.texts, duration: reel.duration, beat: reel.beat,
                            look: reel.look, beatBumps: reel.beatBumps, titleLook: reel.titleLook,
                            frame: reel.frame, monoHook: reel.monoHook,
                            roles: roles.count == segments.count ? roles : [], chapters: reel.chapters,
                            titleFont: reel.titleFont, titleColor: reel.titleColor)
        if missing > 0 {
            // Close the gaps the missing shots left.
            var cursor = 0.0
            for i in plan.segments.indices {
                plan.segments[i].start = cursor
                cursor += plan.segments[i].duration
            }
            plan.segments[0].transitionIn = .cut
            plan.duration = cursor
            ReelPlanner.refreshTexts(&plan, settings: settings, placeNames: places)
        }
        let video = FileManager.default.fileExists(atPath: videoURL(id).path) && missing == 0 ? videoURL(id) : nil
        return Restored(plan: plan, settings: settings, items: items,
                        included: Set(reel.included).intersection(Set(items.map { $0.id })),
                        placeNames: places, created: reel.created, video: video, missingShots: missing)
    }

    static func delete(_ id: String) {
        try? FileManager.default.removeItem(at: folder(id))
    }
}
