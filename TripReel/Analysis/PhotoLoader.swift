import AVFoundation
import CoreML
import Photos
import UIKit
import Vision

/// Guards a continuation so a callback that fires twice cannot resume it twice.
final class OnceFlag: @unchecked Sendable {
    private var done = false
    private let lock = NSLock()

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }
}

/// Small wrappers around PHImageManager that hand back upright images and AVAssets.
enum PhotoLoader {
    static let manager = PHImageManager.default()

    /// An upright CGImage that fits inside `side` x `side`. Gives up after `timeout` seconds
    /// (an iCloud download that never finishes shouldn't stall the whole app).
    static func image(for asset: PHAsset, side: CGFloat, fast: Bool, timeout: Double = 30) async -> CGImage? {
        await withCheckedContinuation { (continuation: CheckedContinuation<CGImage?, Never>) in
            let once = OnceFlag()
            let options = PHImageRequestOptions()
            options.deliveryMode = .highQualityFormat
            options.resizeMode = fast ? .fast : .exact
            options.isNetworkAccessAllowed = true
            options.isSynchronous = false
            let requestID: PHImageRequestID = manager.requestImage(
                for: asset,
                targetSize: CGSize(width: side, height: side),
                contentMode: .aspectFit,
                options: options
            ) { image, info in
                if let degraded = info?[PHImageResultIsDegradedKey] as? Bool, degraded { return }
                guard once.claim() else { return }
                let result: CGImage? = image.flatMap { PhotoLoader.upright($0) }
                continuation.resume(returning: result)
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                guard once.claim() else { return }
                manager.cancelImageRequest(requestID)
                AutoTest.trace("image request timed out")
                continuation.resume(returning: nil)
            }
        }
    }

    private static let assetCache: NSCache<NSString, AVAsset> = {
        let cache = NSCache<NSString, AVAsset>()
        cache.countLimit = 30
        return cache
    }()

    /// The clip's AVAsset, kept for live playback (opening it again is then instant).
    static func cachedAVAsset(for asset: PHAsset) async -> AVAsset? {
        let key = asset.localIdentifier as NSString
        if let hit = assetCache.object(forKey: key) { return hit }
        let found = await avAsset(for: asset)
        if let found { assetCache.setObject(found, forKey: key) }
        return found
    }

    static func avAsset(for asset: PHAsset, timeout: Double = 45) async -> AVAsset? {
        await withCheckedContinuation { (continuation: CheckedContinuation<AVAsset?, Never>) in
            let once = OnceFlag()
            let options = PHVideoRequestOptions()
            options.version = .current
            options.deliveryMode = .highQualityFormat
            options.isNetworkAccessAllowed = true
            let requestID: PHImageRequestID = manager.requestAVAsset(forVideo: asset, options: options) { avAsset, _, _ in
                guard once.claim() else { return }
                continuation.resume(returning: avAsset)
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                guard once.claim() else { return }
                manager.cancelImageRequest(requestID)
                AutoTest.trace("video request timed out")
                continuation.resume(returning: nil)
            }
        }
    }

    /// Redraws the image so its pixels are upright (orientation .up).
    static func upright(_ image: UIImage) -> CGImage? {
        if image.imageOrientation == .up, let cg = image.cgImage { return cg }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: image.size, format: format)
        let redrawn = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: image.size))
        }
        return redrawn.cgImage
    }
}

/// Runs Vision requests one at a time on a private queue with a hard time limit.
/// A request that hangs is abandoned rather than cancelled (cancelling a hung request can
/// block too). After two hangs in a row Vision is switched off for the session and callers
/// fall back to their non-Vision paths.
enum VisionRunner {
    private final class State: @unchecked Sendable {
        let queue = DispatchQueue(label: "com.tripreel.vision", qos: .userInitiated)
        let gate = DispatchSemaphore(value: 1)
        private let lock = NSLock()
        private var failures = 0
        private var off = false

        var isOff: Bool {
            lock.lock(); defer { lock.unlock() }
            return off
        }

        /// Returns true when this failure switched Vision off.
        func recordHang() -> Bool {
            lock.lock(); defer { lock.unlock() }
            failures += 1
            if failures >= 2 && !off {
                off = true
                return true
            }
            return false
        }

        func recordSuccess() {
            lock.lock(); defer { lock.unlock() }
            failures = 0
        }
    }

    private final class Outcome: @unchecked Sendable {
        var error: Error?
    }

    private static let state = State()

    /// True once Vision has been switched off after repeated hangs.
    static var isUnavailable: Bool { state.isOff }

    @discardableResult
    static func perform(_ request: VNRequest, on handler: VNImageRequestHandler, timeout: Double = 12) -> Bool {
        if state.isOff { return false }
        #if targetEnvironment(simulator)
        preferCPU(request)
        #endif
        let name = String(describing: type(of: request))
        guard state.gate.wait(timeout: .now() + timeout) == .success else {
            if state.recordHang() { AutoTest.trace("  vision switched off (queue stuck)") }
            AutoTest.trace("  vision \(name) skipped: queue busy")
            return false
        }
        if state.isOff {
            state.gate.signal()
            return false
        }
        let finished = DispatchSemaphore(value: 0)
        let outcome = Outcome()
        state.queue.async {
            do {
                try handler.perform([request])
            } catch {
                outcome.error = error
            }
            state.gate.signal()
            finished.signal()
        }
        guard finished.wait(timeout: .now() + timeout) == .success else {
            let switchedOff = state.recordHang()
            AutoTest.trace("  vision \(name) hung for \(Int(timeout)) s\(switchedOff ? "; Vision switched off" : "")")
            return false
        }
        state.recordSuccess()
        if let error = outcome.error {
            AutoTest.trace("  vision \(name) failed: \(error.localizedDescription)")
            return false
        }
        return true
    }

    /// The simulator has no Neural Engine and a virtual GPU; run on the CPU there.
    /// (`usesCPUOnly` is ignored since iOS 17; this is Apple's suggested replacement.)
    private static func preferCPU(_ request: VNRequest) {
        for device in MLComputeDevice.allComputeDevices {
            if case .cpu = device {
                request.setComputeDevice(device, for: .main)
                break
            }
        }
    }
}
