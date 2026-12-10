import AVFoundation
import Combine
import CoreImage
import SwiftUI
import UIKit

/// Holds the renderer the live player draws with. AVFoundation asks for frames on its own
/// thread; changes to the plan are made on `queue`. Neither ever waits on the main thread.
final class LiveEngine: @unchecked Sendable {
    /// Size of the frames played (2/3 of the reel's 1080 x 1920).
    static let size = CGSize(width: 720, height: 1280)
    private static let scale = CGAffineTransform(scaleX: size.width / FX.width, y: size.height / FX.height)
    private static let black = CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: CGRect(origin: .zero, size: size))

    let queue = DispatchQueue(label: "com.tripreel.live", qos: .userInitiated)
    private let stateLock = NSLock()
    private let renderLock = NSLock()
    private var current: ReelRenderer?

    private var renderer: ReelRenderer? {
        stateLock.lock()
        defer { stateLock.unlock() }
        return current
    }

    /// A frame of the reel at `t`, sized for the player.
    func frame(at t: Double) -> CIImage {
        renderLock.lock()
        defer { renderLock.unlock() }
        guard let renderer = renderer, t <= renderer.plan.duration + 0.05 else { return Self.black }
        var image: CIImage = Self.black
        autoreleasepool {
            image = renderer.liveFrame(at: t).transformed(by: Self.scale).cropped(to: CGRect(origin: .zero, size: Self.size))
        }
        return image
    }

    /// Shows `plan`: in place when it cuts the same shots as now (only words or colour changed),
    /// else with a new renderer that has loaded the first moments from `t`. Returns what the
    /// skyline check found.
    func load(_ plan: ReelPlan, at t: Double) async -> SkylineStatus {
        if let existing = renderer, existing.sameCut(as: plan) {
            return await withCheckedContinuation { (continuation: CheckedContinuation<SkylineStatus, Never>) in
                queue.async {
                    self.renderLock.lock()
                    existing.update(plan)
                    let status = existing.skylineCheckBlocking()
                    self.renderLock.unlock()
                    continuation.resume(returning: status)
                }
            }
        }
        let fresh = ReelRenderer(plan: plan, preview: true)
        let status = await fresh.skylineCheck()
        await fresh.prepareLive(around: t)
        stateLock.lock()
        current = fresh
        stateLock.unlock()
        return status
    }

    /// The plan being shown (for checks off the main thread, use the player's copy).
    var plan: ReelPlan? { renderer?.plan }

    func clear() {
        stateLock.lock()
        current = nil
        stateLock.unlock()
    }
}

/// Plays a plan as it is edited: every change shows at once, like a video, without rendering a
/// file. AVPlayer plays a long blank clip whose every frame is drawn by the reel renderer.
@MainActor
final class LivePlayer: ObservableObject {
    @Published private(set) var duration: Double = 0
    @Published private(set) var isPlaying = false
    /// A new cut is loading (the first view of a style, a length...).
    @Published private(set) var isLoading = false
    /// What the skyline check found for the plan on screen.
    @Published private(set) var skyline: SkylineStatus = .none
    /// Where playback is, updated while playing (only small views should watch this).
    let clock = PlayerClock()

    let player = AVPlayer()
    private let engine = LiveEngine()
    private var item: AVPlayerItem?
    private var token = 0
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var statusObserver: NSKeyValueObservation?
    /// Called once a plan is on screen (after its skyline check).
    var onReady: ((SkylineStatus) -> Void)?

    /// Longest reel the blank clip can carry.
    private static let longest = 200.0

