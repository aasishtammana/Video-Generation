import Foundation
import Photos
import Vision
import CoreLocation
import CoreGraphics

// MARK: - User-facing options

enum Vibe: String, CaseIterable, Identifiable {
    case chill, upbeat, hype

    var id: String { rawValue }

    var title: String {
        switch self {
        case .chill: return "Chill"
        case .upbeat: return "Upbeat"
        case .hype: return "Hype"
        }
    }

    var params: VibeParams {
        switch self {
        case .chill:
            return VibeParams(
                bpm: 90,
                photoBeats: [3, 3, 4],
                videoBeats: [4, 5, 6],
                burstChance: 0.0,
                transitions: [(.dissolve, 4), (.zoomPunch, 1), (.whip(.left), 1), (.cut, 2)],
                rampChance: 0.25,
                beatBumps: false
            )
        case .upbeat:
            return VibeParams(
                bpm: 120,
                photoBeats: [2, 2, 3],
                videoBeats: [3, 4, 5],
                burstChance: 0.25,
                transitions: [(.cut, 3), (.zoomPunch, 2), (.whip(.left), 1), (.whip(.up), 1),
                              (.flash, 1), (.spin, 1), (.dissolve, 1)],
                rampChance: 0.45,
                beatBumps: false
            )
        case .hype:
            return VibeParams(
                bpm: 128,
                photoBeats: [1, 2, 2],
                videoBeats: [2, 3, 4],
                burstChance: 0.45,
                transitions: [(.cut, 3), (.zoomPunch, 2), (.whip(.left), 1), (.whip(.right), 1),
                              (.whip(.up), 1), (.flash, 2), (.glitch, 1), (.spin, 2)],
                rampChance: 0.65,
                beatBumps: true
            )
        }
    }
}

struct VibeParams {
    var bpm: Double
    var photoBeats: [Int]
    var videoBeats: [Int]
    var burstChance: Double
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
    var vibe: Vibe = .upbeat
    var look: Look = .natural
    var lengthSeconds: Int = 30
    var title: String = ""
    var subtitle: String = ""
    var showDayLabels: Bool = true
    var seed: UInt64 = 1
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

enum TextStyle {
    case title          // big intro title, letters drop in
    case subtitle       // small line under the title
    case chapter        // "DAY 2 · KYOTO" label
}

struct TextOverlay {
    var text: String
    var style: TextStyle
    var start: Double
    var duration: Double
}

struct ReelPlan {
    var segments: [Segment]
    var texts: [TextOverlay]
    var duration: Double
    var beat: Double
    var look: Look
    var beatBumps: Bool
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
