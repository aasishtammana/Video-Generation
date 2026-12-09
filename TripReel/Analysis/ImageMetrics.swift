import CoreGraphics
import Foundation

/// Cheap pixel statistics on a small copy of an image: sharpness, exposure, colour.
struct ImageMetrics {
    var brightness: Double
    var darkFraction: Double
    var brightFraction: Double
    /// Variance of the Laplacian of luma (x1000). Higher is sharper.
    var sharpness: Double
    /// Fine-detail energy relative to the same measure at half size. Blur removes fine
    /// detail first, so this stays near 0.5 for sharp shots (even misty, low-texture ones)
    /// and drops below ~0.25 for blurry ones.
    var detail: Double
    var colorfulness: Double
    /// Luma samples, kept so two video frames can be compared for motion.
    var luma: [Float]
    var width: Int
    var height: Int

    static let neutral = ImageMetrics(brightness: 0.5, darkFraction: 0, brightFraction: 0,
                                      sharpness: 0, detail: 0.5, colorfulness: 0, luma: [], width: 0, height: 0)

    static func measure(_ image: CGImage, maxSide: Int = 512) -> ImageMetrics {
        let w0 = image.width, h0 = image.height
        guard w0 > 0, h0 > 0 else { return .neutral }
        let scale = min(1.0, Double(maxSide) / Double(max(w0, h0)))
        let w = max(8, Int(Double(w0) * scale))
        let h = max(8, Int(Double(h0) * scale))

        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: w, height: h,
                bitsPerComponent: 8, bytesPerRow: w * 4, space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return .neutral }

        let n = w * h
        var luma = [Float](repeating: 0, count: n)
        var sum = 0.0
        var dark = 0, bright = 0
        var rgSum = 0.0, rgSq = 0.0, ybSum = 0.0, ybSq = 0.0
        for i in 0..<n {
            let r = Double(pixels[i * 4])
            let g = Double(pixels[i * 4 + 1])
            let b = Double(pixels[i * 4 + 2])
            let y = (0.299 * r + 0.587 * g + 0.114 * b) / 255.0
            luma[i] = Float(y)
            sum += y
            if y < 0.06 { dark += 1 } else if y > 0.97 { bright += 1 }
            let rg = r - g
            let yb = 0.5 * (r + g) - b
            rgSum += rg; rgSq += rg * rg
            ybSum += yb; ybSq += yb * yb
        }

        var lSum = 0.0, lSq = 0.0, count = 0.0
        for y in 1..<(h - 1) {
            let row = y * w
            for x in 1..<(w - 1) {
                let i = row + x
                let l = Double(4 * luma[i] - luma[i - 1] - luma[i + 1] - luma[i - w] - luma[i + w])
                lSum += l
                lSq += l * l
                count += 1
            }
        }
        let lMean = count > 0 ? lSum / count : 0
        let lVar = count > 0 ? max(0, lSq / count - lMean * lMean) : 0

        // The same Laplacian on a half-size copy.
        let hw = w / 2, hh = h / 2
        var half = [Float](repeating: 0, count: hw * hh)
        for y in 0..<hh {
            for x in 0..<hw {
                let i = (y * 2) * w + x * 2
                half[y * hw + x] = (luma[i] + luma[i + 1] + luma[i + w] + luma[i + w + 1]) * 0.25
            }
        }
        var cSum = 0.0, cSq = 0.0, cCount = 0.0
        if hw > 2 && hh > 2 {
            for y in 1..<(hh - 1) {
                let row = y * hw
                for x in 1..<(hw - 1) {
                    let i = row + x
                    let l = Double(4 * half[i] - half[i - 1] - half[i + 1] - half[i - hw] - half[i + hw])
                    cSum += l
                    cSq += l * l
                    cCount += 1
                }
            }
        }
        let cMean = cCount > 0 ? cSum / cCount : 0
        let cVar = cCount > 0 ? max(0, cSq / cCount - cMean * cMean) : 0
        let detail = cVar > 1e-9 ? lVar / cVar : 0.5

        let nd = Double(n)
        let rgMean = rgSum / nd, ybMean = ybSum / nd
        let rgStd = sqrt(max(0, rgSq / nd - rgMean * rgMean))
        let ybStd = sqrt(max(0, ybSq / nd - ybMean * ybMean))
        let colorfulness = (sqrt(rgStd * rgStd + ybStd * ybStd)
                            + 0.3 * sqrt(rgMean * rgMean + ybMean * ybMean)) / 255.0

        return ImageMetrics(
            brightness: sum / nd,
            darkFraction: Double(dark) / nd,
            brightFraction: Double(bright) / nd,
            sharpness: lVar * 1000,
            detail: detail,
            colorfulness: colorfulness,
            luma: luma, width: w, height: h
        )
    }

    /// A tiny exposure-independent fingerprint (grid x grid luma blocks, zero mean, unit
    /// spread). Used to spot near-duplicates when Vision feature prints aren't available.
    func signature(grid: Int = 12) -> [Float] {
        guard width >= grid, height >= grid, luma.count == width * height else { return [] }
        var cells = [Float](repeating: 0, count: grid * grid)
        var counts = [Float](repeating: 0, count: grid * grid)
        for y in 0..<height {
            let cy = min(grid - 1, y * grid / height)
            for x in 0..<width {
                let cx = min(grid - 1, x * grid / width)
                cells[cy * grid + cx] += luma[y * width + x]
                counts[cy * grid + cx] += 1
            }
        }
        for i in cells.indices { cells[i] /= max(1, counts[i]) }
        let mean = cells.reduce(0, +) / Float(cells.count)
        let spread = sqrt(cells.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Float(cells.count))
        let scale: Float = spread > 0.01 ? 1 / spread : 0
        return cells.map { ($0 - mean) * scale }
    }

    /// Mean absolute difference between two signatures: ~0 for the same shot, ~0.8 for unrelated ones.
    static func signatureDistance(_ a: [Float], _ b: [Float]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return .infinity }
        var total: Float = 0
        for i in a.indices { total += abs(a[i] - b[i]) }
        return Double(total) / Double(a.count)
    }

    /// Mean absolute luma difference between two same-sized measurements (0...1).
    static func difference(_ a: ImageMetrics, _ b: ImageMetrics) -> Double {
        guard a.width == b.width, a.height == b.height, !a.luma.isEmpty else { return 0 }
        var total: Float = 0
        for i in 0..<a.luma.count {
            total += abs(a.luma[i] - b.luma[i])
        }
        return Double(total) / Double(a.luma.count)
    }
}
