import Foundation
import Photos
import Vision
import CoreLocation
import CoreGraphics

// MARK: - User-facing options

/// How a style paces the edit (the planner's structure).
enum Rhythm: String {
    /// A long hook under a giant title, then unhurried shots.
    case cinematic
    /// A hook, then a flicker of 3-frame shots, then a calm landing.
    case flash
    /// A hook, then one cut on every beat.
    case beat
    /// A very short hook, then quick cuts on every beat (POV and hype reels).
    case drop
    /// Day by day, photos shorter than videos, the odd burst of quick cuts.
    case story
    /// Slow and flowing.
    case dreamy
    /// A few places, each held for a bar with its number (Top 5).
    case countdown
}

/// What is drawn around the shots.
enum FrameKind: String, Codable {
    case none
    /// Black bars top and bottom.
    case letterbox
    /// REC dot, timestamp, battery, tape noise.
    case camcorder
    /// 35 mm film strip with sprocket holes and edge print.
    case filmRoll
    /// Every shot is a print dropped onto a blurred copy of itself.
    case prints
    /// Shots in a window on a cream page, with a small caption under them.
    case journal
    /// Each shot fills three stacked panels (wide, mid, close) that slide in one by one.
    case split
}

/// Extra captions a style adds to the shots.
enum CaptionKind: String {
    case none
    /// "POV: ..." in a white box over the opening shot.
    case pov
    /// A big number and the place on every shot, counting down.
    case countdown
    /// The date of each shot, handwritten on the print or the page.
    case dates
}

/// An edit style: a recipe of rhythm, opening title, transitions, frame, colour and captions,
/// each modelled on a kind of travel reel that does well on Instagram. The catalogue is in
/// StyleCatalog.swift.
struct ReelStyle: Identifiable, Equatable {
    var id: String
    var title: String
    var blurb: String
    var icon: String
    var rhythm: Rhythm
    var bpm: Double
    var titleLook: TitleLook
    /// The subject of the opening shot stands in front of the title.
    var titleOccludes: Bool = false
    /// Transitions between ordinary shots, with weights.
    var transitions: [(TransitionKind, Double)] = [(.cut, 1)]
    /// From the opening shot into the next one.
    var hookTransition: TransitionKind = .cut
    /// Into the closing shot.
    var outroTransition: TransitionKind = .dissolve
    /// Chance a video gets a speed ramp.
    var rampChance: Double = 0.3
    /// Slow motion with a rush in the middle (true) or a fast punch (false).
    var slowRamps: Bool = false
    /// A zoom kick on every beat.
    var beatBumps: Bool = false
    /// The colour look the style starts with (the user can change it).
    var look: Look = .natural
    var frame: FrameKind = .none
    var caption: CaptionKind = .none
    /// The opening shot is black and white; colour arrives with the first cut.
    var monoHook: Bool = false
    /// Beat and drop rhythms: beats per shot after the opening.
    var shotBeats: Double = 1
    /// Beats the opening shot lasts (nil = the rhythm's default).
    var hookBeats: Double? = nil
    var suggestedLength: Int = 15
    var suggestsDayLabels: Bool = false

    static func == (a: ReelStyle, b: ReelStyle) -> Bool { a.id == b.id }

    static var allCases: [ReelStyle] { all }

    var params: StyleParams {
        StyleParams(bpm: bpm, titleLook: titleLook, titleOccludes: titleOccludes, transitions: transitions,
                    rampChance: rampChance, beatBumps: beatBumps)
    }

    var beat: Double { 60.0 / bpm }
}

enum TitleLook: Equatable, Codable {
    case reveal     // huge condensed letters; rises from behind the skyline when there is one (Cinematic)
    case punch      // big word slamming in (Flash)
    case type       // typewriter letters with an underline (Beat)
    case rise       // letters rising one by one (Story)
    case elegant    // airy serif fading in with widening spacing (Dreamy)
    case wide       // thin capitals with very wide spacing, closing in slowly (Epic)
    case script     // handwritten, written on stroke by stroke (Photo Dump, Journal)
    case vcr        // camcorder on-screen text (Camcorder)
    case portal     // giant letters filled with the shot, then the camera flies in (Text Portal)
    case statement  // small italic line over a big bold one, behind you for the whole reel (Good Vibes)
    case none       // no title (the caption carries it, as in POV)
}

