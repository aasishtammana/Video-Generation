import CoreLocation
import Photos
import SwiftUI
import UIKit

/// Drives the whole flow: pick dates → analyse → review shots → render → preview/save.
@MainActor
final class AppModel: ObservableObject {
    enum Phase {
        case setup, analyzing, review, rendering, finished
    }

    @Published var phase: Phase = .setup
    @Published var settings = ReelSettings()
    @Published var items: [MediaItem] = []
    @Published var included: Set<String> = []
    @Published var progress: Double = 0
    @Published var progressText = ""
    @Published var outputURL: URL?
    @Published var errorMessage: String?
    @Published var placeNames: [Date: String] = [:]
    @Published var livePreview: UIImage?
    /// The cut on screen; the editor changes it and renders it again.
    @Published var plan: ReelPlan? { didSet { planRevision &+= 1 } }
    /// Bumped on every change to the plan (the editor's preview follows it).
    @Published var planRevision = 0
    /// The plan was edited since it was last rendered.
    @Published var planEdited = false
    @Published var editorOpen = false
    /// Reels made before, newest first.
    @Published var savedReels: [ReelLibrary.Summary] = []
    /// The saved reel on screen (nil until the first render of a new reel).
    private var reelID: String?
    private var reelCreated: Date?

    private var work: Task<Void, Never>?
    /// Where cancelling a render goes back to.
    private var returnPhase: Phase = .review

    var keptCount: Int { items.filter { included.contains($0.id) }.count }

    /// The shot the reel opens with: the best one still included.
    var heroItem: MediaItem? {
        let chosen = items.filter { included.contains($0.id) }
        guard !chosen.isEmpty else { return nil }
        if let id = settings.openingID, let picked = chosen.first(where: { $0.id == id }) {
            return picked
        }
        return chosen[ReelPlanner.pickHook(chosen, style: settings.style)]
    }

    /// "12 blurry · 30 similar · 3 too dark"
    var rejectionSummary: String {
        var counts: [String: Int] = [:]
        for item in items {
            if let reason = item.rejectReason { counts[reason.lowercased(), default: 0] += 1 }
        }
        return counts.sorted { $0.value > $1.value }
            .map { "\($0.value) \($0.key)" }
            .joined(separator: " · ")
    }

    // MARK: Step 1: find and analyse

    @Published var albums: [AlbumInfo] = []
    @Published var albumsLoading = false

    /// Lists the albums (asks for photo access first if needed).
    func loadAlbums() {
        guard !albumsLoading else { return }
        albumsLoading = true
        Task {
            var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
            if status == .notDetermined {
                status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
            }
            guard status == .authorized || status == .limited else {
                errorMessage = "TripReel needs access to your photos. Turn it on in Settings > TripReel > Photos."
                albumsLoading = false
                return
            }
            let found = await Task.detached(priority: .userInitiated) { PhotoLibrary.albums() }.value
            albums = found
            albumsLoading = false
        }
    }

    func findShots() {
        work?.cancel()
        errorMessage = nil
        reelID = nil
        reelCreated = nil
        work = Task {
            var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
            if status == .notDetermined {
                status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
            }
            guard status == .authorized || status == .limited else {
                errorMessage = "TripReel needs access to your photos. Turn it on in Settings > TripReel > Photos."
                return
            }

            let assets: [PHAsset]
            switch settings.source {
            case .dates:
                let calendar = Calendar.current
                let from = calendar.startOfDay(for: settings.startDate)
                let to = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: settings.endDate)) ?? settings.endDate
                assets = PhotoLibrary.fetchAssets(from: from, to: to)
            case .album(let id, _):
                assets = PhotoLibrary.fetchAssets(inAlbum: id)
            }
            guard !assets.isEmpty else {
                switch settings.source {
                case .dates: errorMessage = "No photos or videos between those dates."
                case .album: errorMessage = "That album has no photos or videos."
                }
                return
            }

            phase = .analyzing
            progress = 0
            progressText = "Looking at 0 of \(assets.count)"
            let analyzer = MediaAnalyzer()
            let analysed = await analyzer.analyze(assets) { done, total in
                Task { @MainActor in
                    self.progress = Double(done) / Double(total)
                    self.progressText = "Looking at \(done) of \(total)"
                }
            }
            if Task.isCancelled { return }

            progressText = "Picking the keepers"
            let evaluated = ShotSelector.evaluate(analysed.sorted { $0.date < $1.date })
            items = evaluated
            included = Set(evaluated.filter { $0.rejectReason == nil }.map { $0.id })

