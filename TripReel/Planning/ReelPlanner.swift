import Foundation
import CoreGraphics

/// Turns the chosen shots into a timed edit: which shot plays when, for how long,
/// how it moves, and how it hands over to the next one. Every style has its own
/// structure, modelled on reels that do well on Instagram; all cuts land on a beat grid.
enum ReelPlanner {

    enum Role: String, Codable {
        case hook       // opening shot under the title
        case main       // regular shot
        case burst      // quick one-beat shot inside a run
        case flicker    // 3-frame flash shot (Flash style)
        case outro      // closing shot, fades out
    }

    struct Entry {
        var item: MediaItem
        var beats: Double
        var role: Role
    }

    /// - Parameters:
    ///   - items: shots the user kept, sorted by date.
    ///   - placeNames: optional place name for each day (keyed by start of day).
    static func plan(items: [MediaItem], settings: ReelSettings, placeNames: [Date: String]) -> ReelPlan? {
        guard !items.isEmpty else { return nil }
        var rng = SeededRandom(seed: settings.seed &* 31 &+ UInt64(ReelStyle.allCases.firstIndex(of: settings.style) ?? 0))
        let style = settings.style
        let params = style.params
        let beat = params.beat
        let length = Double(settings.lengthSeconds)

        var pool = items
        let chosenOpening = settings.openingID.flatMap { id in pool.firstIndex { $0.id == id } }
        let hook = pool.remove(at: chosenOpening ?? pickHook(pool, style: style))

        let entries: [Entry]
        switch style.rhythm {
        case .cinematic:
            entries = planCinematic(hook: hook, pool: pool, length: length, beat: beat)
        case .flash:
            entries = planFlash(hook: hook, pool: pool, length: length, beat: beat)
        case .beat:
            entries = planBeat(hook: hook, pool: pool, length: length, beat: beat,
                               hookBeats: style.hookBeats ?? 8, shotBeats: style.shotBeats)
        case .drop:
            entries = planBeat(hook: hook, pool: pool, length: length, beat: beat,
                               hookBeats: style.hookBeats ?? 5, shotBeats: style.shotBeats)
        case .countdown:
            entries = planCountdown(hook: hook, pool: pool, length: length, beat: beat)
        case .story:
            entries = planFlowing(hook: hook, pool: pool, length: length, beat: beat,
                                  photoBeats: [3, 3, 4], videoBeats: [4, 4, 5], hookBeats: 6, outroBeats: 4,
                                  burstChance: 0.3, rng: &rng)
        case .dreamy:
            entries = planFlowing(hook: hook, pool: pool, length: length, beat: beat,
                                  photoBeats: [3, 4, 4], videoBeats: [4, 5], hookBeats: 6, outroBeats: 5,
                                  burstChance: 0, rng: &rng)
        }
        return build(entries: entries, settings: settings, params: params, placeNames: placeNames, rng: &rng)
    }

    // MARK: - Style structures

    /// A long hook under a giant title, then unhurried shots (alternating 3 and 2 beats)
    /// and a longer closing shot.
    private static func planCinematic(hook: MediaItem, pool: [MediaItem], length: Double, beat: Double) -> [Entry] {
        let totalBeats = length / beat
        let hookBeats = (min(5.25, max(3.75, length * 0.38)) / beat).rounded()
        let remaining = max(0, totalBeats - hookBeats)
        let minOutro = 3.0
        var middle: [Double] = []
        var used = 0.0
        let pattern: [Double] = [3, 2]
        while remaining - minOutro - used >= pattern[middle.count % 2] {
            used += pattern[middle.count % 2]
            middle.append(pattern[middle.count % 2])
        }
        var picks = choose(from: pool, count: remaining >= minOutro ? middle.count + 1 : 0) {
            $0.score + ($0.kind == .video ? 0.3 : 0)
        }
        picks.sort { $0.date < $1.date }

        var entries = [Entry(item: hook, beats: hookBeats, role: .hook)]
        if picks.isEmpty {
            // Just the one shot: let it breathe for the whole reel.
            entries[0].beats = max(hookBeats, totalBeats.rounded())
            return entries
        }
        let closing = picks.removeLast()
        for (i, item) in picks.enumerated() {
            entries.append(Entry(item: item, beats: middle[min(i, middle.count - 1)], role: .main))
        }
        let soFar = entries.reduce(0) { $0 + $1.beats }
        // Capped: a short closing clip held much longer would freeze on its last frame.
        entries.append(Entry(item: closing, beats: min(8, max(minOutro, totalBeats - soFar)), role: .outro))
        return entries
    }

