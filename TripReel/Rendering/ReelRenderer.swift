import AVFoundation
import CoreImage
import Photos
import UIKit
import Vision

enum RenderError: LocalizedError {
    case writerFailed(String)
    case nothingToRender

    var errorDescription: String? {
        switch self {
        case .writerFailed(let message): return "Couldn't write the video: \(message)"
        case .nothingToRender: return "There were no shots to put in the reel."
        }
    }
}

/// Whether Skyline rise found a ridge for the title, and if not, why.
enum SkylineStatus: Equatable {
    /// The title doesn't use Skyline rise (or nobody has looked yet).
    case none
    case placed
    /// The opening shot has no clear skyline behind where the title goes.
    case noSky
    /// The name takes two lines; only a one-line title fits behind a ridge.
    case twoLines
    /// The style's frames (prints, panels) cover the sky.
    case frame
}

/// Renders a ReelPlan frame by frame into a 1080x1920, 30 fps H.264 file, or one frame at a time
/// for live playback (`preview`: smaller sources, Vision less often).
final class ReelRenderer {
    private(set) var plan: ReelPlan
    let fps: Int32 = 30
    let preview: Bool
    /// What the skyline check found (set once the frame the title starts on has been looked at).
    private(set) var skylineStatus: SkylineStatus = .none

    private let context = CIContext(options: [.cacheIntermediates: false])
    private let text = TextRenderer()
    private lazy var frames = Frames(text: text)
    /// Handwritten date for each shot (Photo Dump prints), by segment.
    private var segmentNotes: [Int: String] = [:]
    private var portalSkyCache: (segment: Int, t: Double, mask: CIImage?)? = nil
    private var photos: [Int: PhotoClip] = [:]
    private var videos: [Int: VideoClip] = [:]
    private var prepared: Set<Int> = []
    private var maskCache: (frame: Int, mask: CIImage?)? = nil
    private var skyCache: (frame: Int, mask: CIImage?)? = nil
    private var skylineTried = false
    /// Seconds spent in each stage of the last render (for the CI report).
    private(set) var timings: [String: Double] = [:]

    init(plan: ReelPlan, preview: Bool = false) {
        self.plan = plan
        self.preview = preview
        configureText()
    }

    private func configureText() {
        text.frame = plan.frame
        text.fontOverride = plan.titleFont
        text.colorOverride = plan.titleColor
        segmentNotes = [:]
        for overlay in plan.texts {
            guard case .note = overlay.style else { continue }
            if let i = plan.segments.firstIndex(where: { overlay.start >= $0.start && overlay.start < $0.end }) {
                segmentNotes[i] = overlay.text
            }
        }
    }