            progressText = "Finding place names"
            let topPlace = await loadPlaceNames()
            if Task.isCancelled { return }
            if settings.title.isEmpty {
                if case .album(_, let name) = settings.source, !name.isEmpty, topPlace == nil {
                    settings.title = name
                } else {
                    settings.title = topPlace ?? "Trip"
                }
            }
            if settings.subtitle.isEmpty {
                settings.subtitle = altitudeSubtitle() ?? dateSubtitle()
            }
            phase = .review
        }
    }

    func toggle(_ item: MediaItem) {
        if included.contains(item.id) {
            included.remove(item.id)
            if settings.openingID == item.id { settings.openingID = nil }
        } else {
            included.insert(item.id)
        }
    }

    /// Opens the reel with this shot (or goes back to automatic if it already does).
    func setOpening(_ item: MediaItem) {
        if settings.openingID == item.id {
            settings.openingID = nil
        } else {
            included.insert(item.id)
            settings.openingID = item.id
        }
    }

    /// Reverse-geocodes one shot per day. Returns the place with the most shots.
    private func loadPlaceNames() async -> String? {
        let geocoder = CLGeocoder()
        let calendar = Calendar.current
        var names: [Date: String] = [:]
        var counts: [String: Int] = [:]
        let located = items.filter { included.contains($0.id) && $0.location != nil }
        let byDay = Dictionary(grouping: located) { calendar.startOfDay(for: $0.date) }
        for day in byDay.keys.sorted() {
            guard let dayItems = byDay[day], let location = dayItems[dayItems.count / 2].location else { continue }
            if let placemark = try? await geocoder.reverseGeocodeLocation(location).first,
               let name = placemark.locality ?? placemark.administrativeArea ?? placemark.country {
                names[day] = name
                counts[name, default: 0] += dayItems.count
            }
        }
        placeNames = names
        return counts.max { $0.value < $1.value }?.key
    }

    /// "13,123 FT" when the opening shot was taken somewhere high up (it's a classic for mountain reels).
    private func altitudeSubtitle() -> String? {
        guard let location = heroItem?.location, location.verticalAccuracy >= 0, location.altitude > 900 else {
            return nil
        }
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 0
        if Locale.current.measurementSystem == .metric {
            return (formatter.string(from: NSNumber(value: location.altitude)) ?? "\(Int(location.altitude))") + " M"
        }
        let feet = location.altitude * 3.28084
        return (formatter.string(from: NSNumber(value: feet)) ?? "\(Int(feet))") + " FT"
    }

    /// Switches style and applies its suggested length and labels.
    func selectStyle(_ style: ReelStyle) {
        guard settings.style != style else { return }
        settings.style = style
        settings.lengthSeconds = style.suggestedLength
        settings.showDayLabels = style.suggestsDayLabels
        settings.look = style.look
    }

    private func dateSubtitle() -> String {
        let dates = items.filter { included.contains($0.id) }.map { $0.date }
        guard let first = dates.min(), let last = dates.max() else { return "" }
        let formatter = DateFormatter()
        let calendar = Calendar.current
        if calendar.isDate(first, equalTo: last, toGranularity: .month) {
            formatter.dateFormat = "MMMM yyyy"
            return formatter.string(from: first)
        }
        formatter.dateFormat = "MMM"
        let year = calendar.component(.year, from: last)
        return "\(formatter.string(from: first)) – \(formatter.string(from: last)) \(year)"
    }

    // MARK: Step 2: render

    func makeReel() {
        work?.cancel()
        errorMessage = nil
        let chosen = items.filter { included.contains($0.id) }.sorted { $0.date < $1.date }
        guard !chosen.isEmpty else {
            errorMessage = "Pick at least one shot."
            return
        }
        guard let plan = ReelPlanner.plan(items: chosen, settings: settings, placeNames: placeNames) else {
            errorMessage = "Couldn't plan the reel."
            return
        }
        render(plan)
    }

    /// Renders a plan (a fresh one, or one changed in the editor).
    func render(_ plan: ReelPlan, fromEditor: Bool = false) {
        work?.cancel()
        errorMessage = nil
        self.plan = plan
        planEdited = false
        let previous = outputURL
        returnPhase = fromEditor && previous != nil ? .finished : .review
        if !fromEditor {
            if let previous, !Self.isInLibrary(previous) { try? FileManager.default.removeItem(at: previous) }
            outputURL = nil
        }
        livePreview = nil
        phase = .rendering
        progress = 0
        progressText = "Rendering \(Int(plan.duration.rounded())) s reel"
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("TripReel-\(UUID().uuidString.prefix(8)).mp4")

        UIApplication.shared.isIdleTimerDisabled = true
        work = Task {
            let renderer = ReelRenderer(plan: plan)
            do {
                try await renderer.render(to: url) { value, frame in
                    Task { @MainActor in
                        self.progress = value
                        if let frame {
                            self.livePreview = UIImage(cgImage: frame)
                        }
                    }
                }
                if let previous, previous != url, !Self.isInLibrary(previous) {
                    try? FileManager.default.removeItem(at: previous)
                }
                // Keep it in Your reels, to open and edit again later.
                let id = reelID ?? UUID().uuidString
                reelID = id
                if reelCreated == nil { reelCreated = Date() }
                let kept = ReelLibrary.save(id: id, created: reelCreated, plan: plan, settings: settings, items: items,
                                            included: included, placeNames: placeNames, video: url)
                outputURL = kept ?? url
                refreshLibrary()
                phase = .finished
            } catch is CancellationError {
                if fromEditor { planEdited = true }
                phase = returnPhase
            } catch {
                errorMessage = error.localizedDescription
                if fromEditor { planEdited = true }
                phase = returnPhase
            }
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }

    func remix() {
        settings.seed &+= 1
        makeReel()
    }

    func cancel() {
        work?.cancel()
        UIApplication.shared.isIdleTimerDisabled = false
        phase = items.isEmpty ? .setup : returnPhase
    }

    // MARK: Step 3: edit the finished reel

    /// Every shot from the search, kept or not, newest analysis order (by date).
    var allShots: [MediaItem] { items }

    /// Re-cuts the reel in another style (or length) with the shots that are kept,
    /// opening on the same shot.
    func recut() {
        let chosen = items.filter { included.contains($0.id) }.sorted { $0.date < $1.date }
        if let hook = plan?.segments.first?.item, settings.openingID == nil || settings.openingID != hook.id {
            if !included.contains(hook.id) { included.insert(hook.id) }
            settings.openingID = hook.id
        }
        let pool = chosen.isEmpty ? (plan?.segments.map { $0.item } ?? []) : chosen
        guard let fresh = ReelPlanner.plan(items: pool, settings: settings, placeNames: placeNames) else { return }
        plan = fresh
        planEdited = true
    }

    func editStyle(_ style: ReelStyle) {
        guard settings.style != style else { return }
        selectStyle(style)
        recut()
    }

    func editLength(_ seconds: Int) {
        guard settings.lengthSeconds != seconds else { return }
        settings.lengthSeconds = seconds
        recut()
    }

    /// Title, subtitle, caption, font, colour, look: rewrites the texts, keeps the cut.
    func editTexts() {
        guard var current = plan else { return }
        ReelPlanner.refreshTexts(&current, settings: settings, placeNames: placeNames)
        plan = current
        planEdited = true
    }

    func editPlan(_ change: (inout ReelPlan, ReelSettings, [Date: String]) -> Void) {
        guard var current = plan else { return }
        change(&current, settings, placeNames)
        plan = current
        planEdited = true
    }

    func renderEdits() {
        guard let plan else { return }
        render(plan, fromEditor: true)
    }

    func startOver() {
        work?.cancel()
        reelID = nil
        reelCreated = nil
        outputURL = nil
        plan = nil
        planEdited = false
        items = []
        included = []
        settings.title = ""
        settings.openingID = nil
        settings.subtitle = ""
        phase = .setup
    }

    // MARK: Your reels

    private static func isInLibrary(_ url: URL) -> Bool {
        url.standardizedFileURL.path.hasPrefix(ReelLibrary.root.standardizedFileURL.path)
    }

    func refreshLibrary() {
        savedReels = ReelLibrary.list()
    }

    /// Opens a reel made before, ready to watch and edit.
    func openSaved(_ id: String) {
        work?.cancel()
        errorMessage = nil
        Task {
            var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
            if status == .notDetermined {
                status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
            }
            guard status == .authorized || status == .limited else {
                errorMessage = "TripReel needs access to your photos. Turn it on in Settings > TripReel > Photos."
                return
            }
            guard let restored = ReelLibrary.load(id) else {
                errorMessage = "Couldn't open that reel: its photos may have been deleted."
                return
            }
            reelID = id
            reelCreated = restored.created
            settings = restored.settings
            items = restored.items
            included = restored.included
            placeNames = restored.placeNames
            plan = restored.plan
            outputURL = restored.video
            // No video kept (or shots went missing): it needs rendering again.
            planEdited = restored.video == nil
            returnPhase = .finished
            phase = .finished
        }
    }

    func deleteSaved(_ id: String) {
        if id == reelID {
            reelID = nil
            reelCreated = nil
        }
        if let url = outputURL, url == ReelLibrary.videoURL(id) { outputURL = nil }
        ReelLibrary.delete(id)
        refreshLibrary()
    }

    func saveToPhotos() async -> Bool {
        guard let url = outputURL else { return false }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                _ = PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
            }
            return true
        } catch {
            errorMessage = "Couldn't save: \(error.localizedDescription)"
            return false
        }
    }
}