    /// Hook, then a flicker of many 3-frame shots, then 1-second shots, then a closing shot.
    private static func planFlash(hook: MediaItem, pool: [MediaItem], length: Double, beat: Double) -> [Entry] {
        let hookBeats = 5.0
        let outroBeats = 4.0
        let flickerFrames = 3.0
        let flickerBeats = flickerFrames / 30.0 / beat   // one flicker shot, in beats

        // Flicker: ~1.3 shots per reel second, in groups of 5 so the run ends on a beat.
        var flickerCount = max(10, min(30, Int((length * 1.3 / 5).rounded()) * 5))
        let rhythmBeats = 2.0
        var rhythmCount = max(0, Int(((length / beat) - hookBeats - outroBeats - Double(flickerCount) * flickerBeats) / rhythmBeats))

        // Best shots go to the rhythm part and the ending; the flicker uses what is left.
        var main = choose(from: pool, count: rhythmCount + 1) { $0.score + ($0.kind == .video ? 0.1 : 0) }
        let mainIDs = Set(main.map { $0.id })
        var flicker = choose(from: pool.filter { !mainIDs.contains($0.id) }, count: flickerCount) { $0.score }
        if flicker.count < 6 {
            // Too few shots for a flicker: spend that time on the rhythm part instead.
            flicker = []
            flickerCount = 0
            rhythmCount = max(0, Int(((length / beat) - hookBeats - outroBeats) / rhythmBeats))
            main = choose(from: pool, count: rhythmCount + 1) { $0.score }
        } else if flicker.count % 5 != 0 && flicker.count > 5 {
            flicker = Array(flicker.prefix(flicker.count - flicker.count % 5))
        }
        flicker.sort { $0.date < $1.date }
        main.sort { $0.date < $1.date }

        var entries = [Entry(item: hook, beats: hookBeats, role: .hook)]
        entries += flicker.map { Entry(item: $0, beats: flickerBeats, role: .flicker) }
        if let closing = closingShot(&main) {
            entries += main.map { Entry(item: $0, beats: rhythmBeats, role: .main) }
            // Leftover time goes to the closing shot.
            let used = entries.reduce(0) { $0 + $1.beats }
            entries.append(Entry(item: closing, beats: min(outroBeats * 2, max(outroBeats, (length / beat) - used)), role: .outro))
        }
        return entries
    }

    /// Hook, then a cut on every beat (or every `shotBeats` beats), then a closing shot.
    private static func planBeat(hook: MediaItem, pool: [MediaItem], length: Double, beat: Double,
                                 hookBeats: Double, shotBeats: Double) -> [Entry] {
        let outroBeats = max(4.0, shotBeats)
        let available = max(0, (length / beat) - hookBeats - outroBeats)
        var picks = choose(from: pool, count: Int(available / shotBeats) + 1) { $0.score }
        picks.sort { $0.date < $1.date }

        var entries = [Entry(item: hook, beats: hookBeats, role: .hook)]
        guard let closing = closingShot(&picks) else { return entries }
        // Not enough shots for one per beat: hold each for two.
        let perShot: Double = picks.isEmpty ? shotBeats
            : (Double(picks.count) * shotBeats >= available ? shotBeats : shotBeats * 2)
        var used = 0.0
        for item in picks where used + perShot <= available + 0.01 {
            entries.append(Entry(item: item, beats: perShot, role: perShot == 1 ? .burst : .main))
            used += perShot
        }
        // Too few shots to fill the length: give each shot a little longer (up to double) rather than
        // one very long last shot (a short clip would freeze on it). The reel may end up shorter.
        var spare = max(0, available - used)
        var grew = true
        while spare >= shotBeats && grew {
            grew = false
            for k in entries.indices.dropFirst() {
                if spare < shotBeats { break }
                if entries[k].beats < perShot * 2 {
                    entries[k].beats += shotBeats
                    entries[k].role = .main
                    spare -= shotBeats
                    grew = true
                }
            }
        }
        entries.append(Entry(item: closing, beats: outroBeats + min(spare, outroBeats), role: .outro))
        return entries
    }

