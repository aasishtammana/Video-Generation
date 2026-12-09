import Foundation
import Photos
import Vision
import CoreLocation
import CoreGraphics

// MARK: - User-facing options

/// Edit styles, each modelled on a kind of travel reel that is trending on Instagram.
enum ReelStyle: String, CaseIterable, Identifiable {
    /// One or two long, slow shots, speed ramps and a huge place-name reveal behind you.
    case cinematic
    /// A hook, then a flicker of dozens of shots (3 frames each), then a calm landing.
    case flash
    /// A hook, then one cut on every beat.
    case beat
    /// Day-by-day road-trip story with chapter labels and a mix of transitions.
    case story
    /// Soft, slow and dreamy, with dissolves and an elegant title.
    case chill

    var id: String { rawValue }

    var title: String {
        switch self {
        case .cinematic: return "Cinematic"
        case .flash: return "Flash"
        case .beat: return "Beat Sync"
        case .story: return "Story"
        case .chill: return "Dreamy"
        }
    }

    var blurb: String {
        switch self {
        case .cinematic: return "Long shots, speed ramps, giant title behind you"
        case .flash: return "Hook, then a flicker of every shot"
        case .beat: return "A cut on every beat"
        case .story: return "Day by day, with place labels"
        case .chill: return "Slow, soft and dreamy"
        }
    }

    var icon: String {
        switch self {
        case .cinematic: return "mountain.2.fill"
        case .flash: return "bolt.fill"
        case .beat: return "metronome.fill"
        case .story: return "map.fill"
        case .chill: return "cloud.sun.fill"
        }
    }

    /// Length that suits the style best (seconds).
    var suggestedLength: Int {
        switch self {
        case .cinematic: return 10
        case .flash: return 15
        case .beat: return 15
        case .story: return 30
        case .chill: return 20
        }
    }

    var suggestsDayLabels: Bool { self == .story }

    var params: StyleParams {
        switch self {
        case .cinematic:
            return StyleParams(bpm: 80, titleLook: .reveal, titleOccludes: true,
                               transitions: [(.dissolve, 3), (.lightLeak, 2), (.cut, 1)],
                               rampChance: 0.8, beatBumps: false)
        case .flash:
            return StyleParams(bpm: 120, titleLook: .punch, titleOccludes: true,
                               transitions: [(.cut, 3), (.zoomPunch, 2), (.whip(.left), 1), (.flash, 1), (.flip, 1)],
                               rampChance: 0.4, beatBumps: true)
        case .beat:
            return StyleParams(bpm: 128, titleLook: .type, titleOccludes: false,
                               transitions: [(.cut, 6), (.zoomPunch, 2), (.whip(.left), 1), (.whip(.up), 1),
                                             (.flip, 1), (.glitch, 1), (.flash, 1)],
                               rampChance: 0.3, beatBumps: true)
        case .story:
            return StyleParams(bpm: 120, titleLook: .rise, titleOccludes: true,
                               transitions: [(.cut, 3), (.zoomPunch, 2), (.whip(.left), 2), (.whip(.up), 1),
                                             (.flip, 1), (.spin, 1), (.flash, 1), (.lightLeak, 1)],
                               rampChance: 0.45, beatBumps: false)
        case .chill:
            return StyleParams(bpm: 90, titleLook: .elegant, titleOccludes: false,
                               transitions: [(.dissolve, 4), (.lightLeak, 2), (.cut, 1)],
                               rampChance: 0.3, beatBumps: false)
        }
    }
}

enum TitleLook: Equatable {
    case reveal     // huge condensed letters dissolving in (Cinematic)
    case punch      // big word slamming in (Flash)
    case type       // typewriter letters with an underline (Beat)
    case rise       // letters rising one by one (Story)
    case elegant    // airy serif fading in with widening spacing (Dreamy)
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

enum Look: String, CaseIterable, Identifiable {
    case natural, warm, film, mono

    var id: String { rawValue }

    var title: String {
        switch self {
        case .natural: return "Natural"
        case .warm: return "Golden"
        case .film: return "Film"
        case .mono: return "B&W"
        }
    }
}

struct ReelSettings {
    var startDate: Date = Calendar.current.date(byAdding: .day, value: -7, to: Date()) ?? Date()
    var endDate: Date = Date()
    var style: ReelStyle = .cinematic
    var look: Look = .natural
    var lengthSeconds: Int = 10
    var title: String = ""
    var subtitle: String = ""
    var showDayLabels: Bool = false
    var seed: UInt64 = 1
    /// The shot the user chose to open the reel with (nil = pick automatically).
    var openingID: String? = nil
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

enum WhipDirection: Equatable {
    case left, right, up, down
}

enum TransitionKind: Equatable {
    case cut
    case zoomPunch
    case whip(WhipDirection)
    case spin
    case flash
    case glitch
    case dissolve
    case flip        // the "upside-down" roll
    case lightLeak   // warm light washes across while dissolving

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

enum MotionKind: Equatable {
    case zoomIn
    case zoomOut
    case pan(dx: Double, dy: Double)  // direction of travel, unit-ish
    case parallax
    case still
}

/// How a video clip's playback speed changes over the segment.
enum SpeedCurve: Equatable {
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

enum TextStyle: Equatable {
    case title(TitleLook)   // the opening title
    case subtitle           // small line under the title
    case tag                // small vertical text at the end of a Cinematic title ("13,123 FT")
    case chapter            // "DAY 2 · KYOTO" label
}

struct TextOverlay {
    var text: String
    var style: TextStyle
    var start: Double
    var duration: Double
    /// The subject of the shot is drawn in front of this text.
    var behindSubject: Bool = false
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
