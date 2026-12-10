import AVFoundation
import CoreImage
import Foundation
import Photos
import UIKit
import os

/// Headless end-to-end run used by CI: launched with `-autotest`, it analyses every photo
/// and video in the library, renders one reel per style into Documents, writes a JSON report
/// and quits. Lets us check real output without a Mac or an iPhone.
enum AutoTest {
    static var isEnabled: Bool {
        ProcessInfo.processInfo.arguments.contains("-autotest")
    }

    /// Set while an autotest is running; `trace` writes into it.
    nonisolated(unsafe) static var recorder: Recorder?

    /// Detailed step logging, only active during an autotest.
    static func trace(_ line: @autoclosure () -> String) {
        recorder?.note(line())
    }

    @MainActor
    static func run(model: AppModel) async {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        var report: [String: Any] = [:]
        let recorder = Recorder(url: documents.appendingPathComponent("progress.txt"))
        AutoTest.recorder = recorder
        func note(_ line: String) { recorder.note(line) }
        note("started")
        let heartbeat = Heartbeat(url: documents.appendingPathComponent("heartbeat.txt"))
        heartbeat.start()

        var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        note("photo access before asking: \(status.rawValue)")
        if status == .notDetermined {
            // Ask, but don't wait forever if a permission alert is sitting there unanswered.
            status = await withCheckedContinuation { (continuation: CheckedContinuation<PHAuthorizationStatus, Never>) in
                let once = OnceFlag()
                PHPhotoLibrary.requestAuthorization(for: .readWrite) { result in
                    if once.claim() { continuation.resume(returning: result) }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 75) {
                    if once.claim() {
                        continuation.resume(returning: PHPhotoLibrary.authorizationStatus(for: .readWrite))
                    }
                }
            }
            // The alert can be answered after the callback gave up: keep looking for a while.
            var waited = 0
            while status == .notDetermined && waited < 60 {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                waited += 2
                status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
            }
        }
        note("photo access: \(status.rawValue)")

        // The fake trip (ci/make_test_media.py) is 1-3 May 2026; this leaves out the
        // simulator's own sample photos, as picking trip dates would on a phone.
        var tripStart = DateComponents(calendar: Calendar.current, year: 2026, month: 4, day: 28).date ?? .distantPast
        var tripEnd = DateComponents(calendar: Calendar.current, year: 2026, month: 5, day: 8).date ?? .distantFuture
        if ProcessInfo.processInfo.environment["AUTOTEST_ALL_DATES"] != nil {
            tripStart = .distantPast
            tripEnd = .distantFuture
        }
        let assets = PhotoLibrary.fetchAssets(from: tripStart, to: tripEnd)
        note("assets: \(assets.count)")
        report["assets"] = assets.count

        let started = Date()
        let analysed = await MediaAnalyzer().analyze(assets) { done, total in
            if done % 5 == 0 || done == total {
                recorder.note("analysed \(done)/\(total)")
            }
        }
        let evaluated = ShotSelector.evaluate(analysed.sorted { $0.date < $1.date })
        report["analysisSeconds"] = Date().timeIntervalSince(started)
        report["items"] = evaluated.map { item -> [String: Any] in
            [
                "kind": item.kind == .video ? "video" : "photo",
                "date": ISO8601DateFormatter().string(from: item.date),
                "score": (item.score * 1000).rounded() / 1000,
                "sharpness": (item.sharpness * 100).rounded() / 100,
                "detail": (item.detail * 100).rounded() / 100,
                "brightness": (item.brightness * 100).rounded() / 100,
                "aesthetics": item.aesthetics ?? -9,
                "faces": item.faceCount,
                "subject": item.subjectBox.map { "\(Int($0.minX * 100)),\(Int($0.minY * 100)),\(Int($0.width * 100)),\(Int($0.height * 100))" } ?? "",
                "reject": item.rejectReason ?? "",
                "w": item.asset.pixelWidth,
                "h": item.asset.pixelHeight,
                "duration": item.duration,
            ]
        }
        let kept = evaluated.filter { $0.rejectReason == nil }
        note("kept \(kept.count) of \(evaluated.count)")

        var styles: [[String: Any]] = []
        func flush() {
            report["styles"] = styles
            report["log"] = recorder.lines
            if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: documents.appendingPathComponent("autotest.json"))
            }
        }
        flush()
        // Only some styles when the CI asks for a quick run.
        let only = ProcessInfo.processInfo.environment["SIMCTL_CHILD_AUTOTEST_STYLES"]
            ?? ProcessInfo.processInfo.environment["AUTOTEST_STYLES"]
        let wanted = only.map { Set($0.split(separator: ",").map(String.init)) }
        var firstPlan: (plan: ReelPlan, settings: ReelSettings, places: [Date: String])? = nil
        for style in ReelStyle.all where wanted?.contains(style.id) ?? true {
            var settings = ReelSettings()
            settings.style = style
            settings.lengthSeconds = min(style.suggestedLength, 12)
            settings.showDayLabels = style.suggestsDayLabels
            settings.title = "Zion"
            settings.subtitle = style.id == "cinematic" ? "8,726 FT" : (style.id == "goodvibes" ? "no signal," : "May 2026")
            settings.look = style.look
            let places = Dictionary(grouping: kept) { Calendar.current.startOfDay(for: $0.date) }
                .mapValues { _ in "Utah" }
            guard let plan = ReelPlanner.plan(items: kept, settings: settings, placeNames: places) else {
                note("\(style.id): no plan")
                continue
            }
            if firstPlan == nil { firstPlan = (plan, settings, places) }
            let url = documents.appendingPathComponent("\(style.id).mp4")
            let renderStart = Date()
            var entry: [String: Any] = [
                "style": style.id,
                "duration": plan.duration,
                "segments": plan.segments.map { segment -> String in
                    let kind = segment.item.kind == .video ? "V" : "P"
                    return String(format: "%@ %.2f+%.2f %@ %@%@", kind, segment.start, segment.duration,
                                  "\(segment.transitionIn)", "\(segment.motion)",
                                  segment.item.kind == .video ? " \(segment.speed) src=\(String(format: "%.2f", segment.sourceStart))" : "")
                },
                "texts": plan.texts.map { "\($0.style) \($0.text) @\(String(format: "%.2f", $0.start))+\(String(format: "%.2f", $0.duration)) behind=\($0.behindSubject)" },
            ]
            do {
                note("\(style.id): rendering \(plan.segments.count) shots, \(String(format: "%.1f", plan.duration)) s")
                var lastLogged = -1
                let renderer = ReelRenderer(plan: plan)
                defer {
                    entry["timings"] = renderer.timings.mapValues { ($0 * 10).rounded() / 10 }
                }
                try await renderer.render(to: url) { value, _ in
                    let percent = Int(value * 10)
                    if percent != lastLogged {
                        lastLogged = percent
                        recorder.note("\(style.id): \(percent * 10)%")
                    }
                }
                entry["renderSeconds"] = Date().timeIntervalSince(renderStart)
                entry["ok"] = true
                note("\(style.id): rendered \(String(format: "%.1f", plan.duration)) s in \(String(format: "%.1f", Date().timeIntervalSince(renderStart))) s")
            } catch {
                entry["ok"] = false
                entry["error"] = error.localizedDescription
                note("\(style.id): FAILED \(error.localizedDescription)")
            }
            styles.append(entry)
            flush()
            try? Data().write(to: documents.appendingPathComponent("\(style.id).finished"))
        }
        flush()
        if let first = firstPlan {
            await checkEditing(first.plan, settings: first.settings, places: first.places, documents: documents)
            await checkSkyline(kept, places: first.places, documents: documents)
            model.plan = first.plan
            model.settings = first.settings
            // Your reels: save the first one, read it back, and show it on the first screen.
            let rendered = documents.appendingPathComponent("\(first.settings.style.id).mp4")
            let copy = FileManager.default.temporaryDirectory.appendingPathComponent("autotest-copy.mp4")
            try? FileManager.default.removeItem(at: copy)
            try? FileManager.default.copyItem(at: rendered, to: copy)
            ReelLibrary.delete("autotest")
            ReelLibrary.save(id: "autotest", created: nil, plan: first.plan, settings: first.settings, items: kept,
                             included: Set(kept.map { $0.id }), placeNames: first.places, video: copy)
            if let back = ReelLibrary.load("autotest") {
                note("library: saved and read back \(back.plan.segments.count) shots, \(back.items.count) items, video \(back.video != nil)")
            } else {
                note("library: FAILED to read the saved reel back")
            }
            model.refreshLibrary()
        }
        let firstReel = styles.first { ($0["ok"] as? Bool) == true }
            .flatMap { $0["style"] as? String }
            .map { documents.appendingPathComponent("\($0).mp4") }
        await snapshotScreens(model: model, items: evaluated, reel: firstReel, documents: documents)
        heartbeat.stop()
        try? Data("done".utf8).write(to: documents.appendingPathComponent("autotest.done"))
        note("done")
        exit(0)
    }
}

