import AVFoundation
import Photos
import UIKit
import Vision

extension MediaItem: @unchecked Sendable {}

/// Looks at every photo and video of the trip: sharpness, exposure, faces,
/// what the subject is, and (for videos) the best moment.
final class MediaAnalyzer: @unchecked Sendable {

    func analyze(_ assets: [PHAsset], progress: @escaping (Int, Int) -> Void) async -> [MediaItem] {
        var results = [MediaItem?](repeating: nil, count: assets.count)
        var finished = 0
        let maxConcurrent = 4

        await withTaskGroup(of: (Int, MediaItem).self) { group in
            var next = 0
            while next < min(maxConcurrent, assets.count) {
                let index = next
                let asset = assets[index]
                group.addTask { (index, await self.analyzeOne(asset)) }
                next += 1
            }
            while let result = await group.next() {
                results[result.0] = result.1
                finished += 1
                progress(finished, assets.count)
                if next < assets.count {
                    let index = next
                    let asset = assets[index]
                    group.addTask { (index, await self.analyzeOne(asset)) }
                    next += 1
                }
            }
        }
        return results.compactMap { $0 }
    }

    func analyzeOne(_ asset: PHAsset) async -> MediaItem {
        var item = MediaItem(asset: asset)
        let tag = String(asset.localIdentifier.prefix(8))
        AutoTest.trace("analyse \(tag) \(asset.mediaType == .video ? "video" : "photo")")
        defer { AutoTest.trace("analysed \(tag)") }
        if asset.mediaSubtypes.contains(.photoScreenshot) {
            item.isUtility = true
            item.rejectReason = "Screenshot"
            return item
        }
        if asset.mediaType == .video {
            await analyzeVideo(&item)
        } else {
            await analyzePhoto(&item)
        }
        return item
    }

    // MARK: Photos

    private func analyzePhoto(_ item: inout MediaItem) async {
        guard let image = await PhotoLoader.image(for: item.asset, side: 512, fast: true) else {
            item.analysisFailed = true
            return
        }
        AutoTest.trace("  image \(image.width)x\(image.height)")
        let metrics = ImageMetrics.measure(image)
        apply(metrics, to: &item)
        item.signature = metrics.signature()
        AutoTest.trace("  metrics done")
        runVision(on: image, item: &item)
    }

    // MARK: Videos

    private struct FrameSample {
        var time: Double
        var metrics: ImageMetrics
        var image: CGImage
    }

