import CoreLocation
import Photos
import SwiftUI
import UIKit

/// Drives the whole flow, one step at a time: Trip (pick dates or an album) → Shots → Style →
/// Title → Edit, each with the reel playing live, then the video is made and saved.
@MainActor
final class AppModel: ObservableObject {
    enum Phase: Equatable {
        case setup, analyzing, shots, style, title, edit, rendering, finished
    }

    /// The five steps, in order, for the step bar.
    static let steps: [(phase: Phase, label: String)] = [
        (.setup, "Trip"), (.shots, "Shots"), (.style, "Style"), (.title, "Title"), (.edit, "Edit"),
    ]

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
    /// The cut on screen.
    @Published var plan: ReelPlan? { didSet { planRevision &+= 1 } }
    /// Bumped on every change to the plan.
    @Published var planRevision = 0
    /// The picks changed since the reel was cut: it is cut again on the way to the next step.
    @Published var cutStale = false
    /// The shot selected in the Edit step's strip.
    @Published var slot = 0
    /// Reels made before, newest first.
    @Published var savedReels: [ReelLibrary.Summary] = []
    /// A short message at the bottom of the screen, maybe with an action ("Undo").
    @Published var toast: Toast?
    /// A real frame of each style, with the title on (Style step).
    @Published var styleThumbs: [String: UIImage] = [:]
    /// Asking before leaving a reel with unsaved changes.
    @Published var confirmLeave = false
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false
    /// The plan as saved (nil: never saved); compared with `revision`.
    @Published private(set) var revision = 0
    @Published private(set) var savedRevision = -1
    /// The video on file matches this revision.
    private var videoRevision = -1

    struct Toast: Equatable {
        let id = UUID()
        var text: String
        var action: String? = nil
        static func == (a: Toast, b: Toast) -> Bool { a.id == b.id }
    }
    private var toastAction: (() -> Void)?

    /// Plays the plan at the Style, Title and Edit steps.
    let live = LivePlayer()

    /// The saved reel on screen (nil until it's saved).
    private var reelID: String?
    private var reelCreated: Date?
    private var work: Task<Void, Never>?

    init() {
        live.onReady = { [weak self] status in
            self?.skylineStatus = status
        }
    }

    /// What the skyline check found for the reel on screen.
    @Published var skylineStatus: SkylineStatus = .none

    var keptCount: Int { included.count }

    /// The kept shots, oldest first.
    var kept: [MediaItem] { items.filter { included.contains($0.id) }.sorted { $0.date < $1.date } }

    /// The shot the reel opens with: the one starred, or the best one still included.
    var heroItem: MediaItem? {
        let chosen = kept
        guard !chosen.isEmpty else { return nil }
        if let id = settings.openingID, let picked = chosen.first(where: { $0.id == id }) {
            return picked
        }
        return chosen[ReelPlanner.pickHook(chosen, style: settings.style)]
    }

    /// The trip covers more than one day.
    var multiDay: Bool {
        Set(kept.map { Calendar.current.startOfDay(for: $0.date) }).count > 1
    }

