import AVFoundation
import Photos
import UIKit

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

    /// An upright CGImage that fits inside `side` x `side`.
    static func image(for asset: PHAsset, side: CGFloat, fast: Bool) async -> CGImage? {
        await withCheckedContinuation { (continuation: CheckedContinuation<CGImage?, Never>) in
            let once = OnceFlag()
            let options = PHImageRequestOptions()
            options.deliveryMode = .highQualityFormat
            options.resizeMode = fast ? .fast : .exact
            options.isNetworkAccessAllowed = true
            options.isSynchronous = false
            manager.requestImage(
                for: asset,
                targetSize: CGSize(width: side, height: side),
                contentMode: .aspectFit,
                options: options
            ) { image, info in
                if let degraded = info?[PHImageResultIsDegradedKey] as? Bool, degraded { return }
                guard once.claim() else { return }
                continuation.resume(returning: image.flatMap { upright($0) })
            }
        }
    }

    static func avAsset(for asset: PHAsset) async -> AVAsset? {
        await withCheckedContinuation { (continuation: CheckedContinuation<AVAsset?, Never>) in
            let once = OnceFlag()
            let options = PHVideoRequestOptions()
            options.version = .current
            options.deliveryMode = .highQualityFormat
            options.isNetworkAccessAllowed = true
            manager.requestAVAsset(forVideo: asset, options: options) { avAsset, _, _ in
                guard once.claim() else { return }
                continuation.resume(returning: avAsset)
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