    private func analyzeVideo(_ item: inout MediaItem) async {
        AutoTest.trace("  requesting video")
        guard let avAsset = await PhotoLoader.avAsset(for: item.asset) else {
            item.analysisFailed = true
            return
        }
        var duration = item.asset.duration
        if let loaded = try? await avAsset.load(.duration), loaded.seconds.isFinite, loaded.seconds > 0 {
            duration = loaded.seconds
        }

        let generator = AVAssetImageGenerator(asset: avAsset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 512, height: 512)
        generator.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 10)
        generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 10)

        let count = min(10, max(3, Int(duration / 0.6)))
        let first = min(0.3, duration * 0.1)
        let last = max(first, duration - 0.25)
        var samples: [FrameSample] = []
        for k in 0..<count {
            let t = first + (last - first) * Double(k) / Double(max(1, count - 1))
            do {
                AutoTest.trace("  frame \(k) at \(String(format: "%.1f", t))")
                let result = try await generator.image(at: CMTime(seconds: t, preferredTimescale: 600))
                samples.append(FrameSample(time: t, metrics: ImageMetrics.measure(result.image), image: result.image))
            } catch {
                continue
            }
        }
        guard !samples.isEmpty else {
            item.analysisFailed = true
            return
        }

        // Best moment: sharp and well exposed.
        var bestIndex = 0
        var bestValue = -Double.infinity
        for (i, sample) in samples.enumerated() {
            let exposurePenalty = abs(sample.metrics.brightness - 0.5)
            let value = log(1 + sample.metrics.sharpness) - 2 * exposurePenalty
            if value > bestValue {
                bestValue = value
                bestIndex = i
            }
        }

        var motionTotal = 0.0
        if samples.count > 1 {
            for i in 1..<samples.count {
                motionTotal += ImageMetrics.difference(samples[i - 1].metrics, samples[i].metrics)
            }
            item.motion = motionTotal / Double(samples.count - 1)
        }

        // A clip counts as blurry only if most of it is, so use the median frame.
        let sharpValues = samples.map { $0.metrics.sharpness }.sorted()
        let detailValues = samples.map { $0.metrics.detail }.sorted()
        var metrics = samples[bestIndex].metrics
        item.signature = metrics.signature()
        metrics.sharpness = sharpValues[sharpValues.count / 2]
        metrics.detail = detailValues[detailValues.count / 2]
        apply(metrics, to: &item)
        item.highlightTime = samples[bestIndex].time
        runVision(on: samples[bestIndex].image, item: &item)
    }

    // MARK: Shared

    private func apply(_ metrics: ImageMetrics, to item: inout MediaItem) {
        item.sharpness = metrics.sharpness
        item.detail = metrics.detail
        item.brightness = metrics.brightness
        item.darkFraction = metrics.darkFraction
        item.brightFraction = metrics.brightFraction
        item.colorfulness = metrics.colorfulness
    }

    private func runVision(on image: CGImage, item: inout MediaItem) {
        let handler = VNImageRequestHandler(cgImage: image, orientation: .up, options: [:])
        let featureRequest = VNGenerateImageFeaturePrintRequest()
        let saliencyRequest = VNGenerateAttentionBasedSaliencyImageRequest()
        let faceRequest = VNDetectFaceCaptureQualityRequest()
        var requests: [VNRequest] = [featureRequest, saliencyRequest, faceRequest]
        var aestheticsRequest: VNRequest? = nil
        if #available(iOS 18.0, *) {
            let request = VNCalculateImageAestheticsScoresRequest()
            aestheticsRequest = request
            requests.append(request)
        }

        // One request at a time, so one that fails (or isn't supported here) doesn't sink the rest.
        for request in requests {
            AutoTest.trace("  vision \(type(of: request))")
            VisionRunner.perform(request, on: handler)
        }

        item.featurePrint = featureRequest.results?.first

        if let saliency = saliencyRequest.results?.first,
           let objects = saliency.salientObjects, !objects.isEmpty {
            var box = objects[0].boundingBox
            for object in objects.dropFirst() {
                box = box.union(object.boundingBox)
            }
            item.subjectBox = box
            item.focus = CGPoint(x: box.midX, y: box.midY)
        }

        if let faces = faceRequest.results, !faces.isEmpty {
            item.faceCount = faces.count
            let qualities: [Double] = faces.compactMap { face in
                (face.faceCaptureQuality as NSNumber?)?.doubleValue
            }
            item.faceQuality = qualities.max() ?? 0.3
            var faceBox = faces[0].boundingBox
            for face in faces.dropFirst() {
                faceBox = faceBox.union(face.boundingBox)
            }
            item.focus = CGPoint(x: faceBox.midX, y: faceBox.midY)
            if let subject = item.subjectBox {
                item.subjectBox = subject.union(faceBox)
            } else {
                item.subjectBox = faceBox
            }
        }

        if #available(iOS 18.0, *),
           let request = aestheticsRequest as? VNCalculateImageAestheticsScoresRequest,
           let observation = request.results?.first {
            item.aesthetics = Double(observation.overallScore)
            item.isUtility = observation.isUtility
        }
    }
}

// MARK: - Picking the keepers

enum ShotSelector {