    /// Top 5: the opening title, then the best few places (one shot each, a bar long), counting
    /// down to the best one, which closes the reel.
    private static func planCountdown(hook: MediaItem, pool: [MediaItem], length: Double, beat: Double) -> [Entry] {
        let hookBeats = 4.0
        let available = max(0, length / beat - hookBeats)
        let count = max(1, min(5, Int(available / 4)))
        // One shot per place: the best shot of different days (or stretches of the trip).
        var picks = choose(from: pool, count: count) { $0.score + ($0.kind == .video ? 0.1 : 0) }
        // Count down: weakest first, the best last.
        picks.sort { $0.score < $1.score }
        var entries = [Entry(item: hook, beats: hookBeats, role: .hook)]
        let each = picks.isEmpty ? available : min(12, (available / Double(picks.count)).rounded(.down))
        // Number one gets the beats left over, so the reel comes out at the asked length.
        let left = picks.isEmpty ? 0 : max(0, (available - each * Double(picks.count)).rounded(.down))
        for (i, item) in picks.enumerated() {
            let last = i == picks.count - 1
            entries.append(Entry(item: item, beats: max(2, last ? min(each + left, max(each, 12)) : each),
                                 role: last ? .outro : .main))
        }
        if picks.isEmpty { entries[0].beats = max(hookBeats, (length / beat).rounded()) }
        return entries
    }

    /// Story and Dreamy: shots follow the trip in order, photos shorter than videos,
    /// with the odd burst of quick cuts.
    private static func planFlowing(hook: MediaItem, pool: [MediaItem], length: Double, beat: Double,
                                    photoBeats: [Int], videoBeats: [Int], hookBeats: Int, outroBeats: Int,
                                    burstChance: Double, rng: inout SeededRandom) -> [Entry] {
        let totalBeats = max(8, Int((length / beat).rounded()))
        var body = pool
        var outro: MediaItem? = nil
        if body.count >= 2 {
            outro = closingShot(&body)
        }
        let bodyBeats = max(0, totalBeats - hookBeats - (outro == nil ? 0 : outroBeats))
        let videoShare = body.isEmpty ? 0 : Double(body.filter { $0.kind == .video }.count) / Double(body.count)
        let averageBeats = max(1.0, ((1 - videoShare) * mean(photoBeats) + videoShare * mean(videoBeats))
                               * (1 - burstChance * 0.35))
        let wanted = max(0, Int((Double(bodyBeats) / averageBeats).rounded()))
        body = choose(from: body, count: wanted) { $0.score }
        body.sort { $0.date < $1.date }

        var beats: [Int] = body.map { item in
            let options = item.kind == .video ? videoBeats : photoBeats
            return options[Int(rng.unit() * Double(options.count)) % options.count]
        }
        var burst = [Bool](repeating: false, count: body.count)
        if burstChance > 0 {
            var i = 0
            while i < body.count {
                let run = photoRun(body, from: i)
                if run >= 3 && rng.unit() < burstChance {
                    let count = min(run, 3 + Int(rng.unit() * 2))
                    for k in i..<(i + count) {
                        beats[k] = 1
                        burst[k] = true
                    }
                    i += count
                } else {
                    i += 1
                }
            }
        }
        fit(&beats, &body, &burst, target: bodyBeats, beat: beat)

        var entries = [Entry(item: hook, beats: Double(hookBeats), role: .hook)]
        for (i, item) in body.enumerated() {
            entries.append(Entry(item: item, beats: Double(beats[i]), role: burst[i] ? .burst : .main))
        }
        if let outro = outro {
            entries.append(Entry(item: outro, beats: Double(outroBeats), role: .outro))
        }
        return entries
    }