/// How the title's letters arrive. Any style's title can use any of these (not Good Vibes,
/// Text Portal or POV, whose text is the whole idea of the style); the style keeps its font and
/// where the title sits.
enum TitleMotion: String, CaseIterable, Identifiable, Codable {
    case skyline, reveal, mask, punch, echo, zoom, glitch, scramble, wordpop, drop, rise, split, outline, neon
    case flap, stamp, type, vcr, script, elegant, wide

    var id: String { rawValue }

    var title: String {
        switch self {
        case .skyline: return "Skyline rise"
        case .reveal: return "Blur in"
        case .mask: return "Slide up"
        case .punch: return "Slam"
        case .echo: return "Echo"
        case .zoom: return "Zoom out"
        case .glitch: return "Glitch"
        case .scramble: return "Decode"
        case .wordpop: return "Word pop"
        case .drop: return "Drop"
        case .rise: return "Letter rise"
        case .split: return "Split"
        case .outline: return "Outline fill"
        case .neon: return "Neon"
        case .flap: return "Departure board"
        case .stamp: return "Passport stamp"
        case .type: return "Typewriter"
        case .vcr: return "VHS"
        case .script: return "Handwrite"
        case .elegant: return "Soft focus"
        case .wide: return "Tracking in"
        }
    }

    /// When the title starts, in seconds into the opening shot.
    func start(hook: Double) -> Double {
        switch self {
        case .skyline, .reveal: return min(1.4, hook * 0.3)
        case .mask: return 0.25
        case .punch: return 0.05
        case .echo, .zoom, .glitch, .wordpop, .vcr: return 0.1
        case .scramble, .rise, .flap: return 0.15
        case .drop, .split, .outline, .type: return 0.2
        case .neon: return 0.3
        case .stamp, .wide: return 0.35
        case .script: return 0.25
        case .elegant: return 0.5
        }
    }

    /// Seconds after it starts until the whole title is on screen (`letters` and `words` in it).
    func settle(letters n: Int, words: Int, beat: Double) -> Double {
        let n = Double(n)
        switch self {
        case .skyline: return 1.6
        case .reveal: return max(1.7, 0.05 * n + 0.75)
        case .mask: return min(0.028 * n, 0.6) + 0.8
        case .punch: return 0.6
        case .echo: return 0.9
        case .zoom: return 0.85
        case .glitch: return 0.8
        case .scramble: return min(0.045 * n, 0.9) + 0.62
        case .wordpop: return Double(max(0, words - 1)) * max(0.22, min(0.45, beat > 0 ? beat : 0.3)) + 0.4
        case .drop: return min(0.05 * n, 0.9) + 0.8
        case .rise: return min(0.045 * n, 0.9) + 0.6
        case .split: return 1.0
        case .outline: return min(0.04 * n, 0.8) + 1.2
        case .neon: return 1.45
        case .flap: return min(0.07 * n, 1.2) + 0.55
        case .stamp: return 0.75
        case .type: return 0.06 * n + 0.6
        case .vcr: return 0.05 * n + 0.3
        case .script, .elegant: return 2.0
        case .wide: return 2.4
        }
    }

    /// The animation that a title look has always had.
    init?(look: TitleLook) {
        switch look {
        case .reveal: self = .reveal
        case .punch: self = .punch
        case .type: self = .type
        case .rise: self = .rise
        case .elegant: self = .elegant
        case .wide: self = .wide
        case .script: self = .script
        case .vcr: self = .vcr
        case .portal, .statement, .none: return nil
        }
    }
}