    func render(to url: URL, progress: @escaping (Double, CGImage?) -> Void) async throws {
        guard !plan.segments.isEmpty else { throw RenderError.nothingToRender }
        try? FileManager.default.removeItem(at: url)

        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(FX.width),
            AVVideoHeightKey: Int(FX.height),
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 16_000_000,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoMaxKeyFrameIntervalKey: 30,
            ] as [String: Any],
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: Int(FX.width),
                kCVPixelBufferHeightKey as String: Int(FX.height),
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
            ]
        )
        guard writer.canAdd(input) else { throw RenderError.writerFailed("can't add video input") }
        writer.add(input)
        guard writer.startWriting() else {
            throw RenderError.writerFailed(writer.error?.localizedDescription ?? "start failed")
        }
        writer.startSession(atSourceTime: .zero)

        let syncClock = CFAbsoluteTimeGetCurrent()
        await syncTitleToArms()
        timings["armsSync"] = CFAbsoluteTimeGetCurrent() - syncClock

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let totalFrames = max(1, Int((plan.duration * Double(fps)).rounded()))

        for frameIndex in 0..<totalFrames {
            try Task.checkCancellation()
            let t = Double(frameIndex) / Double(fps)
            var clock = CFAbsoluteTimeGetCurrent()
            func lap(_ name: String) {
                let now = CFAbsoluteTimeGetCurrent()
                timings[name, default: 0] += now - clock
                clock = now
            }
            try await prepareSources(around: t)
            lap("load")

            while !input.isReadyForMoreMediaData {
                if writer.status == .failed {
                    throw RenderError.writerFailed(writer.error?.localizedDescription ?? "writer failed")
                }
                try await Task.sleep(nanoseconds: 3_000_000)
            }
            guard let pool = adaptor.pixelBufferPool else {
                throw RenderError.writerFailed(writer.error?.localizedDescription ?? "no buffer pool")
            }
            lap("writerWait")
            var maybeBuffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &maybeBuffer)
            guard let buffer = maybeBuffer else { throw RenderError.writerFailed("out of memory") }

            autoreleasepool {
                let image = composeFrame(at: t, frameIndex: frameIndex)
                lap("compose")
                context.render(image, to: buffer, bounds: FX.canvas, colorSpace: colorSpace)
                lap("render")
            }
            if !adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frameIndex), timescale: fps)) {
                throw RenderError.writerFailed(writer.error?.localizedDescription ?? "append failed")
            }
            lap("append")
            if frameIndex % 6 == 0 {
                var peek: CGImage? = nil
                if frameIndex % 12 == 0 {
                    // A small copy of the frame for the live preview on the progress screen.
                    let small = CIImage(cvPixelBuffer: buffer)
                        .transformed(by: CGAffineTransform(scaleX: 0.3, y: 0.3))
                    peek = context.createCGImage(small, from: small.extent)
                }
                progress(Double(frameIndex) / Double(totalFrames), peek)
                lap("preview")
            }
        }

        input.markAsFinished()
        await writer.finishWriting()
        photos.removeAll()
        videos.removeAll()
        if writer.status != .completed {
            throw RenderError.writerFailed(writer.error?.localizedDescription ?? "finish failed")
        }
        progress(1, nil)
    }

    /// One frame of the reel, small, for the editor (no video file written).
    func poster(at t: Double, scale: CGFloat = 0.4) async -> CGImage? {
        guard !plan.segments.isEmpty else { return nil }
        let t = min(max(0, t), max(0, plan.duration - 0.6))
        try? await prepareSources(around: t)
        let frameIndex = Int((t * Double(fps)).rounded())
        var result: CGImage? = nil
        autoreleasepool {
            let image = composeFrame(at: t, frameIndex: frameIndex)
            let small = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            result = context.createCGImage(small, from: small.extent)
        }
        photos.removeAll()
        videos.removeAll()
        prepared.removeAll()
        return result
    }

    // MARK: - Timeline

    private func inPad(_ i: Int) -> Double {
        i > 0 ? plan.segments[i].transitionIn.duration / 2 : 0
    }

    private func outPad(_ i: Int) -> Double {
        i + 1 < plan.segments.count ? plan.segments[i + 1].transitionIn.duration / 2 : 0
    }

    private func owner(at t: Double) -> Int {
        for (i, segment) in plan.segments.enumerated() where t < segment.end {
            return i
        }
        return plan.segments.count - 1
    }

    /// Loads the shots needed now or in the next half second, and frees the ones that are done.
    private func prepareSources(around t: Double) async throws {
        for i in plan.segments.indices {
            let segment = plan.segments[i]
            let visibleFrom = segment.start - inPad(i)
            let visibleTo = segment.end + outPad(i) + (plan.frame == .split ? 0.8 : 0)
            if visibleTo < t - 0.05 {
                if prepared.contains(i) {
                    photos[i] = nil
                    videos[i] = nil
                    prepared.remove(i)
                }
                continue
            }
            if visibleFrom > t + 0.5 { break }
            if !prepared.contains(i) {
                prepared.insert(i)
                await load(i, at: t)
            }
        }
    }

    private func load(_ i: Int, at t: Double? = nil) async {
        let segment = plan.segments[i]
        let asset = segment.item.asset
        if segment.item.kind == .video && segment.duration >= 0.3 {
            var before = segment.speed.sourceOffset(u: -inPad(i) - 0.1, duration: segment.duration)
            let after = segment.speed.sourceOffset(u: segment.duration + outPad(i) + 0.1, duration: segment.duration)
            // Live playback that starts part-way into the shot reads from there.
            if preview, let t, t - segment.start > 0.2 {
                before = max(before, segment.speed.sourceOffset(u: t - segment.start, duration: segment.duration) - 0.1)
            }
            let smooth: Bool
            switch segment.speed {
            case .constant(let s): smooth = s < 0.95
            case .ramp(let base, let peak): smooth = min(base, peak) < 0.95
            }
            if let clip = await VideoClip.open(asset, from: segment.sourceStart + before,
                                               to: segment.sourceStart + after, smooth: smooth && !preview,
                                               maxSide: preview ? 1280 : nil) {
                videos[i] = clip
                return
            }
            // Couldn't stream it: fall back to a still of the clip.
        }
        // Flicker shots are on screen for 3 frames: a smaller copy loads much faster.
        let side: CGFloat = preview ? (segment.duration < 0.3 ? 900 : 1600) : (segment.duration < 0.3 ? 1500 : 2600)
        photos[i] = await PhotoClip.load(asset, wantMask: segment.motion == .parallax, context: context, side: side,
                                         cached: preview)
    }

    // MARK: - Live playback

    /// The title that rises from behind the skyline, if the plan has one.
    var skylineTitle: TextOverlay? {
        plan.texts.first { $0.titleMotion == .skyline }
    }

    /// True when `other` cuts the same shots at the same times (only words, colour or the
    /// title changed), so this renderer can show it without loading anything again.
    func sameCut(as other: ReelPlan) -> Bool {
        guard other.segments.count == plan.segments.count, other.frame == plan.frame else { return false }
        for (a, b) in zip(plan.segments, other.segments) {
            guard a.item.id == b.item.id, abs(a.start - b.start) < 0.0005, abs(a.duration - b.duration) < 0.0005,
                  abs(a.sourceStart - b.sourceStart) < 0.0005, a.speed == b.speed, a.motion == b.motion,
                  a.transitionIn == b.transitionIn else { return false }
        }
        return true
    }

    /// Takes the words, colour and title of `other` (a plan with the same cut), keeping what's loaded.
    func update(_ other: ReelPlan) {
        plan = other
        configureText()
        skylineTried = false
        skylineStatus = .none
        text.skylineBaseline = nil
        text.skylineMaxSize = nil
        portalSkyCache = nil
    }

    /// Looks for the skyline on the frame the title starts on (loading what it needs), so the
    /// title rises behind the ridge from its first frame. Call it before the renderer plays live,
    /// or with `skylineCheckBlocking` on the player's own queue.
    @discardableResult
    func skylineCheck() async -> SkylineStatus {
        skylineTried = false
        text.skylineBaseline = nil
        text.skylineMaxSize = nil
        guard let title = skylineTitle, !plan.segments.isEmpty else {
            skylineStatus = .none
            skylineTried = true
            return .none
        }
        let t = min(title.start, max(0, plan.duration - 0.05))
        try? await prepareSources(around: t)
        let (raw, k) = rawFrame(at: t)
        placeSkylineTitle(at: max(t, title.start), raw: raw, frameIndex: Int((t * Double(fps)).rounded()), owner: k)
        return skylineStatus
    }

    /// Loads what the first moments from `t` need, before the renderer plays live.
    func prepareLive(around t: Double) async {
        try? await prepareSources(around: max(0, t))
    }

    private final class Box<T>: @unchecked Sendable {
        var value: T
        init(_ value: T) { self.value = value }
    }

    /// Runs async work and waits for it. Only from threads outside Swift's own pool (AVFoundation's
    /// compositing thread, a dispatch queue): waiting there can't hold up the tasks it waits for.
    private func blocking(_ work: @escaping () async -> Void) {
        let done = DispatchSemaphore(value: 0)
        Task.detached(priority: .userInitiated) {
            await work()
            done.signal()
        }
        done.wait()
    }

    /// `skylineCheck`, waited for (on the live player's queue).
    func skylineCheckBlocking() -> SkylineStatus {
        let box = Box(SkylineStatus.none)
        blocking { box.value = await self.skylineCheck() }
        return box.value
    }

    /// True when a shot visible around `t` hasn't been loaded yet.
    private func needsLoading(around t: Double) -> Bool {
        for i in plan.segments.indices {
            let segment = plan.segments[i]
            let visibleFrom = segment.start - inPad(i)
            let visibleTo = segment.end + outPad(i) + (plan.frame == .split ? 0.8 : 0)
            if visibleTo < t - 0.05 {
                if prepared.contains(i) { return true }
                continue
            }
            if visibleFrom > t + 0.5 { break }
            if !prepared.contains(i) { return true }
        }
        return false
    }

    private var prefetched: Set<String> = []

    /// Starts loading the shots of the next few seconds in the background, so the cuts don't stall.
    private func prefetch(after t: Double) {
        for i in plan.segments.indices {
            let segment = plan.segments[i]
            if segment.start - inPad(i) > t + 2.5 { break }
            guard segment.end > t, !prepared.contains(i) else { continue }
            let asset = segment.item.asset
            let isVideo = segment.item.kind == .video && segment.duration >= 0.3
            let side: CGFloat = segment.duration < 0.3 ? 900 : 1600
            let key = "\(asset.localIdentifier)|\(isVideo)|\(side)"
            guard !prefetched.contains(key) else { continue }
            prefetched.insert(key)
            let wantMask = segment.motion == .parallax
            let context = self.context
            Task.detached(priority: .utility) {
                if isVideo {
                    _ = await PhotoLoader.cachedAVAsset(for: asset)
                } else {
                    _ = await PhotoClip.load(asset, wantMask: wantMask, context: context, side: side, cached: true)
                }
            }
        }
    }

    /// One frame for live playback, in canvas pixels (1080 x 1920). Loads what it needs and
    /// waits for it, so call it only from the player's compositing thread.
    func liveFrame(at time: Double) -> CIImage {
        guard !plan.segments.isEmpty else { return FX.black() }
        let t = min(max(0, time), max(0, plan.duration - 0.001))
        if needsLoading(around: t) {
            blocking { try? await self.prepareSources(around: t) }
        }
        // After a seek, a clip may have to start reading again from the new spot.
        for (i, clip) in videos {
            guard plan.segments.indices.contains(i) else { continue }
            let segment = plan.segments[i]
            let u = t - segment.start
            guard u > -inPad(i) - 0.05, u < segment.duration + outPad(i) + 0.05 else { continue }
            let sourceTime = segment.sourceStart + segment.speed.sourceOffset(u: u, duration: segment.duration)
            if !clip.canServe(sourceTime) {
                let end = segment.sourceStart + segment.speed.sourceOffset(u: segment.duration + outPad(i) + 0.1,
                                                                          duration: segment.duration)
                let asset = segment.item.asset
                let box = Box<VideoClip?>(nil)
                blocking {
                    box.value = await VideoClip.open(asset, from: sourceTime - 0.1, to: end, smooth: false, maxSide: 1280)
                }
                if let reopened = box.value { videos[i] = reopened }
            }
        }
        prefetch(after: t)
        return composeFrame(at: t, frameIndex: Int((t * Double(fps)).rounded()))
    }

    // MARK: - Frames

    /// The shots (and the transition between them) at `t`, before any text, grade or frame.
    private func rawFrame(at t: Double) -> (image: CIImage, owner: Int) {
        let k = owner(at: t)
        let segments = plan.segments
        let frame: CIImage

        if k > 0, segments[k].transitionIn != .cut,
           t < segments[k].start + inPad(k) {
            let d = segments[k].transitionIn.duration
            let p = (t - (segments[k].start - d / 2)) / d
            frame = transition(segments[k].transitionIn, from: k - 1, to: k, p: p, t: t)
        } else if k + 1 < segments.count, segments[k + 1].transitionIn != .cut,
                  t >= segments[k + 1].start - inPad(k + 1) {
            let d = segments[k + 1].transitionIn.duration
            let p = (t - (segments[k + 1].start - d / 2)) / d
            frame = transition(segments[k + 1].transitionIn, from: k, to: k + 1, p: p, t: t)
        } else {
            frame = shot(k, at: t)
        }
        return (frame, k)
    }

    private func composeFrame(at t: Double, frameIndex: Int) -> CIImage {
        let (raw, k) = rawFrame(at: t)
        let segments = plan.segments
        var frame = raw
        placeSkylineTitle(at: t, raw: raw, frameIndex: frameIndex, owner: k)
        let layers = text.layers(plan.texts, at: t, beat: plan.beat, reelDuration: plan.duration)
        if let skyText = layers.sky {
            // The title lives between the sky and the land: show it only where there's sky,
            // and put it in before the grade so it takes the same colour, haze and grain.
            let isVideo = plan.segments[k].item.kind == .video
            var clipped = skyText
            if let mask = skyMask(for: raw, frameIndex: frameIndex, isVideo: isVideo) {
                clipped = skyText.applyingFilter("CIBlendWithMask", parameters: [
                    "inputBackgroundImage": CIImage.empty(),
                    "inputMaskImage": mask,
                ])
            }
            frame = clipped.composited(over: frame).cropped(to: FX.canvas)
        }
        frame = FX.applyLook(plan.look, to: frame, frame: frameIndex)
        frame = frames.apply(plan.frame, to: frame, t: t, frameIndex: frameIndex, segmentIndex: k,
                             shotDate: segments[k].item.date, shotTime: max(0, t - segments[k].start))
        // Text Portal: the shot plays inside giant letters over a dark, blurred copy of itself.
        if let portal = plan.texts.first(where: {
            if case .title(.portal) = $0.style { return t >= $0.start && t < $0.start + $0.duration }
            return false
        }), let mask = text.portalMask(portal, local: t - portal.start) {
            let dim = FX.colorMatrix(FX.gaussian(frame, sigma: 16), r: 0.3, g: 0.3, b: 0.3)
            frame = frame.applyingFilter("CIBlendWithMask", parameters: [
                "inputBackgroundImage": dim,
                "inputMaskImage": mask,
            ]).cropped(to: FX.canvas)
        }
        let behindText = layers.behind
        if let behind = behindText {
            let graded = frame
            frame = behind.composited(over: frame)
            // Put the subject back in front of the title.
            let isVideo = plan.segments[k].item.kind == .video
            if let mask = subjectMask(for: raw, frameIndex: frameIndex, isVideo: isVideo) {
                let subject = graded.applyingFilter("CIBlendWithMask", parameters: [
                    "inputBackgroundImage": CIImage.empty(),
                    "inputMaskImage": mask,
                ])
                frame = subject.composited(over: frame)
            }
        } else {
            maskCache = nil
        }
        if let front = layers.front {
            frame = front.composited(over: frame)
        }

        // Fade out over the last half second.
        let remaining = plan.duration - t
        if remaining < 0.5 {
            frame = FX.fadeToBlack(frame, amount: 1 - remaining / 0.5)
        }
        return FX.finish(frame)
    }

    private func transition(_ kind: TransitionKind, from a: Int, to b: Int, p: Double, t: Double) -> CIImage {
        let p = FX.clamp(p)
        switch kind {
        case .cut:
            return p < 0.5 ? shot(a, at: t) : shot(b, at: t)

        case .zoomPunch:
            if p < 0.5 {
                let q = p * 2
                let image = FX.scaled(shot(a, at: t), by: CGFloat(1 + 0.6 * FX.easeIn(q)))
                return FX.zoomBlur(image.cropped(to: FX.canvas), amount: 28 * FX.easeIn(q))
            } else {
                let q = (p - 0.5) * 2
                let image = FX.scaled(shot(b, at: t), by: CGFloat(1.45 - 0.45 * FX.easeOut(q)))
                return FX.zoomBlur(image.cropped(to: FX.canvas), amount: 28 * (1 - FX.easeOut(q)))
            }

        case .whip(let direction):
            let e = CGFloat(FX.easeInOut(p))
            var vx: CGFloat = 0, vy: CGFloat = 0
            var angle = 0.0
            switch direction {
            case .left: vx = -FX.width
            case .right: vx = FX.width
            case .up: vy = FX.height; angle = Double.pi / 2
            case .down: vy = -FX.height; angle = Double.pi / 2
            }
            let outgoing = FX.translated(shot(a, at: t), x: vx * e, y: vy * e)
            let incoming = FX.translated(shot(b, at: t), x: -vx * (1 - e), y: -vy * (1 - e))
            let combined = incoming.composited(over: outgoing).cropped(to: FX.canvas)
            return FX.motionBlur(combined, radius: 90 * sin(Double.pi * p), angle: angle)

        case .spin:
            let maxAngle = 0.45
            if p < 0.5 {
                let q = FX.easeIn(p * 2)
                let image = FX.rotated(shot(a, at: t), by: CGFloat(maxAngle * q), scale: CGFloat(1 + 0.35 * q))
                return FX.zoomBlur(image, amount: 22 * q)
            } else {
                let q = 1 - FX.easeOut((p - 0.5) * 2)
                let image = FX.rotated(shot(b, at: t), by: CGFloat(-maxAngle * q), scale: CGFloat(1 + 0.35 * q))
                return FX.zoomBlur(image, amount: 22 * q)
            }

        case .flash:
            let base = p < 0.5 ? shot(a, at: t) : shot(b, at: t)
            let strength = pow(1 - abs(2 * p - 1), 1.6)
            return FX.flash(base, amount: 0.92 * strength)

        case .glitch:
            let base = p < 0.5 ? shot(a, at: t) : shot(b, at: t)
            let strength = 1 - abs(2 * p - 1)
            let jolt = FX.scaled(base, by: CGFloat(1 + 0.05 * strength)).cropped(to: FX.canvas)
            return FX.rgbSplit(jolt, offset: CGFloat(38 * strength))

        case .flip:
            // The "upside-down" roll: spin out half a turn, spin in the other half.
            if p < 0.5 {
                let q = FX.easeIn(p * 2)
                let image = FX.rotated(shot(a, at: t), by: CGFloat(Double.pi / 2 * q), scale: CGFloat(1 + 0.9 * q))
                return FX.zoomBlur(image, amount: 26 * q)
            } else {
                let q = 1 - FX.easeOut((p - 0.5) * 2)
                let image = FX.rotated(shot(b, at: t), by: CGFloat(-Double.pi / 2 * q), scale: CGFloat(1 + 0.9 * q))
                return FX.zoomBlur(image, amount: 26 * q)
            }

        case .lightLeak:
            let from = shot(a, at: t)
            let to = shot(b, at: t)
            let mixed = from.applyingFilter("CIDissolveTransition", parameters: [
                "inputTargetImage": to,
                "inputTime": FX.easeInOut(p),
            ]).cropped(to: FX.canvas)
            return FX.lightLeak(mixed, progress: p)

        case .dissolve:
            let from = shot(a, at: t)
            let to = shot(b, at: t)
            return from.applyingFilter("CIDissolveTransition", parameters: [
                "inputTargetImage": to,
                "inputTime": FX.easeInOut(p),
            ]).cropped(to: FX.canvas)

        case .skyPortal:
            return skyPortal(from: a, to: b, p: p, t: t)

        case .zoomThrough:
            // Fly into the middle of A while B grows out of it.
            let e = FX.easeIn(p)
            let outgoing = FX.scaled(shot(a, at: t), by: CGFloat(1 + 2.4 * e)).cropped(to: FX.canvas)
            let grow = FX.easeOut(FX.clamp((p - 0.12) / 0.88))
            let sB = CGFloat(0.28 + 0.72 * grow)
            let incoming = FX.scaled(shot(b, at: t), by: sB)
            let over = incoming.composited(over: outgoing).cropped(to: FX.canvas)
            // Soft round edge around B while it's small, gone by the end.
            let r = FX.width / 2 * sB
            let full = CGFloat(FX.easeIn(FX.clamp((p - 0.55) / 0.45)))
            let edge = CIFilter(name: "CIRadialGradient", parameters: [
                "inputCenter": CIVector(x: FX.center.x, y: FX.center.y),
                "inputRadius0": r * 0.7 + full * 2000,
                "inputRadius1": r * 1.02 + full * 2400,
                "inputColor0": CIColor(red: 1, green: 1, blue: 1, alpha: 1),
                "inputColor1": CIColor(red: 0, green: 0, blue: 0, alpha: 1),
            ])?.outputImage?.cropped(to: FX.canvas)
            let reveal = FX.clamp((p - 0.12) / 0.3)
            var mixed = outgoing
            if let edge {
                let mask = FX.colorMatrix(edge, r: CGFloat(reveal), g: CGFloat(reveal), b: CGFloat(reveal))
                mixed = over.applyingFilter("CIBlendWithMask", parameters: [
                    "inputBackgroundImage": outgoing,
                    "inputMaskImage": mask,
                ]).cropped(to: FX.canvas)
            }
            return FX.zoomBlur(mixed, amount: 26 * sin(Double.pi * p))

        case .lumaFade:
            // B shows up in A's brightest parts first, then everywhere.
            let from = shot(a, at: t)
            let to = shot(b, at: t)
            let k: CGFloat = 4
            let th = CGFloat(1.4 * FX.easeInOut(p))
            let bias = -k * (1 - th)
            let luma = CIVector(x: 0.299 * k, y: 0.587 * k, z: 0.114 * k, w: 0)
            let mask = FX.gaussian(from.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": luma, "inputGVector": luma, "inputBVector": luma,
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
                "inputBiasVector": CIVector(x: bias, y: bias, z: bias, w: 0),
            ]).applyingFilter("CIColorClamp"), sigma: 6)
            return to.applyingFilter("CIBlendWithMask", parameters: [
                "inputBackgroundImage": from,
                "inputMaskImage": mask,
            ]).cropped(to: FX.canvas)

        case .drop:
            if plan.frame == .prints {
                // The next print falls onto the pile, straightening as it lands.
                let lower = printParts(a, at: t)
                let upper = printParts(b, at: t)
                let q = FX.easeOut(p / 0.85)
                let background = lower.background.applyingFilter("CIDissolveTransition", parameters: [
                    "inputTargetImage": upper.background,
                    "inputTime": FX.easeInOut(p),
                ])
                let paper = FrameGeometry.printPaper
                let falling = FX.translated(FX.turned(upper.print, by: CGFloat(1 - q) * 0.2,
                                                      scale: CGFloat(1.35 - 0.35 * q),
                                                      around: CGPoint(x: paper.midX, y: paper.midY)),
                                            x: 0, y: CGFloat(1 - q) * 160)
                return FX.opacity(falling, FX.clamp(p / 0.22))
                    .composited(over: lower.print.composited(over: background)).cropped(to: FX.canvas)
            }
            let q = FX.easeOut(p)
            let incoming = FX.scaled(shot(b, at: t), by: CGFloat(1.2 - 0.2 * q)).cropped(to: FX.canvas)
            return FX.opacity(incoming, FX.clamp(p / 0.4)).composited(over: shot(a, at: t)).cropped(to: FX.canvas)
        }
    }

    /// Sky Portal: the camera tilts up, A's land sinks out of frame (motion blurred) while the
    /// next shot opens up in A's sky and takes over. Without a sky it becomes an upward whip.
    private func skyPortal(from a: Int, to b: Int, p: Double, t: Double) -> CIImage {
        let from = shot(a, at: t)
        var skyMask: CIImage? = nil
        // One look at A's sky per transition (it moves very little in 0.75 s); the edge is
        // snapped to each frame.
        if let cache = portalSkyCache, cache.segment == a {
            skyMask = cache.mask.map { SkyMask.snap($0, to: from, canvas: FX.canvas) }
        } else {
            var coarse: CIImage? = nil
            if let sky = SkyMask.analyse(from, canvas: FX.canvas, context: context), sky.fraction > 0.05 {
                coarse = sky.image(canvas: FX.canvas)
            }
            portalSkyCache = (a, t, coarse)
            skyMask = coarse.map { SkyMask.snap($0, to: from, canvas: FX.canvas) }
        }
        guard let sky = skyMask else {
            return transition(.whip(.up), from: a, to: b, p: p, t: t)
        }
        // B travels down with the same camera move, settling as the land leaves.
        let settle = CGFloat(1 - FX.easeOut(p))
        let to = FX.translated(FX.scaled(shot(b, at: t), by: 1 + 0.12 * settle), x: 0, y: FX.height * 0.055 * settle)
            .composited(over: FX.black()).cropped(to: FX.canvas)
        let q1 = CGFloat(min(1, 1.2 * FX.easeInOut(p / 0.45)))
        let reveal = FX.colorMatrix(sky, r: q1, g: q1, b: q1)
        var behind = to.applyingFilter("CIBlendWithMask", parameters: [
            "inputBackgroundImage": from,
            "inputMaskImage": reveal,
        ]).cropped(to: FX.canvas)
        behind = behind.applyingFilter("CIDissolveTransition", parameters: [
            "inputTargetImage": to,
            "inputTime": FX.easeInOut((p - 0.25) / 0.4),
        ]).cropped(to: FX.canvas)
        // A's land drops away, faster and faster.
        let x = FX.clamp(p / 0.95)
        let drop = CGFloat(x * x * x) * FX.height * 1.05
        let speed = 3 * x * x * Double(FX.height) * 1.05 / (0.95 * 0.75 * 30)
        let landMask = sky.applyingFilter("CIColorInvert")
        var land = from.applyingFilter("CIBlendWithMask", parameters: [
            "inputBackgroundImage": CIImage.empty(),
            "inputMaskImage": landMask,
        ]).cropped(to: FX.canvas)
        land = FX.translated(land, x: 0, y: -drop)
        if speed > 2 {
            land = land.clampedToExtent().applyingFilter("CIMotionBlur", parameters: [
                "inputRadius": min(120, speed * 0.35),
                "inputAngle": Double.pi / 2,
            ]).cropped(to: FX.canvas.offsetBy(dx: 0, dy: -drop))
        }
        return land.composited(over: behind).cropped(to: FX.canvas)
    }

    /// Photo Dump: a shot's print and its blurred background.
    private func printParts(_ i: Int, at t: Double) -> (background: CIImage, print: CIImage) {
        frames.printParts(baseShot(i, at: t), segmentIndex: i, note: segmentNotes[i])
    }

    /// One shot with its per-shot frame (prints, split screen) and the mono opening.
    private func shot(_ i: Int, at t: Double) -> CIImage {
        switch plan.frame {
        case .prints:
            let parts = printParts(i, at: t)
            return parts.print.composited(over: parts.background).cropped(to: FX.canvas)
        case .split:
            let local = t - plan.segments[i].start
            var previous: CIImage? = nil
            if i > 0 && local > -0.01 && local < 0.75 {
                // The last shot's panels stay underneath while the new ones slide in.
                previous = baseShot(i - 1, at: plan.segments[i - 1].end - 0.001)
            }
            return frames.split(baseShot(i, at: t), local: local, segmentIndex: i, previous: previous)
        default:
            return baseShot(i, at: t)
        }
    }

    /// One shot, placed and moving, at time `t` (may be slightly outside its slot during transitions).
    private func baseShot(_ i: Int, at t: Double) -> CIImage {
        let picture = placedShot(i, at: t)
        guard i == 0 && plan.monoHook else { return picture }
        return picture.applyingFilter("CIColorControls", parameters: [
            "inputSaturation": 0.0, "inputContrast": 1.12, "inputBrightness": 0.0,
        ])
    }

    private func placedShot(_ i: Int, at t: Double) -> CIImage {
        let segment = plan.segments[i]
        let u = t - segment.start
        let x = u / max(segment.duration, 0.01)
        let item = segment.item

        var zoom: CGFloat = 1
        var frac: CGPoint? = nil
        var source: CIImage? = nil
        var parallaxMask: CIImage? = nil

        if let video = videos[i] {
            let sourceTime = segment.sourceStart + segment.speed.sourceOffset(u: u, duration: segment.duration)
            source = video.frame(at: sourceTime)
            zoom = CGFloat(1.0 + 0.07 * FX.clamp(x, -0.2, 1.2))
        } else if let photo = photos[i] {
            source = photo.image
            parallaxMask = segment.motion == .parallax ? photo.subjectMask : nil
            let xc = FX.clamp(x, -0.25, 1.25)
            switch segment.motion {
            case .zoomIn:
                zoom = CGFloat(1.0 + 0.13 * xc)
            case .zoomOut:
                zoom = CGFloat(1.17 - 0.14 * xc)
            case .still:
                zoom = 1.03
            case .parallax:
                zoom = CGFloat(1.03 + 0.05 * xc)
            case .pan(let dx, let dy):
                zoom = 1.06
                if let image = source {
                    let room = FX.room(extent: image.extent, zoom: zoom)
                    let centre = FX.frac(centering: item.focus, extent: image.extent, zoom: zoom)
                    // Glide at most ~420 px per second, but never past the edge.
                    let travelX = room.width > 1 ? min(0.8, 420 * segment.duration / Double(room.width)) : 0
                    let travelY = room.height > 1 ? min(0.8, 420 * segment.duration / Double(room.height)) : 0
                    var fx = Double(centre.x) + dx * (xc - 0.5) * travelX
                    var fy = Double(centre.y) + dy * (xc - 0.5) * travelY
                    // Keep the whole move inside the image.
                    fx = FX.clamp(fx, 0, 1)
                    fy = FX.clamp(fy, 0, 1)
                    frac = CGPoint(x: fx, y: fy)
                }
            }
        }

        guard let image = source else { return FX.black() }

        if plan.beatBumps {
            zoom *= CGFloat(beatBump(at: t, segmentStart: segment.start))
        }

        let placeFrac = frac ?? FX.frac(centering: item.focus, extent: image.extent, zoom: zoom)
        var placed = FX.place(image, zoom: zoom, frac: placeFrac)

        if let mask = parallaxMask {
            // Background drifts slowly and softens; the subject grows faster, popping forward.
            let xc = FX.clamp(x, -0.25, 1.25)
            let background = FX.gaussian(placed.cropped(to: FX.canvas), sigma: 2.0 * FX.clamp(xc))
            let fgZoom = zoom * CGFloat(1 + 0.11 * xc)
            let cutout = image.applyingFilter("CIBlendWithMask", parameters: [
                "inputBackgroundImage": CIImage.empty(),
                "inputMaskImage": mask,
            ])
            let fgFrac = FX.frac(centering: item.focus, extent: image.extent, zoom: fgZoom)
            let foreground = FX.place(cutout, zoom: fgZoom, frac: fgFrac)
            placed = foreground.composited(over: background)
        }
        return FX.finish(placed)
    }

    /// The summit move: when the opening shot is a video of someone raising their arms, the
    /// Cinematic title starts rising as the hands go up. Samples the part of the clip the reel
    /// shows (6 per second), finds the moment the wrists climb from below the chest to about
    /// shoulder height, and moves the title (and its tag) there. Leaves the plan alone when
    /// there's no such moment.
    private func syncTitleToArms() async {
        guard let ti = plan.texts.firstIndex(where: { $0.titleMotion == .skyline }) else { return }
        let segment = plan.segments[0]
        guard segment.item.kind == .video, segment.duration >= 2.5,
              let avAsset = await PhotoLoader.avAsset(for: segment.item.asset, timeout: 15) else { return }
        let generator = AVAssetImageGenerator(asset: avAsset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 640, height: 640)
        let tolerance = CMTime(value: 1, timescale: 20)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance

        var heights: [(u: Double, h: Double)] = []
        var u = 0.0
        while u < segment.duration - 0.8 {
            if Task.isCancelled { return }
            let source = segment.sourceStart + segment.speed.sourceOffset(u: u, duration: segment.duration)
            if let image = try? await generator.image(at: CMTime(seconds: max(0, source), preferredTimescale: 600)).image,
               let h = Self.armHeight(in: image) {
                heights.append((u, h))
            } else if VisionRunner.isUnavailable {
                return
            }
            u += 1.0 / 6
        }
        // Arms down (wrists below ~40% of the way from hips to shoulders), then up past 65%.
        var sawDown = false
        var raisedAt: Double? = nil
        for sample in heights {
            if sample.h < 0.4 { sawDown = true }
            if sawDown && sample.h > 0.65 { raisedAt = sample.u; break }
        }
        guard let up = raisedAt else { return }
        let oldStart = plan.texts[ti].start
        let end = oldStart + plan.texts[ti].duration
        // The title starts climbing a beat before the arms reach the top.
        let start = min(max(0.3, up - 0.35), end - 1.6)
        for i in plan.texts.indices {
            let text = plan.texts[i]
            let isTitle = i == ti
            var isTag = false
            if case .tag = text.style { isTag = true }
            guard isTitle || (isTag && abs(text.start - oldStart - 0.35) < 0.01) else { continue }
            let newStart = start + (isTitle ? 0 : 0.35)
            plan.texts[i].duration = max(0.8, text.start + text.duration - newStart)
            plan.texts[i].start = newStart
        }
    }

    /// How high the wrists are, from the hips (0) to the shoulders (1) and above, for the most
    /// confident person in the image; nil if no one's arms can be seen.
    private static func armHeight(in image: CGImage) -> Double? {
        let request = VNDetectHumanBodyPoseRequest()
        let handler = VNImageRequestHandler(cgImage: image, orientation: .up, options: [:])
        guard VisionRunner.perform(request, on: handler, timeout: 3),
              let body = request.results?.max(by: { $0.confidence < $1.confidence }),
              let points = try? body.recognizedPoints(.all) else { return nil }
        func point(_ name: VNHumanBodyPoseObservation.JointName) -> CGPoint? {
            guard let p = points[name], p.confidence > 0.3 else { return nil }
            return p.location
        }
        var best: Double? = nil
        typealias Joint = VNHumanBodyPoseObservation.JointName
        let arms: [(Joint, Joint, Joint)] = [(.leftWrist, .leftShoulder, .leftHip), (.rightWrist, .rightShoulder, .rightHip)]
        for (wristName, shoulderName, hipName) in arms {
            guard let wrist = point(wristName), let shoulder = point(shoulderName) else { continue }
            // Without a visible hip, assume a torso as long as the shoulders are wide.
            let hipY = point(hipName)?.y ?? (shoulder.y - 0.25)
            let torso = shoulder.y - hipY          // Vision's y grows upwards
            guard torso > 0.02 else { continue }
            let h = Double((wrist.y - hipY) / torso)
            best = max(best ?? h, h)
        }
        return best
    }

    /// On the frame the Cinematic title starts, looks for a skyline behind where the title
    /// will be. If there is one, the title rises from behind the land and rests sunk about a
    /// fifth of its height behind the ridge (people stand in front of it); if not, it keeps
    /// the classic reveal.
    private func placeSkylineTitle(at t: Double, raw: CIImage, frameIndex: Int, owner k: Int) {
        guard !skylineTried else { return }
        guard let title = skylineTitle else {
            skylineTried = true
            skylineStatus = .none
            return
        }
        guard t >= title.start - 0.001 else { return }
        skylineTried = true
        skylineStatus = .noSky
        // Prints and panels cover the sky.
        if plan.frame == .prints || plan.frame == .split {
            skylineStatus = .frame
            return
        }
        // Only a one-line name fits behind a ridge.
        if text.titleMetrics(title.text, look: .reveal).lines > 1 {
            skylineStatus = .twoLines
            return
        }
        AutoTest.trace("  skyline: looking at the frame at \(String(format: "%.2f", t)) s")
        let clock = CFAbsoluteTimeGetCurrent()
        defer { timings["skyline", default: 0] += CFAbsoluteTimeGetCurrent() - clock }
        guard let sky = SkyMask.analyse(raw, canvas: FX.canvas, context: context) else {
            AutoTest.trace("  skyline: couldn't read the frame")
            return
        }
        AutoTest.trace("  skyline: sky \(String(format: "%.2f", sky.fraction)) in \(String(format: "%.2f", CFAbsoluteTimeGetCurrent() - clock)) s")
        guard sky.fraction > 0.06 && sky.fraction < 0.85 else { return }
        var person: [UInt8]? = nil
        let isVideo = plan.segments[k].item.kind == .video
        if let mask = subjectMask(for: raw, frameIndex: frameIndex, isVideo: isVideo) {
            person = SkyMask.gray(of: mask, canvas: FX.canvas, width: sky.width, height: sky.height, context: context)
        }
        let toSmall = CGFloat(sky.width) / FX.width
        func skyline(width: CGFloat) -> CGFloat {
            // Land behind the middle 70% of the title, from the top of the frame.
            let x0 = (FX.width - width) / 2 + width * 0.15, x1 = (FX.width + width) / 2 - width * 0.15
            let row = sky.skylineRow(from: Int(x0 * toSmall), to: Int(x1 * toSmall), person: person)
            return CGFloat(row) * FX.height / CGFloat(sky.height)
        }
        var metrics = text.titleMetrics(title.text, look: .reveal)
        var skylineY = skyline(width: metrics.width)
        AutoTest.trace("  skyline: ridge at \(Int(skylineY)) px, title cap \(Int(metrics.capHeight)) px, person \(person != nil)")
        // Needs real sky above the ridge and land that isn't just the bottom edge.
        guard skylineY > FX.height * 0.12, skylineY < FX.height * 0.8 else { return }
        // The letters sink a fifth of their height behind the ridge, and the tag sits above
        // them: shrink the title until it fits in the sky (a narrower title rests on a slightly
        // different stretch of ridge, so measure again each time).
        for _ in 0..<4 {
            let room = (skylineY - FX.height * 0.06) / 1.4
            if metrics.capHeight <= room * 1.08 { break }
            guard room >= 60 else {
                text.skylineMaxSize = nil
                return
            }
            text.skylineMaxSize = (metrics.size * room / metrics.capHeight).rounded(.down)
            metrics = text.titleMetrics(title.text, look: .reveal)
            skylineY = skyline(width: metrics.width)
            AutoTest.trace("  skyline: title shrunk to \(Int(metrics.size)) pt, ridge at \(Int(skylineY)) px")
            guard skylineY > FX.height * 0.12, skylineY < FX.height * 0.8 else {
                text.skylineMaxSize = nil
                return
            }
        }
        guard metrics.capHeight <= (skylineY - FX.height * 0.06) / 1.4 * 1.2 else {
            text.skylineMaxSize = nil
            return
        }
        // Too little sky for a title that reads: keep the classic title in front.
        guard metrics.capHeight >= FX.height * 0.085 else {
            AutoTest.trace("  skyline: title would be too small (\(Int(metrics.capHeight)) px); classic title instead")
            text.skylineMaxSize = nil
            return
        }
        var base = skylineY + 0.2 * metrics.capHeight
        base = max(base, metrics.capHeight * 1.6 + FX.height * 0.06)            // keep it in frame
        // Most of the letters must show: a peak in the middle can hide half the word.
        let toSmallY = CGFloat(sky.height) / FX.height
        let visible = sky.skyFraction(x0: Int((FX.width - metrics.width) / 2 * toSmall),
                                      x1: Int((FX.width + metrics.width) / 2 * toSmall),
                                      y0: Int((base - metrics.capHeight) * toSmallY),
                                      y1: Int(base * toSmallY), person: person)
        AutoTest.trace("  skyline: \(Int(visible * 100))% of the title would show")
        guard visible >= 0.7 else {
            text.skylineMaxSize = nil
            return
        }
        text.skylineBaseline = FX.height - base
        skylineStatus = .placed
        AutoTest.trace("  skyline: title rests at \(Int(base)) px from the top")
    }

    /// The sky in a frame, for clipping the skyline title. Recomputed every few frames; keeps
    /// the last good mask if one frame can't be read.
    private func skyMask(for frame: CIImage, frameIndex: Int, isVideo: Bool) -> CIImage? {
        let every = preview ? (isVideo ? 6 : 12) : (isVideo ? 3 : 6)
        // The coarse mask is found every few frames; its edge is snapped to this frame's
        // own edges every frame.
        if let cache = skyCache, frameIndex - cache.frame < every, frameIndex >= cache.frame {
            return cache.mask.map { SkyMask.snap($0, to: frame, canvas: FX.canvas) }
        }
        let clock = CFAbsoluteTimeGetCurrent()
        var mask: CIImage? = nil
        if let sky = SkyMask.analyse(frame, canvas: FX.canvas, context: context), sky.fraction > 0.02 {
            mask = sky.image(canvas: FX.canvas)
        }
        skyCache = (frameIndex, mask ?? skyCache?.mask)
        timings["skyline", default: 0] += CFAbsoluteTimeGetCurrent() - clock
        return skyCache?.mask.map { SkyMask.snap($0, to: frame, canvas: FX.canvas) }
    }

    /// A mask of the people / main subject in a frame, so the title can sit behind them.
    /// Recomputed every couple of frames; nil when there's no clear subject.
    private func subjectMask(for frame: CIImage, frameIndex: Int, isVideo: Bool) -> CIImage? {
        let every = preview ? (isVideo ? 6 : 12) : (isVideo ? 2 : 4)
        if let cache = maskCache, frameIndex - cache.frame < every, frameIndex >= cache.frame {
            return cache.mask
        }
        var result: CIImage? = nil
        let small = frame.cropped(to: FX.canvas).transformed(by: CGAffineTransform(scaleX: 0.5, y: 0.5))
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(ciImage: small, options: [:])
        do {
            if VisionRunner.perform(request, on: handler, timeout: 5),
               let observation = request.results?.first, !observation.allInstances.isEmpty {
                let buffer = try observation.generateScaledMaskForImage(forInstances: observation.allInstances,
                                                                         from: handler)
                let coverage = Self.averageValue(of: buffer)
                if coverage > 0.004 && coverage < 0.6 {
                    let raw = CIImage(cvPixelBuffer: buffer)
                    let mask = raw.applyingFilter("CIColorMatrix", parameters: [
                        "inputRVector": CIVector(x: 1, y: 0, z: 0, w: 0),
                        "inputGVector": CIVector(x: 1, y: 0, z: 0, w: 0),
                        "inputBVector": CIVector(x: 1, y: 0, z: 0, w: 0),
                        "inputAVector": CIVector(x: 1, y: 0, z: 0, w: 0),
                    ])
                    let scaled = mask.transformed(by: CGAffineTransform(scaleX: 2, y: 2))
                    result = FX.gaussian(scaled, sigma: 1.5)
                }
            }
        } catch {
            result = nil
        }
        maskCache = (frameIndex, result)
        return result
    }

    /// Mean of a one-channel float mask (0...1).
    private static func averageValue(of buffer: CVPixelBuffer) -> Double {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer),
              CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_OneComponent32Float else { return 0.1 }
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        var total: Double = 0
        var count = 0
        var y = 0
        while y < height {
            let row = base.advanced(by: y * rowBytes).assumingMemoryBound(to: Float.self)
            var x = 0
            while x < width {
                total += Double(row[x])
                count += 1
                x += 4
            }
            y += 4
        }
        return count > 0 ? total / Double(count) : 0
    }

    /// A quick zoom kick on every beat (hype vibe), decaying over ~0.1 s.
    private func beatBump(at t: Double, segmentStart: Double) -> Double {
        let beat = plan.beat
        guard beat > 0, t - segmentStart > beat * 0.5 else { return 1 }
        let sinceBeat = t.truncatingRemainder(dividingBy: beat)
        return 1 + 0.045 * exp(-sinceBeat / 0.09)
    }
}