    // MARK: - Building the timeline

    private static func build(entries: [Entry], settings: ReelSettings, params: StyleParams,
                              placeNames: [Date: String], rng: inout SeededRandom) -> ReelPlan? {
        guard !entries.isEmpty else { return nil }
        let style = settings.style
        let beat = params.beat
        let calendar = Calendar.current

        var segments: [Segment] = []
        var cursor = 0.0
        for entry in entries {
            let duration = entry.role == .flicker ? entry.beats * beat : max(1, entry.beats) * beat
            let segment = Segment(item: entry.item, start: cursor, duration: duration,
                                  motion: .zoomIn, transitionIn: .cut,
                                  isBurst: entry.role == .burst || entry.role == .flicker)
            segments.append(segment)
            cursor += duration
        }

        let roles = entries.map { $0.role }
        let multiDay = Set(segments.map { calendar.startOfDay(for: $0.item.date) }).count > 1
        let chapters = settings.showDayLabels && multiDay
        var lastTransition: TransitionKind = .cut
        var mainIndex = 0

        for i in segments.indices {
            var segment = segments[i]
            let role = roles[i]
            segment.motion = chooseMotion(segment, role: role, style: style, rng: &rng)
            if segment.item.kind == .video {
                configureVideo(&segment, role: role, style: style, params: params, rng: &rng)
            }
            if i > 0 {
                let previous = segments[i - 1]
                let previousRole = roles[i - 1]
                let newDay = calendar.startOfDay(for: previous.item.date) != calendar.startOfDay(for: segment.item.date)
                var transition: TransitionKind
                if role == .flicker || previousRole == .flicker && role == .flicker {
                    transition = .cut
                } else if previousRole == .flicker {
                    transition = .flash
                } else if role == .outro {
                    transition = style.outroTransition
                } else if role == .burst && previousRole == .burst {
                    // Mostly hard cuts on the beat; every fourth one gets a flourish (Beat style).
                    mainIndex += 1
                    let flourish = (style.rhythm == .beat || style.rhythm == .drop) && mainIndex % 4 == 0
                    transition = flourish ? rng.pick(params.transitions) : .cut
                    if params.transitions.count == 1 { transition = params.transitions[0].0 }
                } else if previousRole == .hook {
                    transition = style.hookTransition
                } else if newDay && chapters {
                    // A new day gets a bold change: flash, whip or zoom punch, never the last one used.
                    let options: [(TransitionKind, Double)] = [(.flash, 2), (.whip(.left), 2), (.zoomPunch, 1)]
                    transition = rng.pick(options)
                    var attempts = 0
                    while transition.sameKind(as: lastTransition) && attempts < 4 {
                        transition = rng.pick(options)
                        attempts += 1
                    }
                } else {
                    transition = rng.pick(params.transitions)
                    var attempts = 0
                    while transition != .cut && transition.sameKind(as: lastTransition) && attempts < 4 {
                        transition = rng.pick(params.transitions)
                        attempts += 1
                    }
                }
                // Whips go whichever way the last one didn't.
                if case .whip = transition {
                    let directions: [(WhipDirection, Double)] = [(.left, 3), (.right, 3), (.up, 2), (.down, 1)]
                    var direction = rng.pick(directions)
                    if case .whip(let last) = lastTransition, last == direction {
                        direction = direction == .left ? .right : .left
                    }
                    transition = .whip(direction)
                }
                // Too long for the shots around it? Fall back to something snappier.
                let room = min(previous.duration, segment.duration) * 0.8
                if transition.duration > room {
                    transition = room >= TransitionKind.glitch.duration && style.rhythm != .dreamy ? .glitch : .cut
                }
                segment.transitionIn = transition
                if transition != .cut { lastTransition = transition }
            }
            segments[i] = segment
        }

        let texts = makeTexts(segments: segments, roles: roles, settings: settings, params: params,
                              placeNames: placeNames, chapters: chapters)
        return ReelPlan(segments: segments, texts: texts, duration: cursor, beat: beat,
                        look: settings.look, beatBumps: params.beatBumps, titleLook: params.titleLook,
                        frame: settings.style.frame, monoHook: settings.style.monoHook,
                        roles: roles, chapters: chapters,
                        titleFont: settings.titleFont, titleColor: settings.titleColor)
    }

