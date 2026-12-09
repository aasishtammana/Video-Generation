import AVFoundation
import CoreImage
import Photos
import Vision

/// A photo ready to animate: the upright image and, for the parallax effect,
/// a mask of the subject that floats above the background.
final class PhotoClip {
    let image: CIImage
    let subjectMask: CIImage?

    init(image: CIImage, subjectMask: CIImage?) {
        self.image = image
        self.subjectMask = subjectMask
    }

    static func load(_ asset: PHAsset, wantMask: Bool, context: CIContext, side: CGFloat = 2600) async -> PhotoClip? {
        guard let cgImage = await PhotoLoader.image(for: asset, side: side, fast: false) else { return nil }
        let image = CIImage(cgImage: cgImage)
        var mask: CIImage? = nil
        if wantMask && asset.mediaType == .image {
            mask = subjectMask(for: cgImage, context: context)
        }
        return PhotoClip(image: image, subjectMask: mask)
    }

    /// Lifts the main subject(s) out of the photo. Returns nil when there is no clear subject.
    private static func subjectMask(for cgImage: CGImage, context: CIContext) -> CIImage? {
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, orientation: .up, options: [:])
        do {
            guard VisionRunner.perform(request, on: handler, timeout: 8) else { return nil }
            guard let observation = request.results?.first, !observation.allInstances.isEmpty else { return nil }
            let buffer = try observation.generateScaledMaskForImage(forInstances: observation.allInstances, from: handler)
            let raw = CIImage(cvPixelBuffer: buffer)
            // Copy the single mask channel into R, G, B and A so any blend reads it the same way.
            let mask = raw.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 1, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 1, y: 0, z: 0, w: 0),
                "inputBVector": CIVector(x: 1, y: 0, z: 0, w: 0),
                "inputAVector": CIVector(x: 1, y: 0, z: 0, w: 0),
            ])
            // Skip it if the "subject" is a speck or most of the frame.
            let coverage = averageValue(of: mask, context: context)
            guard coverage > 0.03 && coverage < 0.6 else { return nil }
            return mask
        } catch {
            return nil
        }
    }

    private static func averageValue(of image: CIImage, context: CIContext) -> Double {
        let extent = image.extent
        guard !extent.isInfinite, !extent.isEmpty else { return 0 }
        let average = image.applyingFilter("CIAreaAverage", parameters: [
            "inputExtent": CIVector(cgRect: extent)
        ])
        var pixel = [Float](repeating: 0, count: 4)
        pixel.withUnsafeMutableBytes { buffer in
            context.render(average, toBitmap: buffer.baseAddress!, rowBytes: 16,
                           bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                           format: .RGBAf, colorSpace: nil)
        }
        return Double(pixel[0])
    }
}

/// Streams the frames of one stretch of a video, upright and converted to SDR.
final class VideoClip {
    private struct Frame {
        var time: Double
        var buffer: CVPixelBuffer
    }

    private let reader: AVAssetReader
    private let output: AVAssetReaderVideoCompositionOutput
    private var current: Frame?
    private var upcoming: Frame?
    private var finished = false

    private init(reader: AVAssetReader, output: AVAssetReaderVideoCompositionOutput) {
        self.reader = reader
        self.output = output
    }

    deinit {
        if reader.status == .reading {
            reader.cancelReading()
        }
    }

    static func open(_ asset: PHAsset, from start: Double, to end: Double, smooth: Bool) async -> VideoClip? {
        guard let avAsset = await PhotoLoader.avAsset(for: asset) else { return nil }
        do {
            let tracks = try await avAsset.loadTracks(withMediaType: .video)
            guard !tracks.isEmpty else { return nil }
            let duration = try await avAsset.load(.duration).seconds

            let composition = try await AVMutableVideoComposition.videoComposition(withPropertiesOf: avAsset)
            composition.frameDuration = CMTime(value: 1, timescale: smooth ? 60 : 30)
            // Tone-map HDR (Dolby Vision / HLG) clips down to standard video.
            composition.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
            composition.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
            composition.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2

            let reader = try AVAssetReader(asset: avAsset)
            let output = AVAssetReaderVideoCompositionOutput(
                videoTracks: tracks,
                videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            )
            output.videoComposition = composition
            output.alwaysCopiesSampleData = false
            guard reader.canAdd(output) else { return nil }
            reader.add(output)

            let safeEnd = duration.isFinite && duration > 0 ? duration : end
            let s = min(max(0, start), max(0, safeEnd - 0.1))
            let e = min(safeEnd, max(end, s + 0.1))
            reader.timeRange = CMTimeRange(
                start: CMTime(seconds: s, preferredTimescale: 600),
                end: CMTime(seconds: e, preferredTimescale: 600)
            )
            guard reader.startReading() else { return nil }
            return VideoClip(reader: reader, output: output)
        } catch {
            return nil
        }
    }

    /// The latest frame at or before `time` (seconds in the source clip).
    func frame(at time: Double) -> CIImage? {
        if current == nil {
            current = readNext()
        }
        while true {
            if upcoming == nil {
                upcoming = readNext()
            }
            guard let next = upcoming, next.time <= time + 0.001 else { break }
            current = next
            upcoming = nil
        }
        guard let frame = current else { return nil }
        return CIImage(cvPixelBuffer: frame.buffer)
    }

    private func readNext() -> Frame? {
        guard !finished, reader.status == .reading else { return nil }
        guard let sample = output.copyNextSampleBuffer(),
              let buffer = CMSampleBufferGetImageBuffer(sample) else {
            finished = true
            return nil
        }
        return Frame(time: CMSampleBufferGetPresentationTimeStamp(sample).seconds, buffer: buffer)
    }
}