extension ReelStyle {
    /// The animation the style's title gets unless the person picks another (nil: the style's
    /// title is fixed, as in Good Vibes, Text Portal and POV).
    var ownMotion: TitleMotion? {
        switch titleLook {
        case .portal, .statement, .none: return nil
        default: break
        }
        switch id {
        case "cinematic": return .skyline
        case "epic": return .wide
        case "skyportal": return .mask
        case "flash": return .echo
        case "beat": return .scramble
        case "hype": return .glitch
        case "infinitezoom": return .zoom
        case "monopop": return .outline
        case "photodump": return .script
        case "camcorder": return .vcr
        case "filmroll": return .type
        case "splitscreen": return .split
        case "top5": return .wordpop
        case "story": return .flap
        case "journal": return .stamp
        case "golden": return .elegant
        case "chill": return .reveal
        default: return TitleMotion(look: titleLook)
        }
    }
}

struct StyleParams {
    var bpm: Double
    var titleLook: TitleLook
    var titleOccludes: Bool
    var transitions: [(TransitionKind, Double)]
    var rampChance: Double
    var beatBumps: Bool

    var beat: Double { 60.0 / bpm }
}

enum Look: String, CaseIterable, Identifiable, Codable {
    case natural, vivid, warm, tealOrange, film, faded, moody, mono

    var id: String { rawValue }

    var title: String {
        switch self {
        case .natural: return "Natural"
        case .vivid: return "Vivid"
        case .warm: return "Golden"
        case .tealOrange: return "Teal & Orange"
        case .film: return "Film"
        case .faded: return "Vintage"
        case .moody: return "Moody"
        case .mono: return "B&W"
        }
    }
}

/// Where the shots come from.
enum ShotSource: Equatable {
    case dates
    case album(id: String, title: String)
}

struct ReelSettings {
    var source: ShotSource = .dates
    var startDate: Date = Calendar.current.date(byAdding: .day, value: -7, to: Date()) ?? Date()
    var endDate: Date = Date()
    var style: ReelStyle = .cinematic
    var look: Look = .natural
    var lengthSeconds: Int = 10
    var title: String = ""
    var subtitle: String = ""
    var showDayLabels: Bool = false
    /// The POV caption (empty = written from the title).
    var caption: String = ""
    /// Title font and colour chosen in the editor (nil = the style's own).
    var titleFont: TitleFont? = nil
    var titleColor: TitleColor? = nil
    var seed: UInt64 = 1
    /// The shot the user chose to open the reel with (nil = pick automatically).
    var openingID: String? = nil
    /// The person starred the opener themselves (the skyline search leaves it alone).
    var openerPicked: Bool = false
    /// The title animation the person picked (nil = the style's own).
    var titleMotion: TitleMotion? = nil

    /// The animation the title gets: the person's pick, else the style's.
    var motion: TitleMotion? {
        guard let own = style.ownMotion else { return nil }
        return titleMotion ?? own
    }
}

// MARK: - Analysed media

enum MediaKind {
    case photo, video
}

struct MediaItem: Identifiable {
    let asset: PHAsset
    var id: String { asset.localIdentifier }
    var kind: MediaKind { asset.mediaType == .video ? .video : .photo }
    var date: Date { asset.creationDate ?? .distantPast }
    var location: CLLocation? { asset.location }
    var duration: Double { asset.duration }
    var pixelSize: CGSize { CGSize(width: asset.pixelWidth, height: asset.pixelHeight) }

    // Measurements
    var sharpness: Double = 0
    var detail: Double = 0.5              // fine/coarse detail ratio, low = blurry
    var brightness: Double = 0.5
    var darkFraction: Double = 0
    var brightFraction: Double = 0
    var colorfulness: Double = 0
    var aesthetics: Double? = nil         // -1...1 (iOS 18+)
    var isUtility: Bool = false           // receipts, documents, screenshots...
    var faceCount: Int = 0
    var faceQuality: Double = 0           // 0...1, best face
    var motion: Double = 0                // videos: average frame difference
    var featurePrint: VNFeaturePrintObservation? = nil
    /// Small luma fingerprint, the duplicate check's fallback when Vision isn't available.
    var signature: [Float] = []
    /// Point of interest, normalised, origin bottom-left (Core Image / Vision convention).
    var focus: CGPoint = CGPoint(x: 0.5, y: 0.5)
    /// Box around the salient subject, normalised, origin bottom-left.
    var subjectBox: CGRect? = nil
    /// Videos: best moment, in seconds from the start of the clip.
    var highlightTime: Double = 0
    var analysisFailed: Bool = false