    static func makeTexts(segments: [Segment], roles: [Role], settings: ReelSettings, params: StyleParams,
                                  placeNames: [Date: String], chapters: Bool) -> [TextOverlay] {
        var texts: [TextOverlay] = []
        let calendar = Calendar.current
        let hook = segments[0]
        let title = settings.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let subtitle = settings.subtitle.trimmingCharacters(in: .whitespacesAndNewlines)

        let style = settings.style
        let reelEnd = segments.last?.end ?? hook.end

        // The title's animation and look: Skyline rise sits big behind the ridge, so it takes
        // the Cinematic look (font and size) whatever the style.
        let motion = settings.motion
        let look: TitleLook = motion == .skyline ? .reveal : params.titleLook

        // When the title appears, and how long it stays.
        var titleStart = 0.0
        var titleEnd = hook.end - 0.05
        if let motion {
            titleStart = motion.start(hook: hook.duration)
            // A single-shot reel keeps its title to the end, like the classic summit reels.
            if (motion == .skyline || motion == .reveal) && segments.count == 1 { titleEnd = hook.end }
        } else {
            switch params.titleLook {
            case .portal:
                // The letters fill the screen straight away; the fly-through ends the opening shot.
                titleStart = 0
                titleEnd = hook.end - 0.02
            case .statement:
                // Stays on screen, behind you, the whole reel.
                titleStart = 0.3
                titleEnd = reelEnd
            default:
                titleStart = 0
            }
        }
        let titleDuration = max(0.8, titleEnd - titleStart)

        if !title.isEmpty && params.titleLook != .none {
            var text: String
            // Board and stamp letters are capitals whatever the font.
            let titleCase = motion == .flap || motion == .stamp ? false
                : settings.titleFont.map { $0.prefersTitleCase } ?? (look == .elegant || look == .script)
            switch look {
            case .statement:
                // Small italic line (the subtitle) over the big one (the title).
                text = (subtitle.isEmpty ? "no signal," : subtitle) + "\n" + title.uppercased()
            default: text = titleCase ? title.capitalized : title.uppercased()
            }
            texts.append(TextOverlay(text: text, style: .title(look),
                                     start: titleStart, duration: titleDuration,
                                     behindSubject: motion == .skyline || (params.titleOccludes && look != .reveal),
                                     motion: motion))
        }
        if !subtitle.isEmpty && look != .statement && look != .portal && look != .none {
            if look == .reveal && (motion == .skyline || motion == .reveal) && !title.isEmpty {
                // Marked as behind the subject so that, when the title rises from behind a
                // skyline, the tag does too (otherwise it is drawn in front as usual).
                texts.append(TextOverlay(text: subtitle.uppercased(), style: .tag,
                                         start: titleStart + 0.35, duration: titleDuration - 0.35,
                                         behindSubject: motion == .skyline))
            } else {
                let text = look == .elegant || look == .script ? subtitle : subtitle.uppercased()
                texts.append(TextOverlay(text: text, style: .subtitle,
                                         start: titleStart + 0.35, duration: titleDuration - 0.35))
            }
        }

        // Style captions.
        switch style.caption {
        case .none:
            break
        case .pov:
            var line = settings.caption.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty {
                line = title.isEmpty ? "POV: you finally booked the trip" : "POV: you finally made it to \(title.capitalized)"
            } else if !line.lowercased().hasPrefix("pov") {
                line = "POV: " + line
            }
            texts.append(TextOverlay(text: line, style: .pov, start: 0.12, duration: max(0.8, hook.duration - 0.14)))
        case .countdown:
            let dateFormat = DateFormatter()
            dateFormat.setLocalizedDateFormatFromTemplate("MMM d")
            let places = segments.dropFirst()
            for (i, segment) in places.enumerated() {
                let number = places.count - i
                let day = calendar.startOfDay(for: segment.item.date)
                let place = placeNames[day].flatMap { $0.isEmpty ? nil : $0 } ?? dateFormat.string(from: segment.item.date)
                texts.append(TextOverlay(text: "\(number)|\(place.uppercased())", style: .countdown,
                                         start: segment.start + 0.08, duration: max(0.5, segment.duration - 0.16)))
            }
        case .dates:
            let dateFormat = DateFormatter()
            dateFormat.setLocalizedDateFormatFromTemplate("MMM d, yyyy")
            for segment in segments where segment.duration >= 0.6 {
                texts.append(TextOverlay(text: dateFormat.string(from: segment.item.date), style: .note,
                                         start: segment.start + 0.12, duration: max(0.4, segment.duration - 0.14)))
            }
        }

        if chapters {
            // One label per run of shots from the same day, numbered from the trip's first
            // day (a long gap between shots switches to dates). Runs too short to read are skipped.
            let firstDay = segments.map { calendar.startOfDay(for: $0.item.date) }.min() ?? Date()
            let lastDay = segments.map { calendar.startOfDay(for: $0.item.date) }.max() ?? Date()
            let span = calendar.dateComponents([.day], from: firstDay, to: lastDay).day ?? 0
            let dateFormat = DateFormatter()
            dateFormat.setLocalizedDateFormatFromTemplate("MMM d")
            var shown = Set<Date>()
            var i = 1
            while i < segments.count {
                let day = calendar.startOfDay(for: segments[i].item.date)
                var j = i
                while j + 1 < segments.count, calendar.startOfDay(for: segments[j + 1].item.date) == day {
                    j += 1
                }
                let runStart = segments[i].start
                let runLength = segments[j].end - runStart
                if runLength >= 0.9 && !shown.contains(day) && roles[i] != .flicker {
                    shown.insert(day)
                    let number = (calendar.dateComponents([.day], from: firstDay, to: day).day ?? 0) + 1
                    var label = span <= 21 ? "DAY \(number)" : dateFormat.string(from: day).uppercased()
                    if let place = placeNames[day], !place.isEmpty {
                        label += "  ·  " + place.uppercased()
                    }
                    texts.append(TextOverlay(text: label, style: .chapter,
                                             start: runStart + 0.08,
                                             duration: min(2.2, runLength - 0.15)))
                }
                i = j + 1
            }
        }
        return texts
    }

