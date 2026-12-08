import Foundation
import CoreGraphics

/// Turns the chosen shots into a timed edit: which shot plays when, for how long,
/// how it moves, and how it hands over to the next one. All cuts land on a beat grid.
enum ReelPlanner {

    /// - Parameters:
    ///   - items: shots the user kept, sorted by date.
    ///   - placeNames: optional place name for each day (keyed by start of day).
    static func plan(items: [MediaItem], settings: ReelSettings, placeNames: [Date: String]) -> ReelPlan? {
        guard !items.isEmpty else { return nil }
        var rng = SeededRandom(seed: settings.seed)
        let params = settings.vibe.params
        let beat = params.beat
        let calendar = Calendar.current

        let totalBeats = max(8, Int((Double(settings.lengthSeconds) / beat).rounded()))
        let hookBeats = settings.vibe == .chill ? 5 : 4
        let outroBeats = settings.vibe == .chill ? 6 : 4

        // 1. Hook (best shot, shown first under the title) and closing shot.
        var pool = items
        let hookIndex = pickHook(pool)
        let hook = pool.remove(at: hookIndex)
        var outro: MediaItem? = nil
        if pool.count >= 2 {
            let tailStart = Int(Double(pool.count) * 0.7)
            let tail = pool[tailStart...]
            if let best = tail.indices.max(by: { pool[$0].score < pool[$1].score }) {
                outro = pool.remove(at: best)
            }
        }

        // 2. Body: how many shots fit, spread over the days and through each day.
        let bodyBeats = max(0, totalBeats - hookBeats - (outro == nil ? 0 : outroBeats))
        let videoShare = pool.isEmpty ? 0 : Double(pool.filter { $0.kind == .video }.count) / Double(pool.count)
        let averageBeats = max(1.0, ((1 - videoShare) * mean(params.photoBeats) + videoShare * mean(params.videoBeats))
                               * (1 - params.burstChance * 0.35))
        let wanted = max(0, Int((Double(bodyBeats) / averageBeats).rounded()))
        var body = choose(from: pool, count: wanted)
        body.sort { $0.date < $1.date }

        // 3. Beats per shot.
        var beats: [Int] = body.map { item in
            let options = item.kind == .video ? params.videoBeats : params.photoBeats
            return options[Int(rng.unit() * Double(options.count)) % options.count]
        }
        var burst = [Bool](repeating: false, count: body.count)
        if params.burstChance > 0 {
            var i = 0
            while i < body.count {
                let runLength = photoRun(body, from: i)
                if runLength >= 3 && rng.unit() < params.burstChance {
                    let length = min(runLength, 3 + Int(rng.unit() * 2))
                    for k in i..<(i + length) {
                        beats[k] = 1
                        burst[k] = true
                    }
                    i += length
                } else {
                    i += 1
                }
            }
        }
        fit(&beats, &body, &burst, target: bodyBeats, beat: beat, vibe: settings.vibe)

        // 4. Lay out segments.
        var segments: [Segment] = []
        var cursor = 0.0
        func makeSegment(_ item: MediaItem, beats count: Int, isBurst: Bool) -> Segment {
            let duration = Double(count) * beat
            let segment = Segment(item: item, start: cursor, duration: duration,
                                  motion: .zoomIn, transitionIn: .cut, isBurst: isBurst)
            cursor += duration
            return segment
        }

        var hookSegment = makeSegment(hook, beats: hookBeats, isBurst: false)
        hookSegment.motion = hook.kind == .photo && parallaxEligible(hook) ? .parallax : .zoomOut
        segments.append(hookSegment)
        for (i, item) in body.enumerated() {
            segments.append(makeSegment(item, beats: beats[i], isBurst: burst[i]))
        }
        if let outro = outro {
            var outroSegment = makeSegment(outro, beats: outroBeats, isBurst: false)
            outroSegment.motion = .zoomIn
            segments.append(outroSegment)
        }

        // 5. Motion, speed and transitions.
        let multiDay = Set(segments.map { calendar.startOfDay(for: $0.item.date) }).count > 1
        var lastTransition: TransitionKind = .cut
        for i in segments.indices {
            var segment = segments[i]
            if i > 0 {
                segment.motion = (i == segments.count - 1 && outro != nil) ? .zoomIn : chooseMotion(segment, &rng)
            }
            if segment.item.kind == .video {
                configureVideo(&segment, params: params, rng: &rng)
            }
            if i > 0 {
                let previous = segments[i - 1]
                var transition: TransitionKind
                let newDay = calendar.startOfDay(for: previous.item.date) != calendar.startOfDay(for: segment.item.date)
                if i == 1 {
                    transition = settings.vibe == .chill ? .dissolve : .zoomPunch
                } else if segment.isBurst && previous.isBurst {
                    transition = .cut
                } else if i == segments.count - 1 && outro != nil {
                    transition = settings.vibe == .chill ? .dissolve : .whip(.up)
                } else if newDay && multiDay {
                    transition = rng.unit() < 0.5 ? .flash : .whip(.left)
                } else {
                    transition = rng.pick(params.transitions)
                    var attempts = 0
                    while transition != .cut && transition == lastTransition && attempts < 4 {
                        transition = rng.pick(params.transitions)
                        attempts += 1
                    }
                }
                // Too long for the shots around it? Fall back to something snappier.
                let room = min(previous.duration, segment.duration) * 0.8
                if transition.duration > room {
                    transition = room >= TransitionKind.glitch.duration ? .glitch : .cut
                }
                segment.transitionIn = transition
                if transition != .cut { lastTransition = transition }
            }
            segments[i] = segment
        }

        // 6. Text.
        var texts: [TextOverlay] = []
        let hookDuration = segments[0].duration
        let title = settings.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let subtitle = settings.subtitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty {
            texts.append(TextOverlay(text: title.uppercased(), style: .title,
                                     start: 0.15, duration: hookDuration - 0.1))
        }
        if !subtitle.isEmpty {
            texts.append(TextOverlay(text: subtitle.uppercased(), style: .subtitle,
                                     start: 0.45, duration: hookDuration - 0.4))
        }
        if settings.showDayLabels && multiDay {
            let days = Array(Set(segments.dropFirst().map { calendar.startOfDay(for: $0.item.date) })).sorted()
            var shownDays = Set<Date>()
            for i in 1..<segments.count {
                let day = calendar.startOfDay(for: segments[i].item.date)
                guard !shownDays.contains(day), let number = days.firstIndex(of: day) else { continue }
                if i == segments.count - 1 && outro != nil { continue }
                shownDays.insert(day)
                var label = "DAY \(number + 1)"
                if let place = placeNames[day], !place.isEmpty {
                    label += "  ·  " + place.uppercased()
                }
                let available = (i + 1 < segments.count ? segments[i + 1].end : segments[i].end) - segments[i].start
                texts.append(TextOverlay(text: label, style: .chapter,
                                         start: segments[i].start + 0.08,
                                         duration: min(2.0, max(0.9, available - 0.1))))
            }
        }

        return ReelPlan(segments: segments, texts: texts, duration: cursor, beat: beat,
                        look: settings.look, beatBumps: params.beatBumps)
    }