extension AutoTest {
    /// Exercises the editor's operations on a real plan and saves frames of the result.
    @MainActor
    static func checkEditing(_ original: ReelPlan, settings original_settings: ReelSettings,
                             places: [Date: String], documents: URL) async {
        func describe(_ plan: ReelPlan) -> String {
            plan.segments.map { String($0.item.id.prefix(4)) + String(format: "/%.2f", $0.duration) }.joined(separator: " ")
        }
        func save(_ image: CGImage?, _ name: String) {
            guard let image else { trace("edit: \(name) has no frame"); return }
            try? UIImage(cgImage: image).jpegData(compressionQuality: 0.85)?
                .write(to: documents.appendingPathComponent("edit_\(name).jpg"))
        }
        var plan = original
        var settings = original_settings
        trace("edit: before \(describe(plan)) total \(String(format: "%.2f", plan.duration))")
        let clock = Date()
        save(await ReelRenderer(plan: plan).poster(at: 2.2, scale: 0.5), "0_before")
        trace("edit: poster in \(String(format: "%.2f", Date().timeIntervalSince(clock))) s")
        if plan.segments.count > 2 {
            ReelPlanner.move(&plan, from: 1, to: 2, settings: settings, placeNames: places)
            ReelPlanner.resize(&plan, slot: 1, beats: 1, settings: settings, placeNames: places)
        }
        settings.title = "Angels Landing"
        settings.titleFont = .script
        settings.titleColor = .sun
        settings.look = .moody
        ReelPlanner.refreshTexts(&plan, settings: settings, placeNames: places)
        trace("edit: after \(describe(plan)) total \(String(format: "%.2f", plan.duration))")
        trace("edit: texts \(plan.texts.map { "\($0.style) \($0.text)" })")
        save(await ReelRenderer(plan: plan).poster(at: 2.2, scale: 0.5), "1_font_colour")
        if plan.segments.count > 1 {
            let mid = plan.segments[1].start + plan.segments[1].duration / 2
            save(await ReelRenderer(plan: plan).poster(at: mid, scale: 0.5), "2_moved_shot")
        }
        settings.titleFont = .futura
        settings.titleColor = nil
        ReelPlanner.refreshTexts(&plan, settings: settings, placeNames: places)
        save(await ReelRenderer(plan: plan).poster(at: 2.2, scale: 0.5), "3_futura")
    }