    // MARK: - Choosing shots

    /// Index of the shot the reel opens with.
    static func pickHook(_ items: [MediaItem], style: ReelStyle = .story) -> Int {
        guard !items.isEmpty else { return 0 }
        var best = 0
        for i in items.indices where items[i].score > items[best].score {
            best = i
        }
        // Prefer a strong video for the hook: movement grabs attention. Cinematic wants one badly.
        let margin = style.rhythm == .cinematic ? 0.25 : 0.08
        let minimumLength = style.rhythm == .cinematic ? 3.5 : 2.5
        if let video = items.indices.filter({ items[$0].kind == .video && items[$0].duration >= minimumLength })
            .max(by: { items[$0].score < items[$1].score }),
           items[video].score > items[best].score - margin {
            return video
        }
        return best
    }

    /// Takes the strongest shot from the last part of the trip out of `items` to end the reel on.
    private static func closingShot(_ items: inout [MediaItem]) -> MediaItem? {
        guard !items.isEmpty else { return nil }
        let tailStart = items.count >= 3 ? Int(Double(items.count) * 0.7) : items.count - 1
        let tail = items[tailStart...]
        guard let best = tail.indices.max(by: { items[$0].score < items[$1].score }) else { return nil }
        return items.remove(at: best)
    }

    /// Picks `count` shots: every day gets a share, and within a day the best shot
    /// from each stretch of time, so the story covers the whole trip.
    static func choose(from pool: [MediaItem], count: Int, value: (MediaItem) -> Double) -> [MediaItem] {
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
        while quotas.reduce(0, +) > count, let i = quotas.indices.max(by: { quotas[$0] < quotas[$1] }), quotas[i] > 1 {
            quotas[i] -= 1
        }
        if quotas.reduce(0, +) > count {
            // More days than shots: keep the days with the best shots.
            let ranked = days.indices.sorted { a, b in
                (byDay[days[a]]!.map(value).max() ?? 0) > (byDay[days[b]]!.map(value).max() ?? 0)
            }
            for (rank, i) in ranked.enumerated() where rank >= count {
                quotas[i] = 0
            }
        }
        while quotas.reduce(0, +) < count {
            guard let i = days.indices.filter({ quotas[$0] < byDay[days[$0]]!.count })
                .max(by: { Double(byDay[days[$0]]!.count) / Double(max(1, quotas[$0]))
                         < Double(byDay[days[$1]]!.count) / Double(max(1, quotas[$1])) })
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
                if let best = dayItems[lower..<upper].max(by: { value($0) < value($1) }) {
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
                            target: Int, beat: Double) {
        func minBeats(_ i: Int) -> Int { burst[i] ? 1 : 2 }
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
               total - target <= beats.count {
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

    static func chooseMotion(_ segment: Segment, role: Role, style: ReelStyle,
                                     rng: inout SeededRandom) -> MotionKind {
        let item = segment.item
        if item.kind == .video { return .zoomIn }
        switch role {
        case .flicker:
            return .still
        case .burst:
            return rng.unit() < 0.5 ? .zoomIn : .still
        case .hook:
            return parallaxEligible(item) ? .parallax : .zoomOut
        case .outro:
            return .zoomIn
        case .main:
            break
        }
        var options: [(MotionKind, Double)] = [(.zoomIn, 3), (.zoomOut, 2)]
        let landscape = item.pixelSize.width > item.pixelSize.height * 1.1
        if landscape {
            // Wide shots in a tall frame: glide across them, towards the subject when it's
            // off to one side, otherwise either way.
            let off = item.focus.x - 0.5
            let dx = abs(off) > 0.12 ? (off < 0 ? -1.0 : 1.0) : (rng.unit() < 0.5 ? -1.0 : 1.0)
            options.append((.pan(dx: dx, dy: 0), 4))
        } else {
            options.append((.pan(dx: 0, dy: rng.unit() < 0.5 ? 1 : -1), 1))
        }
        if parallaxEligible(item) && segment.duration >= 1.2 {
            options.append((.parallax, style.rhythm == .cinematic || style.rhythm == .dreamy ? 5 : 3))
        }
        return rng.pick(options)
    }

    static func configureVideo(_ segment: inout Segment, role: Role, style: ReelStyle,
                                       params: StyleParams, rng: inout SeededRandom) {
        let clipLength = max(0.1, segment.item.duration)
        let d = segment.duration
        var speed: SpeedCurve = .constant(1)
        if role != .flicker && d >= 1.4 && rng.unit() < params.rampChance {
            // Slow-motion ends with a rush through the middle, or a fast punch.
            speed = style.slowRamps ? .ramp(base: 0.55, peak: 1.9) : .ramp(base: 0.85, peak: 2.6)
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