    var hasUnsavedChanges: Bool { plan != nil && revision != savedRevision }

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
            // A fresh reel.
            let source = settings.source
            let start = settings.startDate, end = settings.endDate
            settings = ReelSettings()
            settings.source = source
            settings.startDate = start
            settings.endDate = end
            if case .album(_, let name) = source, !name.isEmpty, topPlace == nil {
                settings.title = name
            } else {
                settings.title = topPlace ?? "Trip"
            }
            settings.subtitle = altitudeSubtitle() ?? dateSubtitle()
            selectStyle(settings.style, force: true)
            resetReel()
            phase = .shots
        }
    }

    /// Forgets the cut and its history (a new trip, or one just opened).
    private func resetReel() {
        reelID = nil
        reelCreated = nil
        outputURL = nil
        plan = nil
        cutStale = false
        slot = 0
        history = []
        future = []
        revision = 0
        savedRevision = -1
        videoRevision = -1
        styleThumbs = [:]
        skylineChecks = [:]
        refreshHistoryFlags()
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

    private func dateSubtitle() -> String {
        let dates = kept.map { $0.date }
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

    // MARK: History (undo / redo)

    private struct Snapshot {
        var plan: ReelPlan?
        var settings: ReelSettings
        var included: Set<String>
        var cutStale: Bool
        var slot: Int
    }

    private var history: [Snapshot] = []
    private var future: [Snapshot] = []
    private var lastCommit: (kind: String, at: Date)? = nil

    private func snapshot() -> Snapshot {
        Snapshot(plan: plan, settings: settings, included: included, cutStale: cutStale, slot: slot)
    }

    private func restore(_ s: Snapshot) {
        plan = s.plan
        settings = s.settings
        included = s.included
        cutStale = s.cutStale
        slot = min(s.slot, max(0, (s.plan?.segments.count ?? 1) - 1))
    }

    private func refreshHistoryFlags() {
        canUndo = !history.isEmpty
        canRedo = !future.isEmpty
    }

    /// Records the state before a change, so it can be undone. Typing in one field is one change.
    private func commit(_ kind: String, _ change: () -> Void) {
        let now = Date()
        let typing = kind.hasPrefix("type:")
        if !(typing && lastCommit?.kind == kind && now.timeIntervalSince(lastCommit?.at ?? .distantPast) < 2.5) {
            history.append(snapshot())
            if history.count > 80 { history.removeFirst() }
        }
        lastCommit = (kind, now)
        future = []
        change()
        revision += 1
        skylineSearch?.cancel()
        refreshHistoryFlags()
    }

    func undo() {
        guard let last = history.popLast() else { return }
        future.append(snapshot())
        restore(last)
        lastCommit = nil
        revision += 1
        refreshHistoryFlags()
        afterPlanChange(at: 0)
        showToast("Undone")
    }

    func redo() {
        guard let next = future.popLast() else { return }
        history.append(snapshot())
        restore(next)
        lastCommit = nil
        revision += 1
        refreshHistoryFlags()
        afterPlanChange(at: 0)
        showToast("Redone")
    }

    // MARK: Toasts

    func showToast(_ text: String, action: String? = nil, run: (() -> Void)? = nil) {
        toastAction = run
        let toast = Toast(text: text, action: action)
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { self.toast = toast }
        Task {
            try? await Task.sleep(nanoseconds: action == nil ? 2_400_000_000 : 5_000_000_000)
            if self.toast == toast {
                withAnimation(.easeOut(duration: 0.25)) { self.toast = nil }
            }
        }
    }

    func runToastAction() {
        let action = toastAction
        toastAction = nil
        withAnimation(.easeOut(duration: 0.2)) { toast = nil }
        action?()
    }

    // MARK: Planning

    /// Switches style and applies its suggested length, labels and grade.
    private func selectStyle(_ style: ReelStyle, force: Bool = false) {
        guard force || settings.style != style else { return }
        settings.style = style
        settings.lengthSeconds = style.suggestedLength
        settings.showDayLabels = style.suggestsDayLabels && multiDay
        settings.look = style.look
        settings.titleMotion = nil
    }

    /// A fresh cut from the kept shots, opening on the same shot as now (unless told otherwise).
    private func recut(keepOpener: Bool = true) {
        let shots = kept
        guard !shots.isEmpty else { return }
        if keepOpener, let hook = plan?.segments.first?.item, settings.openingID == nil, included.contains(hook.id) {
            settings.openingID = hook.id
        }
        plan = ReelPlanner.plan(items: shots, settings: settings, placeNames: placeNames)
        cutStale = false
        slot = 0
    }

    /// Writes the titles and captions again (keeps the cut).
    private func retitle() {
        guard var current = plan else { return }
        ReelPlanner.refreshTexts(&current, settings: settings, placeNames: placeNames)
        plan = current
    }

    var currentMotion: TitleMotion? { settings.motion }

    /// Shows the plan in the live player (Style, Title and Edit steps).
    func afterPlanChange(at t: Double = 0, play: Bool = true, keep: Bool = false) {
        guard let plan, [.style, .title, .edit].contains(phase) else { return }
        live.show(plan, at: t, play: play, keep: keep)
    }

    /// When the title is fully on screen (for stills and while typing the name).
    func titleMoment(_ plan: ReelPlan? = nil) -> Double {
        guard let plan = plan ?? self.plan else { return 0 }
        guard let title = plan.texts.first(where: { if case .title = $0.style { return true }; return false }) else {
            return min(1, plan.duration / 2)
        }
        let n = title.text.count
        let words = title.text.split(whereSeparator: { $0 == " " || $0 == "\n" }).count
        let settle: Double
        if let motion = title.titleMotion {
            settle = motion.settle(letters: n, words: words, beat: plan.beat)
        } else if case .title(.portal) = title.style {
            settle = 0.4
        } else if case .title(.statement) = title.style {
            settle = 0.06 * Double(n) + 1.1
        } else {
            settle = 1
        }
        let latest = max(0, min(title.start + title.duration - 0.2, plan.duration - 0.6))
        return min(max(0, title.start + settle), latest)
    }

    // MARK: Navigation

    func canReach(_ step: Phase) -> Bool {
        switch step {
        case .setup: return true
        case .shots: return !items.isEmpty
        case .style, .title, .edit: return !items.isEmpty && !included.isEmpty
        default: return false
        }
    }

    func go(_ step: Phase) {
        guard canReach(step) else { return }
        let from = phase
        if step == .setup {
            leave()
            return
        }
        if [.style, .title, .edit].contains(step) && (plan == nil || cutStale) {
            let hadPlan = plan != nil
            commit("recut") {
                if !hadPlan { selectStyle(settings.style, force: true) }
                recut(keepOpener: false)
            }
            if hadPlan {
                showToast("Cut again with your new picks", action: "Undo") { [weak self] in self?.undo() }
            } else {
                history = []
                revision = 0
                refreshHistoryFlags()
            }
        }
        phase = step
        if [.style, .title, .edit].contains(step), let plan {
            let at: Double
            switch step {
            case .title: at = titleMoment(plan)
            case .edit: at = plan.segments.indices.contains(slot) ? plan.segments[slot].start : 0
            default: at = 0
            }
            live.show(plan, at: at, play: step != .title, keep: step == .style && (from == .title || from == .edit))
            findSkylineOpener()
            if step == .style { makeStyleThumbs() }
        } else {
            live.pause()
        }
    }

    /// One step back (from Shots, back to the trip).
    func back() {
        switch phase {
        case .shots: leave()
        case .style: go(.shots)
        case .title: go(.style)
        case .edit: go(.title)
        case .finished: go(.edit)
        default: break
        }
    }

    /// Back to the first screen; asks first when there are changes that aren't saved.
    func leave(force: Bool = false) {
        if hasUnsavedChanges && !force {
            confirmLeave = true
            return
        }
        live.stop()
        work?.cancel()
        refreshLibrary()
        phase = .setup
    }

    /// Saves the reel as it is (no video yet) and goes back to the first screen.
    func saveAndLeave() {
        saveDraft()
        leave(force: true)
    }

    // MARK: Step 2: shots

    func toggle(_ item: MediaItem) {
        if included.contains(item.id) {
            included.remove(item.id)
            if settings.openingID == item.id {
                settings.openingID = nil
                settings.openerPicked = false
            }
        } else {
            included.insert(item.id)
        }
        if plan != nil { cutStale = true }
        revision += 1
    }

    /// Opens the reel with this shot (or goes back to automatic if it already does).
    func setOpening(_ item: MediaItem) {
        if settings.openingID == item.id {
            settings.openingID = nil
            settings.openerPicked = false
        } else {
            included.insert(item.id)
            settings.openingID = item.id
            settings.openerPicked = true
        }
        if plan != nil { cutStale = true }
        revision += 1
    }

    // MARK: Step 3: style

    func chooseStyle(_ style: ReelStyle) {
        if settings.style == style {
            afterPlanChange(at: 0)
            return
        }
        commit("style") {
            selectStyle(style)
            recut()
        }
        afterPlanChange(at: 0)
        findSkylineOpener()
    }

    func chooseLength(_ seconds: Int) {
        guard settings.lengthSeconds != seconds else { return }
        commit("length") {
            settings.lengthSeconds = seconds
            recut()
        }
        afterPlanChange(at: 0)
    }

    func chooseLook(_ look: Look) {
        guard settings.look != look else { return }
        commit("look") {
            settings.look = look
            retitle()
        }
        afterPlanChange(keep: true)
    }

    func songIdeas() -> [SongIdea] {
        Songs.ideas(for: settings.style.id, dates: kept.map { $0.date })
    }

    func copySong(_ song: SongIdea) {
        UIPasteboard.general.string = "\(song.title) \(song.artist)"
        Theme.haptic()
        showToast("Copied “\(song.title)”. Search for it when you add music.")
    }

    private var thumbTask: Task<Void, Never>?

    private func thumbKey(_ style: ReelStyle) -> String {
        let opener = settings.openingID ?? plan?.segments.first?.item.id ?? ""
        return "\(style.id)|\(opener)|\(settings.title)|\(settings.subtitle)|\(included.count)"
    }

    func thumb(for style: ReelStyle) -> UIImage? { styleThumbs[thumbKey(style)] }

    /// Renders a real frame of each style (title on screen), one after another.
    func makeStyleThumbs() {
        guard thumbTask == nil else { return }
        thumbTask = Task {
            for style in ReelStyle.all {
                guard phase == .style else { break }
                let key = thumbKey(style)
                if styleThumbs[key] != nil { continue }
                var s = settings
                s.style = style
                s.look = style.look
                s.titleMotion = nil
                s.lengthSeconds = style.suggestedLength
                s.showDayLabels = style.suggestsDayLabels && multiDay
                s.openingID = settings.openingID ?? plan?.segments.first?.item.id
                guard let plan = ReelPlanner.plan(items: kept, settings: s, placeNames: placeNames) else { continue }
                let renderer = ReelRenderer(plan: plan, preview: true)
                if let image = await renderer.poster(at: titleMoment(plan), scale: 0.22) {
                    styleThumbs[key] = UIImage(cgImage: image)
                }
                try? await Task.sleep(nanoseconds: 30_000_000)
            }
            thumbTask = nil
        }
    }

    // MARK: Step 4: title

    func chooseMotion(_ motion: TitleMotion) {
        if currentMotion == motion {
            replayTitle()
            return
        }
        commit("motion") {
            settings.titleMotion = motion == settings.style.ownMotion ? nil : motion
            retitle()
        }
        replayTitle()
        if motion == .skyline { findSkylineOpener() }
    }

    /// Plays the title's entrance from just before it starts.
    func replayTitle() {
        guard let plan else { return }
        let title = plan.texts.first { if case .title = $0.style { return true }; return false }
        live.show(plan, at: max(0, (title?.start ?? 0) - 0.15), play: true)
    }

    private var typingTask: Task<Void, Never>?

    /// Typing in the title, subtitle or caption field.
    func typed(_ field: WritableKeyPath<ReelSettings, String>, _ value: String, kind: String) {
        guard settings[keyPath: field] != value else { return }
        commit("type:\(kind)") { settings[keyPath: field] = value }
        typingTask?.cancel()
        typingTask = Task {
            try? await Task.sleep(nanoseconds: 220_000_000)
            guard !Task.isCancelled else { return }
            retitle()
            if let plan { live.show(plan, at: titleMoment(plan), play: false) }
        }
    }

    func setDayLabels(_ on: Bool) {
        guard settings.showDayLabels != on else { return }
        commit("days") {
            settings.showDayLabels = on
            recut()
        }
        afterPlanChange(at: 0)
    }

    func chooseFont(_ font: TitleFont?) {
        guard settings.titleFont != font else { return }
        commit("font") {
            settings.titleFont = font
            retitle()
        }
        afterPlanChange(at: titleMoment(), play: false)
    }

    func chooseColor(_ color: TitleColor?) {
        guard settings.titleColor != color else { return }
        commit("color") {
            settings.titleColor = color
            retitle()
        }
        afterPlanChange(at: titleMoment(), play: false)
    }

    // MARK: Skyline rise

    private var skylineChecks: [String: Bool] = [:]
    private var skylineSearch: Task<Void, Never>?
    @Published var skylineSearching = false

    /// True when the reel, opened on `id`, has a skyline for the title to rise behind.
    private func skylineFits(_ id: String) async -> Bool {
        var s = settings
        s.openingID = id
        let key = [id, s.style.id, s.title, s.titleFont?.rawValue ?? "-", "\(s.lengthSeconds)",
                   s.titleMotion?.rawValue ?? "-", "\(included.count)"].joined(separator: "|")
        if let known = skylineChecks[key] { return known }
        var ok = false
        if let plan = ReelPlanner.plan(items: kept, settings: s, placeNames: placeNames), plan.segments.first?.item.id == id {
            ok = await ReelRenderer(plan: plan, preview: true).skylineCheck() == .placed
        }
        skylineChecks[key] = ok
        return ok
    }

    /// If the opening shot has no skyline for the title to rise behind, opens on the best shot
    /// that has one (unless the person starred an opener, or asked with `force`). Runs in the
    /// background; any other change while it looks stops it.
    func findSkylineOpener(force: Bool = false) {
        guard let plan, currentMotion == .skyline, !plan.segments.isEmpty else { return }
        if settings.openerPicked && !force { return }
        skylineSearch?.cancel()
        let revision = self.revision
        let hookID = plan.segments[0].item.id
        skylineSearching = force
        skylineSearch = Task {
            defer { if revision == self.revision { skylineSearching = false } }
            if await skylineFits(hookID) { return }
            let candidates = kept.filter { $0.id != hookID }.sorted { $0.score > $1.score }.prefix(14)
            for candidate in candidates {
                guard !Task.isCancelled, self.revision == revision else { return }
                if await skylineFits(candidate.id) {
                    guard !Task.isCancelled, self.revision == revision else { return }
                    settings.openingID = candidate.id
                    settings.openerPicked = false
                    recut(keepOpener: false)
                    self.revision += 1
                    afterPlanChange(at: phase == .title ? titleMoment() : 0, play: phase != .title)
                    showToast("Opening on a shot with open sky, so the title rises behind the ridge")
                    return
                }
            }
            if force && self.revision == revision {
                showToast("No shot in this trip has a clear skyline, so the title blurs in instead.")
            }
        }
    }

    // MARK: Step 5: edit

    func selectSlot(_ k: Int) {
        guard let plan, plan.segments.indices.contains(k) else { return }
        slot = k
        let s = plan.segments[k]
        live.seek(s.start + min(0.35, s.duration / 3))
    }

    private func editAndShow(_ kind: String, slot target: Int, _ change: (inout ReelPlan) -> Void) {
        guard plan != nil else { return }
        commit(kind) {
            if var current = plan {
                change(&current)
                plan = current
            }
        }
        guard let plan else { return }
        slot = min(max(0, target), plan.segments.count - 1)
        let s = plan.segments[slot]
        afterPlanChange(at: max(0, s.start - 0.4))
    }

    func moveSlot(from: Int, to: Int) {
        editAndShow("move", slot: to) { plan in
            ReelPlanner.move(&plan, from: from, to: to, settings: settings, placeNames: placeNames)
        }
    }

    func removeSlot(_ i: Int) {
        guard let count = plan?.segments.count, count > 1 else { return }
        editAndShow("remove", slot: min(i, count - 2)) { plan in
            ReelPlanner.remove(&plan, slot: i, settings: settings, placeNames: placeNames)
        }
        showToast("Shot removed", action: "Undo") { [weak self] in self?.undo() }
    }

    func resizeSlot(_ i: Int, beats: Int) {
        editAndShow("resize", slot: i) { plan in
            ReelPlanner.resize(&plan, slot: i, beats: beats, settings: settings, placeNames: placeNames)
        }
    }

    func trimSlot(_ i: Int, sourceStart: Double) {
        editAndShow("trim", slot: i) { plan in
            ReelPlanner.trim(&plan, slot: i, sourceStart: sourceStart)
        }
    }

    func replaceSlot(_ i: Int, with item: MediaItem) {
        editAndShow("replace", slot: i) { plan in
            included.insert(item.id)
            ReelPlanner.replace(&plan, slot: i, with: item, settings: settings, placeNames: placeNames)
        }
    }

    func shuffle() {
        commit("shuffle") {
            settings.seed &+= 1
            recut()
        }
        afterPlanChange(at: 0)
    }

    // MARK: Saving and the video

    /// Saves the reel to Your reels without a video (the video is made with "Make video").
    func saveDraft() {
        guard let plan else { return }
        let id = reelID ?? UUID().uuidString
        reelID = id
        if reelCreated == nil { reelCreated = Date() }
        // An older video no longer matches.
        if videoRevision != revision {
            try? FileManager.default.removeItem(at: ReelLibrary.videoURL(id))
            if let url = outputURL, url == ReelLibrary.videoURL(id) { outputURL = nil }
        }
        let created = reelCreated
        let settings = self.settings, items = self.items, included = self.included, places = placeNames
        Task {
            let cover = await ReelRenderer(plan: plan, preview: true).poster(at: titleMoment(plan), scale: 0.33)
            ReelLibrary.save(id: id, created: created, plan: plan, settings: settings, items: items,
                             included: included, placeNames: places,
                             video: videoRevision == revision ? outputURL : nil, cover: cover)
            refreshLibrary()
        }
        savedRevision = revision
        showToast("Saved to Your reels")
    }

    /// Renders the video file (1080 x 1920) and keeps it with the reel.
    func makeVideo() {
        guard let plan else { return }
        if videoRevision == revision, outputURL != nil {
            live.pause()
            phase = .finished
            return
        }
        work?.cancel()
        errorMessage = nil
        live.pause()
        let previous = outputURL
        livePreview = nil
        phase = .rendering
        progress = 0
        progressText = "Making your \(Int(plan.duration.rounded())) s video"
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("TripReel-\(UUID().uuidString.prefix(8)).mp4")
        let revision = self.revision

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
                videoRevision = revision
                savedRevision = revision
                refreshLibrary()
                phase = .finished
            } catch is CancellationError {
                phase = .edit
                afterPlanChange(at: 0, play: false)
            } catch {
                errorMessage = error.localizedDescription
                phase = .edit
                afterPlanChange(at: 0, play: false)
            }
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }

    /// The video on file shows the reel as it is now.
    var videoIsCurrent: Bool { outputURL != nil && videoRevision == revision }

    func cancel() {
        work?.cancel()
        UIApplication.shared.isIdleTimerDisabled = false
        if phase == .analyzing {
            phase = .setup
        }
    }

    func startOver() {
        leave()
    }

    // MARK: Your reels

    private static func isInLibrary(_ url: URL) -> Bool {
        url.standardizedFileURL.path.hasPrefix(ReelLibrary.root.standardizedFileURL.path)
    }

    func refreshLibrary() {
        savedReels = ReelLibrary.list()
    }

    /// Opens a reel made before: its video if it has one, else straight into editing.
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
            resetReel()
            reelID = id
            reelCreated = restored.created
            settings = restored.settings
            items = restored.items
            included = restored.included
            placeNames = restored.placeNames
            plan = restored.plan
            outputURL = restored.video
            savedRevision = 0
            videoRevision = restored.video != nil ? 0 : -1
            if restored.missingShots > 0 {
                showToast("\(restored.missingShots) shot\(restored.missingShots == 1 ? " is" : "s are") no longer in your photos")
            }
            if restored.video != nil {
                phase = .finished
            } else {
                go(.edit)
            }
        }
    }

    func deleteSaved(_ id: String) {
        if id == reelID {
            reelID = nil
            reelCreated = nil
            savedRevision = -1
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