    /// The Cinematic title behind the skyline, on the photos with the most sky: one frame each.
    @MainActor
    static func checkSkyline(_ kept: [MediaItem], places: [Date: String], documents: URL) async {
        // Scored on the CPU and off the main thread: a GPU read-back per photo on the
        // main thread stalled the simulator for minutes.
        var scored: [(item: MediaItem, sky: Double)] = []
        for (n, item) in kept.filter({ $0.kind == .photo }).prefix(16).enumerated() {
            guard let cg = await PhotoLoader.image(for: item.asset, side: 640, fast: true) else { continue }
            let fraction = await Task.detached(priority: .userInitiated) { () -> Double? in
                let w = min(Double(cg.width), Double(cg.height) * 9 / 16), h = w * 16 / 9
                let crop = CGRect(x: (Double(cg.width) - w) / 2, y: (Double(cg.height) - h) / 2, width: w, height: h)
                guard let cropped = cg.cropping(to: crop.integral) else { return nil }
                let sw = SkyMask.analysisWidth, sh = Int((Double(sw) * h / w).rounded())
                var pixels = [UInt8](repeating: 0, count: sw * sh * 4)
                let drawn = pixels.withUnsafeMutableBytes { raw -> Bool in
                    guard let ctx = CGContext(data: raw.baseAddress, width: sw, height: sh, bitsPerComponent: 8,
                                              bytesPerRow: sw * 4, space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
                    ctx.interpolationQuality = .medium
                    ctx.draw(cropped, in: CGRect(x: 0, y: 0, width: sw, height: sh))
                    return true
                }
                guard drawn else { return nil }
                return SkyMask.compute(rgba: pixels, width: sw, height: sh).fraction
            }.value
            guard let fraction else { continue }
            trace("skyline check: photo \(n) sky \(String(format: "%.2f", fraction))")
            scored.append((item, fraction))
        }
        let picks = scored.filter { $0.sky > 0.18 && $0.sky < 0.7 }.sorted { $0.sky > $1.sky }.prefix(4)
        trace("skyline check: \(scored.count) photos looked at, \(picks.count) with a good sky")
        for (n, pick) in picks.enumerated() {
            var settings = ReelSettings()
            settings.style = .cinematic
            settings.lengthSeconds = 10
            settings.title = "Zion"
            settings.subtitle = "8,726 FT"
            settings.look = .warm
            settings.openingID = pick.item.id
            guard let plan = ReelPlanner.plan(items: kept, settings: settings, placeNames: places) else { continue }
            let title = plan.texts.first { if case .title = $0.style { return true } else { return false } }
            let t = (title?.start ?? 1) + 1.8
            trace("skyline check \(n): sky \(String(format: "%.2f", pick.sky)), frame at \(String(format: "%.2f", t)) s")
            if let frame = await ReelRenderer(plan: plan).poster(at: t, scale: 0.5) {
                try? UIImage(cgImage: frame).jpegData(compressionQuality: 0.88)?
                    .write(to: documents.appendingPathComponent("skyline_\(n).jpg"))
            }
        }
    }

    /// Puts the real app into each phase and saves a picture of every screen, so the
    /// design can be checked from CI. The Review screen is also taken in one tall picture.
    @MainActor
    static func snapshotScreens(model: AppModel, items: [MediaItem], reel: URL?, documents: URL) async {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first,
              let window = scene.windows.first(where: { $0.isKeyWindow }) ?? scene.windows.first else {
            trace("ui: no window")
            return
        }
        func pause(_ seconds: Double) async {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
        }
        func capture(_ name: String, height: CGFloat? = nil) async {
            await pause(2.0)
            let original = window.frame
            if let height {
                window.frame = CGRect(x: 0, y: 0, width: original.width, height: height)
                window.layoutIfNeeded()
                await pause(2.0)
            }
            let format = UIGraphicsImageRendererFormat()
            format.scale = 2
            let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            try? image.jpegData(compressionQuality: 0.82)?.write(to: documents.appendingPathComponent("ui_\(name).jpg"))
            if height != nil {
                window.frame = original
                window.layoutIfNeeded()
            }
            trace("ui: \(name)")
        }

        model.phase = .setup
        await capture("1_setup")

        model.settings.title = "Zion"
        model.settings.subtitle = "May 2026"
        model.progress = 0.62
        model.progressText = "Looking at 32 of 52"
        model.phase = .analyzing
        await capture("2_analyzing")

        model.items = items
        model.included = Set(items.filter { $0.rejectReason == nil }.map { $0.id })
        model.phase = .shots
        await capture("3_shots")
        if let plan = ReelPlanner.plan(items: items.filter { $0.rejectReason == nil }, settings: model.settings,
                                       placeNames: [:]) {
            model.plan = plan
            model.go(.style)
            await pause(4)
            await capture("3_style", height: 3000)
            model.go(.title)
            await pause(4)
            await capture("3_title", height: 2400)
        }

        if let reel {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: reel))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 540, height: 960)
            if let frame = try? await generator.image(at: CMTime(seconds: 2.5, preferredTimescale: 600)).image {
                model.livePreview = UIImage(cgImage: frame)
            }
        }
        model.progress = 0.41
        model.progressText = "Rendering"
        model.phase = .rendering
        await capture("4_rendering")

        if let reel {
            model.outputURL = reel
            model.phase = .finished
            await capture("5_preview")
            if model.plan != nil {
                model.go(.edit)
                await pause(4)
                await capture("6_editor")
            }
        }

        // The album picker.
        let albums = PhotoLibrary.albums()
        trace("ui: \(albums.count) albums")
        if let album = albums.first {
            model.albums = albums
            model.settings.source = .album(id: album.id, title: album.title)
            model.phase = .setup
            await capture("7_albums")
            model.settings.source = .dates
        }
    }
}