    // MARK: - Choosing shots

    /// Index of the shot the reel opens with.
    static func pickHook(_ items: [MediaItem]) -> Int {
        var best = 0
        for i in items.indices where items[i].score > items[best].score {
            best = i
        }
        // Prefer a strong video for the hook: movement grabs attention.
        if let video = items.indices.filter({ items[$0].kind == .video && items[$0].duration >= 2.5 })
            .max(by: { items[$0].score < items[$1].score }),
           items[video].score > items[best].score - 0.08 {
            return video
        }
        return best
    }

    /// Picks `count` shots: every day gets a share, and within a day the best shot
    /// from each stretch of time, so the story covers the whole trip.
    private static func choose(from pool: [MediaItem], count: Int) -> [MediaItem] {
        guard count < pool.count else { return pool }
        guard count > 0 else { return [] }
        let calendar = Calendar.current
        var byDay: [Date: [MediaItem]] = [:]
        for item in pool {
            byDay[calendar.startOfDay(for: item.date), default: []].append(item)
        }
        let days = byDay.keys.sorted()
        var quotas = days.map { day -> Int in
            max(1, Int((Double(count) * Double(byDay[day]!.count) / Double(pool.count)).rounded()))
        }
        // Make the quotas add up to `count`.
        while quotas.reduce(0, +) > count, let i = quotas.indices.max(by: { quotas[$0] < quotas[$1] }), quotas[i] > 1 {
            quotas[i] -= 1
        }
        while quotas.reduce(0, +) < count {
            guard let i = days.indices.filter({ quotas[$0] < byDay[days[$0]]!.count })
                .max(by: { Double(byDay[days[$0]]!.count) / Double(quotas[$0]) < Double(byDay[days[$1]]!.count) / Double(quotas[$1]) })
            else { break }
            quotas[i] += 1
        }

        var chosen: [MediaItem] = []
        for (d, day) in days.enumerated() {
            let dayItems = byDay[day]!.sorted { $0.date < $1.date }
            let quota = min(quotas[d], dayItems.count)
            guard quota > 0 else { continue }
            for b in 0..<quota {
                let lower = dayItems.count * b / quota
                let upper = max(lower + 1, dayItems.count * (b + 1) / quota)
                if let best = dayItems[lower..<upper].max(by: { $0.score < $1.score }) {
                    chosen.append(best)
                }
            }
        }
        return chosen
    }

