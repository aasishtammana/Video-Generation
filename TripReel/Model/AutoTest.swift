import Foundation
import Photos
import UIKit

/// Headless end-to-end run used by CI: launched with `-autotest`, it analyses every photo
/// and video in the library, renders one reel per style into Documents, writes a JSON report
/// and quits. Lets us check real output without a Mac or an iPhone.
enum AutoTest {
    static var isEnabled: Bool {
        ProcessInfo.processInfo.arguments.contains("-autotest")
    }

    @MainActor
    static func run() async {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        var report: [String: Any] = [:]
        var log: [String] = []
        func note(_ line: String) {
            log.append(line)
            print("AUTOTEST: \(line)")
        }

        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        note("photo access: \(status.rawValue)")

        let assets = PhotoLibrary.fetchAssets(from: .distantPast, to: .distantFuture)
        note("assets: \(assets.count)")
        report["assets"] = assets.count

        let started = Date()
        let analysed = await MediaAnalyzer().analyze(assets) { _, _ in }
        let evaluated = ShotSelector.evaluate(analysed.sorted { $0.date < $1.date })
        report["analysisSeconds"] = Date().timeIntervalSince(started)
        report["items"] = evaluated.map { item -> [String: Any] in
            [
                "kind": item.kind == .video ? "video" : "photo",
                "date": ISO8601DateFormatter().string(from: item.date),
                "score": (item.score * 1000).rounded() / 1000,
                "sharpness": (item.sharpness * 100).rounded() / 100,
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
        for style in ReelStyle.allCases {
            var settings = ReelSettings()
            settings.style = style
            settings.lengthSeconds = style.suggestedLength
            settings.showDayLabels = style.suggestsDayLabels
            settings.title = "Zion"
            settings.subtitle = style == .cinematic ? "8,726 FT" : "May 2026"
            settings.look = style == .chill ? .film : (style == .cinematic ? .warm : .natural)
            let places = Dictionary(grouping: kept) { Calendar.current.startOfDay(for: $0.date) }
                .mapValues { _ in "Utah" }
            guard let plan = ReelPlanner.plan(items: kept, settings: settings, placeNames: places) else {
                note("\(style.rawValue): no plan")
                continue
            }
            let url = documents.appendingPathComponent("\(style.rawValue).mp4")
            let renderStart = Date()
            var entry: [String: Any] = [
                "style": style.rawValue,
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
                try await ReelRenderer(plan: plan).render(to: url) { _, _ in }
                entry["renderSeconds"] = Date().timeIntervalSince(renderStart)
                entry["ok"] = true
                note("\(style.rawValue): rendered \(String(format: "%.1f", plan.duration)) s in \(String(format: "%.1f", Date().timeIntervalSince(renderStart))) s")
            } catch {
                entry["ok"] = false
                entry["error"] = error.localizedDescription
                note("\(style.rawValue): FAILED \(error.localizedDescription)")
            }
            styles.append(entry)
        }
        report["styles"] = styles
        report["log"] = log

        if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: documents.appendingPathComponent("autotest.json"))
        }
        try? Data("done".utf8).write(to: documents.appendingPathComponent("autotest.done"))
        note("done")
        exit(0)
    }
}