/// Thread-safe progress log for the autotest: system log + a file CI can read mid-run.
final class Recorder: @unchecked Sendable {
    private let url: URL
    private let lock = NSLock()
    private var log: [String] = []
    private let start = Date()
    private let logger = Logger(subsystem: "com.tripreel.app", category: "autotest")

    init(url: URL) {
        self.url = url
    }

    var lines: [String] {
        lock.lock()
        defer { lock.unlock() }
        return log
    }

    func note(_ line: String) {
        let stamped = String(format: "%.1f ", Date().timeIntervalSince(start)) + line
        logger.notice("AUTOTEST \(stamped, privacy: .public)")
        print("AUTOTEST: \(stamped)")
        lock.lock()
        log.append(stamped)
        let text = log.joined(separator: "\n")
        lock.unlock()
        try? Data(text.utf8).write(to: url)
    }
}

/// Every few seconds: is the main thread answering, and how much memory are we using?
/// Written to its own file so CI can tell a hang from slow progress.
final class Heartbeat: @unchecked Sendable {
    private let url: URL
    private let queue = DispatchQueue(label: "com.tripreel.heartbeat")
    private var timer: DispatchSourceTimer?
    private let lock = NSLock()
    private var pingSent: Date?
    private let began = Date()

    init(url: URL) {
        self.url = url
    }

    func start() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 2, repeating: 5)
        timer.setEventHandler { [weak self] in self?.beat() }
        timer.resume()
        self.timer = timer
    }

    func stop() {
        timer?.cancel()
        timer = nil
    }

    private func beat() {
        let now = Date()
        lock.lock()
        let waiting = pingSent.map { now.timeIntervalSince($0) } ?? 0
        if pingSent == nil {
            pingSent = now
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.lock.lock()
                self.pingSent = nil
                self.lock.unlock()
            }
        }
        lock.unlock()
        let line = String(format: "%.0f s: main thread lag %.1f s, memory %.0f MB, vision %@",
                          now.timeIntervalSince(began), waiting, Self.memoryMB(),
                          VisionRunner.isUnavailable ? "off" : "on")
        try? Data((line + "\n").utf8).write(to: url)
    }

    static func memoryMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : -1
    }
}
