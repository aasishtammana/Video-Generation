import Foundation

/// Edits to a finished plan, made in the editor after the reel is rendered.
///
/// The cut keeps its slots (when each shot plays and for how long, on the beat grid);
/// edits change what plays in a slot, which part of a clip plays, and how long a slot lasts.
/// Captions that depend on the shots (dates, places, countdown, day labels) follow along.
extension ReelPlanner {

    /// Puts `item` in slot `i`, with motion and playback chosen for it.
    static func replace(_ plan: inout ReelPlan, slot i: Int, with item: MediaItem,
                        settings: ReelSettings, placeNames: [Date: String]) {
        guard plan.segments.indices.contains(i) else { return }
        plan.segments[i].item = item
        fit(&plan, slot: i, settings: settings)
        refreshTexts(&plan, settings: settings, placeNames: placeNames)
    }

    /// Moves the shot in slot `from` to slot `to`; the shots in between shift over one slot.
    /// The slots themselves (timing, transitions) stay where they are.
    static func move(_ plan: inout ReelPlan, from: Int, to: Int,
                     settings: ReelSettings, placeNames: [Date: String]) {
        let n = plan.segments.count
        guard from != to, (0..<n).contains(from), (0..<n).contains(to) else { return }
        var items = plan.segments.map { $0.item }
        let item = items.remove(at: from)
        items.insert(item, at: to)
        for i in min(from, to)...max(from, to) {
            plan.segments[i].item = items[i]
            fit(&plan, slot: i, settings: settings)
        }
        refreshTexts(&plan, settings: settings, placeNames: placeNames)
    }

    /// Takes slot `i` out; everything after it moves up.
    static func remove(_ plan: inout ReelPlan, slot i: Int,
                       settings: ReelSettings, placeNames: [Date: String]) {
        guard plan.segments.count > 1, plan.segments.indices.contains(i) else { return }
        plan.segments.remove(at: i)
        if plan.roles.indices.contains(i) { plan.roles.remove(at: i) }
        if i == 0 {
            plan.segments[0].transitionIn = .cut
            if !plan.roles.isEmpty { plan.roles[0] = .hook }
            fit(&plan, slot: 0, settings: settings)
        }
        retime(&plan)
        refreshTexts(&plan, settings: settings, placeNames: placeNames)
    }

    /// Makes slot `i` longer or shorter by whole beats (at least one beat long).
    static func resize(_ plan: inout ReelPlan, slot i: Int, beats: Int,
                       settings: ReelSettings, placeNames: [Date: String]) {
        guard plan.segments.indices.contains(i), beats != 0 else { return }
        let beat = plan.beat
        let current = plan.segments[i].duration
        let target: Double
        if current < beat * 0.99 {
            // Flicker shots grow to a full beat first.
            target = beats > 0 ? beat * Double(beats) : current
        } else {
            target = max(beat, (current / beat).rounded() * beat + Double(beats) * beat)
        }
        // A video can only stretch so far (half speed): longer, and its last frame would freeze.
        let longest = max(beat, (maxDuration(plan.segments[i]) / beat + 1e-6).rounded(.down) * beat)
        let capped = beats > 0 ? min(target, max(current, longest)) : target
        guard abs(capped - current) > 0.001 else { return }
        plan.segments[i].duration = capped
        if plan.roles.indices.contains(i), plan.roles[i] == .flicker || plan.roles[i] == .burst {
            plan.roles[i] = .main
            plan.segments[i].isBurst = false
        }
        fit(&plan, slot: i, settings: settings)
        retime(&plan)
        refreshTexts(&plan, settings: settings, placeNames: placeNames)
    }

    /// Video slots: which part of the clip plays (its start, in seconds into the clip).
    static func trim(_ plan: inout ReelPlan, slot i: Int, sourceStart: Double) {
        guard plan.segments.indices.contains(i), plan.segments[i].item.kind == .video else { return }
        let range = trimRange(plan.segments[i])
        plan.segments[i].sourceStart = min(max(range.lowerBound, sourceStart), range.upperBound)
    }

    /// The longest a slot can play its shot: a video at half speed, a photo 12 s.
    static func maxDuration(_ segment: Segment) -> Double {
        segment.item.kind == .video ? max(0.3, (segment.item.duration - 0.1) / 0.5) : 12
    }

    /// True when slot `i` can grow by a beat.
    static func canLengthen(_ plan: ReelPlan, slot i: Int) -> Bool {
        guard plan.segments.indices.contains(i), plan.duration <= 120 else { return false }
        let beat = plan.beat
        let segment = plan.segments[i]
        return segment.duration < (maxDuration(segment) / beat + 1e-6).rounded(.down) * beat - 1e-6
    }

    /// Where a video slot can start in its clip.
    static func trimRange(_ segment: Segment) -> ClosedRange<Double> {
        let used = segment.speed.sourceOffset(u: segment.duration, duration: segment.duration)
        return 0...max(0, segment.item.duration - used - 0.05)
    }

    /// Rewrites the titles and captions from the settings and the current shots
    /// (after the title, subtitle, caption, font or colour change, or the shots move).
    static func refreshTexts(_ plan: inout ReelPlan, settings: ReelSettings, placeNames: [Date: String]) {
        guard !plan.segments.isEmpty else { return }
        let roles = plan.roles.count == plan.segments.count
            ? plan.roles
            : plan.segments.indices.map { $0 == 0 ? Role.hook : Role.main }
        plan.texts = makeTexts(segments: plan.segments, roles: roles, settings: settings,
                               params: settings.style.params, placeNames: placeNames, chapters: plan.chapters)
        plan.titleFont = settings.titleFont
        plan.titleColor = settings.titleColor
        plan.look = settings.look
    }

    // MARK: - Helpers

    /// Motion and (for video) speed and clip range for whatever is now in slot `i`.
    private static func fit(_ plan: inout ReelPlan, slot i: Int, settings: ReelSettings) {
        var segment = plan.segments[i]
        let role = plan.roles.indices.contains(i) ? plan.roles[i] : (i == 0 ? .hook : .main)
        // Seeded by the slot and the shot, so the same edit always looks the same.
        let shotHash = segment.item.id.utf8.reduce(UInt64(5381)) { $0 &* 33 &+ UInt64($1) }
        var rng = SeededRandom(seed: settings.seed &* 131 &+ UInt64(i) &* 7919 &+ shotHash)
        segment.motion = chooseMotion(segment, role: role, style: settings.style, rng: &rng)
        if segment.item.kind == .video {
            configureVideo(&segment, role: role, style: settings.style, params: settings.style.params, rng: &rng)
        } else {
            segment.sourceStart = 0
            segment.speed = .constant(1)
        }
        plan.segments[i] = segment
    }

    /// Lays the slots end to end again and swaps out transitions that no longer fit.
    private static func retime(_ plan: inout ReelPlan) {
        var cursor = 0.0
        for i in plan.segments.indices {
            plan.segments[i].start = cursor
            cursor += plan.segments[i].duration
            if i > 0 {
                let room = min(plan.segments[i - 1].duration, plan.segments[i].duration) * 0.8
                if plan.segments[i].transitionIn.duration > room {
                    plan.segments[i].transitionIn = room >= TransitionKind.glitch.duration ? .glitch : .cut
                }
            }
        }
        plan.duration = cursor
    }
}