    /// Scores every item and marks the ones to leave out (blurry, dark, duplicates...).
    /// `items` must be sorted by date.
    static func evaluate(_ input: [MediaItem]) -> [MediaItem] {
        var items = input
        let photoSharp = items.filter { $0.kind == .photo && !$0.analysisFailed }.map { $0.sharpness }.sorted()
        let videoSharp = items.filter { $0.kind == .video && !$0.analysisFailed }.map { $0.sharpness }.sorted()
        let photoMedian = median(photoSharp)
        let videoMedian = median(videoSharp)
        let photoTop = percentile(photoSharp, 0.9)
        let videoTop = percentile(videoSharp, 0.9)

        for i in items.indices {
            var item = items[i]
            let isVideo = item.kind == .video
            // Blurry = fine detail has gone soft (low detail ratio) and the shot is softer than
            // the rest of the trip. Misty or minimal scenery keeps its detail ratio, so it stays.
            // Video frames are softer by nature (compression), hence the lower bar.
            let typical = isVideo ? videoMedian : photoMedian
            let softDetail = isVideo ? 0.17 : 0.25
            let isBlurry = (item.detail < softDetail && item.sharpness < typical * 0.6)
                || item.sharpness < typical * 0.015
            if item.rejectReason == nil {
                if item.analysisFailed {
                    item.rejectReason = "Couldn't load"
                } else if item.isUtility {
                    item.rejectReason = "Document or screenshot"
                } else if isVideo && item.duration < 1.0 {
                    item.rejectReason = "Too short"
                } else if item.brightness < 0.08 || item.darkFraction > 0.75 {
                    item.rejectReason = "Too dark"
                } else if item.brightFraction > 0.6 {
                    item.rejectReason = "Overexposed"
                } else if isBlurry {
                    item.rejectReason = "Blurry"
                }
            }
            item.score = score(item, top: isVideo ? videoTop : photoTop)
            items[i] = item
        }
        markDuplicates(&items)
        return items
    }

    static func score(_ item: MediaItem, top: Double) -> Double {
        let sharp = min(1, log(1 + item.sharpness) / log(1 + max(top, 0.01)))
        let exposure = max(0, 1 - abs(item.brightness - 0.48) * 2.2) - item.brightFraction - item.darkFraction * 0.5
        let color = min(1, item.colorfulness / 0.5)
        let faces = item.faceCount > 0 ? 0.5 + 0.5 * item.faceQuality : 0
        var s: Double
        if let aesthetics = item.aesthetics {
            s = 0.25 * sharp + 0.15 * exposure + 0.10 * color + 0.38 * (aesthetics + 1) / 2 + 0.12 * faces
        } else {
            s = 0.42 * sharp + 0.22 * exposure + 0.20 * color + 0.16 * faces
        }
        if item.asset.isFavorite { s += 0.25 }
        if item.kind == .video { s += 0.06 + min(0.08, item.motion * 1.5) }
        return s
    }

    /// Near-identical shots taken close together: keep only the best one.
    static func markDuplicates(_ items: inout [MediaItem]) {
        var kept: [Int] = []
        for i in items.indices {
            guard items[i].rejectReason == nil,
                  items[i].featurePrint != nil || !items[i].signature.isEmpty else { continue }
            var duplicateOf: Int? = nil
            var compared = 0
            for j in kept.reversed() {
                let gap = items[i].date.timeIntervalSince(items[j].date)
                if gap > 900 || compared >= 16 { break }
                let sameKind = items[j].kind == items[i].kind
                // Same kind: within 5 minutes. A photo and a video of the same view: within 15.
                guard sameKind ? gap <= 300 : true else { continue }
                compared += 1
                if isSimilar(items[i], items[j], strict: !sameKind) {
                    duplicateOf = j
                    break
                }
            }
            if let j = duplicateOf {
                if items[i].score > items[j].score {
                    items[j].rejectReason = "Similar shot"
                    kept.removeAll { $0 == j }
                    kept.append(i)
                } else {
                    items[i].rejectReason = "Similar shot"
                }
            } else {
                kept.append(i)
            }
        }
    }

    /// Vision feature prints when both shots have one, otherwise the luma fingerprints.
    private static func isSimilar(_ a: MediaItem, _ b: MediaItem, strict: Bool) -> Bool {
        let scale = strict ? 0.85 : 1.0
        if let print = a.featurePrint, let other = b.featurePrint {
            var distance: Float = 0
            if (try? print.computeDistance(&distance, to: other)) != nil {
                return Double(distance) < threshold(for: print) * scale
            }
        }
        return ImageMetrics.signatureDistance(a.signature, b.signature) < 0.3 * scale
    }

    private static func threshold(for print: VNFeaturePrintObservation) -> Double {
        // Revision 1 prints are unnormalised (2048 floats), revision 2 are unit vectors.
        print.elementCount > 1000 ? 14.0 : 0.42
    }

    private static func median(_ sorted: [Double]) -> Double {
        sorted.isEmpty ? 1 : sorted[sorted.count / 2]
    }

    private static func percentile(_ sorted: [Double], _ p: Double) -> Double {
        guard !sorted.isEmpty else { return 1 }
        let index = min(sorted.count - 1, Int(Double(sorted.count) * p))
        return sorted[index]
    }
}
