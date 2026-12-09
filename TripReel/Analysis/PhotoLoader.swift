import AVFoundation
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

/// Runs one Vision request with a watchdog: if it hasn't finished after `timeout` seconds
/// it is cancelled, so a stuck model can't freeze the app. Returns false if it failed.
enum VisionRunner {
    @discardableResult
    static func perform(_ request: VNRequest, on handler: VNImageRequestHandler, timeout: Double = 12) -> Bool {
        #if targetEnvironment(simulator)
        // The simulator has no Neural Engine; GPU/ANE paths can hang there.
        request.usesCPUOnly = true
        #endif
        let finished = OnceFlag()
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
            if finished.claim() {
                request.cancel()
                AutoTest.trace("  vision \(type(of: request)) cancelled after \(timeout) s")
            }
        }
        do {
            try handler.perform([request])
            _ = finished.claim()
            return true
        } catch {
            _ = finished.claim()
            AutoTest.trace("  vision \(type(of: request)) failed: \(error.localizedDescription)")
            return false
        }
    }
}