    // Selection
    var score: Double = 0
    var rejectReason: String? = nil

    init(asset: PHAsset) {
        self.asset = asset
    }
}

// MARK: - Plan

enum WhipDirection: Equatable, Codable {
    case left, right, up, down
}

enum TransitionKind: Equatable, Codable {
    case cut
    case zoomPunch
    case whip(WhipDirection)
    case spin
    case flash
    case glitch
    case dissolve
    case flip        // the "upside-down" roll
    case lightLeak   // warm light washes across while dissolving
    case skyPortal   // the next shot opens up in the sky while the land drops away
    case zoomThrough // zoom into the middle of the shot and out of the next one
    case lumaFade    // the next shot appears in the brightest parts first
    case drop        // the next print drops onto the pile (Photo Dump)

    /// Total length of the transition, centred on the cut.
    var duration: Double {
        switch self {
        case .cut: return 0
        case .zoomPunch: return 0.32
        case .whip: return 0.30
        case .spin: return 0.40
        case .flash: return 0.26
        case .glitch: return 0.20
        case .dissolve: return 0.55
        case .flip: return 0.42
        case .lightLeak: return 0.7
        case .skyPortal: return 0.75
        case .zoomThrough: return 0.5
        case .lumaFade: return 0.6
        case .drop: return 0.36
        }
    }

    /// Same effect, ignoring a whip's direction.
    func sameKind(as other: TransitionKind) -> Bool {
        switch (self, other) {
        case (.whip, .whip): return true
        default: return self == other
        }
    }
}

enum MotionKind: Equatable, Codable {
    case zoomIn
    case zoomOut
    case pan(dx: Double, dy: Double)  // direction of travel, unit-ish
    case parallax
    case still
}

/// How a video clip's playback speed changes over the segment.
enum SpeedCurve: Equatable, Codable {
    case constant(Double)
    /// speed(x) = base + (peak - base) * sin²(πx), x = 0...1 over the segment.
    case ramp(base: Double, peak: Double)

    func averageSpeed() -> Double {
        switch self {
        case .constant(let s): return s
        case .ramp(let base, let peak): return base + (peak - base) / 2
        }
    }

    /// Source seconds consumed after `u` output seconds of a segment lasting `duration`.
    func sourceOffset(u: Double, duration: Double) -> Double {
        switch self {
        case .constant(let s):
            return u * s
        case .ramp(let base, let peak):
            guard duration > 0 else { return 0 }
            if u <= 0 { return u * base }
            if u >= duration {
                return duration * (base + (peak - base) / 2) + (u - duration) * base
            }
            let x = u / duration
            let integral = base * x + (peak - base) * (x / 2 - sin(2 * Double.pi * x) / (4 * Double.pi))
            return duration * integral
        }
    }
}

struct Segment {
    var item: MediaItem
    var start: Double
    var duration: Double
    var motion: MotionKind
    /// Transition from the previous segment into this one.
    var transitionIn: TransitionKind
    /// Video only: where in the source the segment's time zero lands, and the speed curve.
    var sourceStart: Double = 0
    var speed: SpeedCurve = .constant(1)
    var isBurst: Bool = false

    var end: Double { start + duration }
}

enum TextStyle: Equatable, Codable {
    case title(TitleLook)   // the opening title
    case subtitle           // small line under the title
    case tag                // small vertical text at the end of a Cinematic title ("13,123 FT")
    case chapter            // "DAY 2 · KYOTO" label
    case pov                // "POV: ..." in a white box
    case countdown          // "5" and the place ("5|KYOTO")
    case note               // a handwritten date on the print or page
}