    init() {
        player.automaticallyWaitsToMinimizeStalling = false
        player.preventsDisplaySleepDuringVideoPlayback = true
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self else { return }
                let t = min(max(0, time.seconds.isFinite ? time.seconds : 0), self.duration)
                self.clock.time = t
            }
        }
        statusObserver = player.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            let playing = player.timeControlStatus != .paused
            Task { @MainActor in self?.isPlaying = playing }
        }
    }

    var time: Double { clock.time }

    /// Shows `plan` from `at` (or, with `keep`, from where playback is now, carrying on as it was).
    func show(_ plan: ReelPlan, at: Double = 0, play: Bool = true, keep: Bool = false) {
        token += 1
        let token = self.token
        let wasPlaying = isPlaying
        let start = keep ? min(clock.time, max(0, plan.duration - 0.05)) : min(max(0, at), max(0, plan.duration - 0.05))
        let same = engine.plan.map { ReelRenderer.cutKey($0) == ReelRenderer.cutKey(plan) } ?? false
        if !same { isLoading = true }
        if !keep { player.pause() }
        Task {
            if item == nil { await makeItem() }
            let status = await engine.load(plan, at: start)
            guard token == self.token else { return }
            isLoading = false
            skyline = status
            duration = plan.duration
            clock.duration = plan.duration
            item?.forwardPlaybackEndTime = CMTime(seconds: plan.duration, preferredTimescale: 600)
            await redraw(at: start)
            guard token == self.token else { return }
            if keep ? wasPlaying : play { player.play() }
            onReady?(status)
        }
    }

    func play() {
        guard item != nil else { return }
        if clock.time >= duration - 0.05 { seek(0) }
        player.play()
    }

    func pause() { player.pause() }

    func toggle() { isPlaying ? pause() : play() }

    func seek(_ t: Double) {
        let target = CMTime(seconds: min(max(0, t), max(0, duration - 0.02)), preferredTimescale: 600)
        clock.time = target.seconds
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    /// Scrubbing: jump, and keep playing if it was.
    func scrub(to t: Double) {
        seek(t)
    }

    /// Stops and lets go of the reel (its photos and clips) until the next `show`.
    func stop() {
        token += 1
        player.pause()
        engine.clear()
        isLoading = false
    }

    /// Draws the frame at `t` again (after the plan changed).
    private func redraw(at t: Double) async {
        guard let item else { return }
        if let composition = item.videoComposition?.mutableCopy() as? AVVideoComposition {
            item.videoComposition = composition
        }
        clock.time = t
        _ = await player.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    private func makeItem() async {
        guard let blank = await BlankClip.url() else { return }
        let asset = AVURLAsset(url: blank)
        let composition = AVMutableComposition()
        guard let track = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let source = try? await asset.loadTracks(withMediaType: .video).first,
              let clipLength = try? await asset.load(.duration), clipLength.seconds > 0.5 else { return }
        var at = CMTime.zero
        let total = CMTime(seconds: Self.longest, preferredTimescale: 600)
        while at < total {
            let length = CMTimeMinimum(clipLength, total - at)
            do {
                try track.insertTimeRange(CMTimeRange(start: .zero, duration: length), of: source, at: at)
            } catch {
                break
            }
            at = at + length
        }
        let engine = self.engine
        let video = AVMutableVideoComposition(asset: composition) { request in
            let image = engine.frame(at: request.compositionTime.seconds)
            request.finish(with: image, context: nil)
        }
        video.renderSize = LiveEngine.size
        video.frameDuration = CMTime(value: 1, timescale: 30)
        let item = AVPlayerItem(asset: composition)
        item.videoComposition = video
        // Keep only a few frames ahead: a change shows sooner.
        item.preferredForwardBufferDuration = 0.5
        self.item = item
        player.replaceCurrentItem(with: item)
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item,
                                                             queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                // Loop, like a reel.
                self.seek(0)
                self.player.play()
            }
        }
    }
}

/// The playhead, on its own so only the views that follow it redraw 30 times a second.
@MainActor
final class PlayerClock: ObservableObject {
    @Published var time: Double = 0
    @Published var duration: Double = 0
}

extension ReelRenderer {
    /// What decides whether two plans are the same cut (for the loading spinner).
    static func cutKey(_ plan: ReelPlan) -> String {
        plan.segments.map { "\($0.item.id)@\(Int($0.start * 1000))+\(Int($0.duration * 1000))" }.joined(separator: ",")
            + "|\(plan.frame.rawValue)"
    }
}

/// A black clip that the live player stretches to the reel's length (its frames are replaced).
enum BlankClip {
    private static var made: URL?

    static func url() async -> URL? {
        if let made, FileManager.default.fileExists(atPath: made.path) { return made }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tripreel-blank-720x1280-2s.mp4")
        if FileManager.default.fileExists(atPath: url.path) {
            made = url
            return url
        }
        let result = await Task.detached(priority: .userInitiated) { write(to: url) }.value
        if result { made = url }
        return result ? url : nil
    }

    private static func write(to url: URL) -> Bool {
        try? FileManager.default.removeItem(at: url)
        guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4) else { return false }
        let width = Int(LiveEngine.size.width), height = Int(LiveEngine.size.height)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
        ])
        guard writer.canAdd(input) else { return false }
        writer.add(input)
        guard writer.startWriting() else { return false }
        writer.startSession(atSourceTime: .zero)
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &buffer)
        guard let black = buffer else { return false }
        CVPixelBufferLockBaseAddress(black, [])
        if let base = CVPixelBufferGetBaseAddress(black) {
            memset(base, 0, CVPixelBufferGetBytesPerRow(black) * height)
        }
        CVPixelBufferUnlockBaseAddress(black, [])
        for frame in 0..<60 {
            var waited = 0
            while !input.isReadyForMoreMediaData && waited < 400 {
                usleep(5000)
                waited += 1
            }
            if !adaptor.append(black, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 30)) { break }
        }
        input.markAsFinished()
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
        return writer.status == .completed
    }
}

/// The live player on screen, 9:16, with tap to play or pause.
struct LivePlayerView: UIViewRepresentable {
    let player: AVPlayer

    final class PlayerUIView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    func makeUIView(context: Context) -> PlayerUIView {
        let view = PlayerUIView()
        view.backgroundColor = .black
        view.playerLayer.videoGravity = .resizeAspect
        view.playerLayer.player = player
        return view
    }

    func updateUIView(_ view: PlayerUIView, context: Context) {
        if view.playerLayer.player !== player { view.playerLayer.player = player }
    }
}