    private static func photoRun(_ items: [MediaItem], from start: Int) -> Int {
        var length = 0
        var i = start
        while i < items.count && items[i].kind == .photo {
            length += 1
            i += 1
        }
        return length
    }

    /// Adjusts beat counts so the body lasts exactly `target` beats (or as close as the clips allow).
    private static func fit(_ beats: inout [Int], _ body: inout [MediaItem], _ burst: inout [Bool],
                            target: Int, beat: Double, vibe: Vibe) {
        let photoMin = vibe == .hype ? 1 : 2
        func minBeats(_ i: Int) -> Int { burst[i] ? 1 : (body[i].kind == .video ? 2 : photoMin) }
        func maxBeats(_ i: Int) -> Int {
            if body[i].kind == .video {
                // Never stretch a clip below half speed.
                return max(minBeats(i), min(12, Int(body[i].duration / (beat * 0.5))))
            }
            return burst[i] ? 2 : 6
        }

        var total = beats.reduce(0, +)
        var guardCount = 0
        while total > target && !beats.isEmpty && guardCount < 1000 {
            guardCount += 1
            if let i = beats.indices.filter({ beats[$0] > minBeats($0) }).max(by: { beats[$0] < beats[$1] }),
               total - target < beats.count {
                beats[i] -= 1
                total -= 1
            } else if let drop = body.indices.min(by: { body[$0].score < body[$1].score }) {
                total -= beats[drop]
                beats.remove(at: drop)
                body.remove(at: drop)
                burst.remove(at: drop)
            }
        }
        guardCount = 0
        while total < target && !beats.isEmpty && guardCount < 1000 {
            guardCount += 1
            // Grow videos first, then the photos that are shortest relative to their limit.
            let candidates = beats.indices.filter { beats[$0] < maxBeats($0) }
            guard let i = candidates.min(by: { a, b in
                let va = Double(beats[a]) / Double(maxBeats(a)) - (body[a].kind == .video ? 0.2 : 0)
                let vb = Double(beats[b]) / Double(maxBeats(b)) - (body[b].kind == .video ? 0.2 : 0)
                return va < vb
            }) else { break }
            beats[i] += 1
            total += 1
        }
    }

    // MARK: - Motion and speed

    private static func parallaxEligible(_ item: MediaItem) -> Bool {
        guard let box = item.subjectBox else { return false }
        let area = box.width * box.height
        return area > 0.04 && area < 0.65
    }

    private static func chooseMotion(_ segment: Segment, _ rng: inout SeededRandom) -> MotionKind {
        if segment.item.kind == .video { return .zoomIn }
        if segment.isBurst { return rng.unit() < 0.5 ? .zoomIn : .still }
        var options: [(MotionKind, Double)] = [(.zoomIn, 3), (.zoomOut, 2)]
        let item = segment.item
        let landscape = item.pixelSize.width > item.pixelSize.height * 1.1
        if landscape {
            // Wide shots in a tall frame: glide across them.
            let dx = item.focus.x < 0.5 ? -1.0 : 1.0
            options.append((.pan(dx: dx, dy: 0), 4))
        } else {
            options.append((.pan(dx: 0, dy: rng.unit() < 0.5 ? 1 : -1), 1))
        }
        if parallaxEligible(item) && segment.duration >= 1.2 {
            options.append((.parallax, 3))
        }
        return rng.pick(options)
    }

    private static func configureVideo(_ segment: inout Segment, params: VibeParams, rng: inout SeededRandom) {
        let clipLength = max(0.1, segment.item.duration)
        let d = segment.duration
        var speed: SpeedCurve = .constant(1)
        if rng.unit() < params.rampChance {
            speed = params.bpm >= 110 ? .ramp(base: 0.85, peak: 2.6) : .ramp(base: 1.25, peak: 0.65)
        }
        var needed = speed.sourceOffset(u: d, duration: d) + 0.3
        if needed > clipLength {
            speed = .constant(max(0.5, min(1, (clipLength - 0.1) / d)))
            needed = speed.sourceOffset(u: d, duration: d)
        }
        let centre = segment.item.highlightTime
        let start = min(max(0, centre - needed / 2), max(0, clipLength - needed))
        segment.speed = speed
        segment.sourceStart = start
    }

    private static func mean(_ values: [Int]) -> Double {
        values.isEmpty ? 1 : Double(values.reduce(0, +)) / Double(values.count)
    }
}