struct TextOverlay: Codable {
    var text: String
    var style: TextStyle
    var start: Double
    var duration: Double
    /// The subject of the shot is drawn in front of this text.
    var behindSubject: Bool = false
    /// Titles: how the letters arrive (nil in reels saved before this was a choice).
    var motion: TitleMotion? = nil

    /// The animation a title uses; saved reels from before animations were a choice carry only the look.
    var titleMotion: TitleMotion? {
        if let motion { return motion }
        guard case .title(let look) = style else { return nil }
        if look == .reveal && behindSubject { return .skyline }
        return TitleMotion(look: look)
    }
}

struct ReelPlan {
    var segments: [Segment]
    var texts: [TextOverlay]
    var duration: Double
    var beat: Double
    var look: Look
    var beatBumps: Bool
    /// Title placement: the Cinematic title sits high, in the sky.
    var titleLook: TitleLook = .rise
    /// Drawn around the shots.
    var frame: FrameKind = .none
    /// The opening shot is black and white.
    var monoHook: Bool = false
    /// What each slot is for (opening, regular, quick burst...), used when editing.
    var roles: [ReelPlanner.Role] = []
    /// Day labels are shown.
    var chapters: Bool = false
    /// The user's choice of title font and colour (nil = the style's own).
    var titleFont: TitleFont? = nil
    var titleColor: TitleColor? = nil
}

/// Title fonts the user can switch to in the editor.
enum TitleFont: String, CaseIterable, Identifiable, Codable {
    case anton, bebas, heavy, thin, futura, didot, playfair, script, typewriter, vcr

    var id: String { rawValue }

    var title: String {
        switch self {
        case .anton: return "Bold"
        case .bebas: return "Condensed"
        case .heavy: return "Heavy"
        case .thin: return "Thin"
        case .futura: return "Futura"
        case .didot: return "Didot"
        case .playfair: return "Serif"
        case .script: return "Script"
        case .typewriter: return "Typewriter"
        case .vcr: return "VHS"
        }
    }

    var fontName: String {
        switch self {
        case .anton: return "Anton-Regular"
        case .bebas: return "BebasNeue-Regular"
        case .heavy: return "AvenirNext-Heavy"
        case .thin: return "AvenirNext-UltraLight"
        case .futura: return "Futura-CondensedExtraBold"
        case .didot: return "Didot-Italic"
        case .playfair: return "PlayfairDisplay-Italic"
        case .script: return "GreatVibes-Regular"
        case .typewriter: return "AmericanTypewriter-Semibold"
        case .vcr: return "VT323-Regular"
        }
    }

    /// Letter spacing, as a fraction of the size.
    var kernRatio: CGFloat {
        switch self {
        case .thin: return 0.3
        case .bebas: return 0.04
        case .heavy: return 0.05
        case .script, .didot, .playfair: return 0.01
        default: return 0.02
        }
    }

    /// Handwritten and serif fonts read better in title case.
    var prefersTitleCase: Bool { self == .script || self == .didot || self == .playfair }
}

/// Title colours the user can switch to in the editor.
enum TitleColor: String, CaseIterable, Identifiable, Codable {
    case white, cream, sun, coral, sky, black

    var id: String { rawValue }

    var rgb: (r: CGFloat, g: CGFloat, b: CGFloat) {
        switch self {
        case .white: return (1, 1, 1)
        case .cream: return (1, 0.95, 0.84)
        case .sun: return (1, 0.8, 0.28)
        case .coral: return (1, 0.48, 0.4)
        case .sky: return (0.62, 0.85, 1)
        case .black: return (0.06, 0.06, 0.08)
        }
    }
}

// MARK: - Seeded randomness so "Remix" gives a different but repeatable cut

struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed &+ 0x9E37_79B9_7F4A_7C15
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func unit() -> Double {
        Double(next() >> 11) / Double(1 << 53)
    }

    mutating func pick<T>(_ options: [(T, Double)]) -> T {
        let total = options.reduce(0) { $0 + $1.1 }
        var r = unit() * total
        for (value, weight) in options {
            r -= weight
            if r <= 0 { return value }
        }
        return options[options.count - 1].0
    }
}
