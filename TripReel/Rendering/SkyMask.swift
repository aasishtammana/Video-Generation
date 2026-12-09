import Foundation
#if canImport(CoreImage)
import CoreGraphics
import CoreImage
#endif

/// Finds the sky in a frame, so a title can rise from behind the land (the "Chandrashila" look).
///
/// Sky is blue, or bright and smooth (clouds), and connected to the top edge. Land is whatever
/// non-sky region touches the bottom edge, people and low cloud banks included. Distant hazy
/// mountains look like sky, so a ridge line is traced left to right (dynamic programming) and
/// everything below it is cut off, but only where the band under the line isn't just more of
/// the clear sky (so cloud undersides don't count as ridges).
///
/// Works on a small copy (480 px wide); row 0 is the top. Port of the editing lab's sky_mask.
struct SkyMask {
    let width: Int
    let height: Int
    /// 1 where there is sky.
    let sky: [UInt8]

    static let analysisWidth = 480

    var fraction: Double {
        guard !sky.isEmpty else { return 0 }
        return Double(sky.reduce(0) { $0 + Int($1) }) / Double(sky.count)
    }

    /// How much of a box (mask pixels, row 0 at the top) is sky, or a person in front of it.
    func skyFraction(x0: Int, x1: Int, y0: Int, y1: Int, person: [UInt8]? = nil) -> Double {
        let xa = max(0, x0), xb = min(width - 1, x1), ya = max(0, y0), yb = min(height - 1, y1)
        guard xb > xa, yb > ya else { return 0 }
        let people = person?.count == sky.count ? person : nil
        var count = 0
        for y in ya...yb {
            let row = y * width
            for x in xa...xb where sky[row + x] != 0 || (people?[row + x] ?? 0) > 127 { count += 1 }
        }
        return Double(count) / Double((xb - xa + 1) * (yb - ya + 1))
    }

    /// The first row of land (scanning down from the top) for each column in `x0..<x1`, at the
    /// given percentile: the skyline behind a title spanning those columns. People (`person`,
    /// 0...255 per pixel) are skipped, since they stand in front of the title.
    func skylineRow(from x0: Int, to x1: Int, person: [UInt8]?, percentile p: Double = 20) -> Double {
        let a = max(0, min(width - 1, x0)), b = max(a + 1, min(width, x1))
        var rows: [Double] = []
        rows.reserveCapacity(b - a)
        for x in a..<b {
            var row = height
            for y in 0..<height {
                let i = y * width + x
                if sky[i] == 0 && (person.map { $0[i] < 128 } ?? true) {
                    row = y
                    break
                }
            }
            rows.append(Double(row))
        }
        return Self.percentile(rows, p)
    }

    // MARK: - Mask

    /// `rgba`: 8-bit RGBA pixels, `w` x `h`, row 0 at the top.
    static func compute(rgba: [UInt8], width w: Int, height h: Int) -> SkyMask {
        let n = w * h
        guard n > 0, rgba.count >= n * 4 else { return SkyMask(width: w, height: h, sky: []) }

        var gray = [Float](repeating: 0, count: n)
        var cand = [UInt8](repeating: 0, count: n)
        var hue = [Float](repeating: 0, count: n)
        var sat = [Float](repeating: 0, count: n)     // 0...1
        var val = [Float](repeating: 0, count: n)     // 0...1
        for i in 0..<n {
            let r = Float(rgba[i * 4]), g = Float(rgba[i * 4 + 1]), b = Float(rgba[i * 4 + 2])
            gray[i] = (0.299 * r + 0.587 * g + 0.114 * b) / 255
            let mx = max(r, max(g, b)), mn = min(r, min(g, b))
            let d = mx - mn
            var hh: Float = 0
            if d > 0 {
                if mx == r { hh = 60 * (g - b) / d } else if mx == g { hh = 120 + 60 * (b - r) / d } else { hh = 240 + 60 * (r - g) / d }
                if hh < 0 { hh += 360 }
            }
            hue[i] = hh
            sat[i] = mx > 0 ? d / mx : 0
            val[i] = mx / 255
        }
        // Texture: blurred gradient magnitude. Clouds are ~0.05; snow and rock are > 0.3.
        var mag = [Float](repeating: 0, count: n)
        for y in 0..<h {
            let ym = reflect(y - 1, h), yp = reflect(y + 1, h)
            for x in 0..<w {
                let xm = reflect(x - 1, w), xp = reflect(x + 1, w)
                let gx = (gray[ym * w + xp] + 2 * gray[y * w + xp] + gray[yp * w + xp])
                    - (gray[ym * w + xm] + 2 * gray[y * w + xm] + gray[yp * w + xm])
                let gy = (gray[yp * w + xm] + 2 * gray[yp * w + x] + gray[yp * w + xp])
                    - (gray[ym * w + xm] + 2 * gray[ym * w + x] + gray[ym * w + xp])
                mag[y * w + x] = (gx * gx + gy * gy).squareRoot()
            }
        }
        let texture = blur(mag, w, h, sigma: 2, size: 17)
        for i in 0..<n {
            let blue = hue[i] > 170 && hue[i] < 260 && sat[i] > 0.15 && val[i] > 0.35
            let brightSmooth = val[i] > 0.55 && texture[i] < 0.2
            cand[i] = (blue || brightSmooth) ? 1 : 0
        }
        // Cloud outlines are high-gradient: close them so they don't wall the sky off.
        cand = erode(dilate(cand, w, h, 5), w, h, 5)
        cand = dilate(erode(cand, w, h, 3), w, h, 3)

        // Land: non-sky regions touching the bottom edge. Everything else counts as sky.
        var ground = [UInt8](repeating: 0, count: n)
        for i in 0..<n { ground[i] = cand[i] == 0 ? 1 : 0 }
        let occluder = connected(ground, w, h, fromTop: false)
        var sky = [UInt8](repeating: 0, count: n)
        for i in 0..<n { sky[i] = occluder[i] == 0 ? 1 : 0 }
        sky = dilate(erode(sky, w, h, 3), w, h, 3)

        // Hazy ridges that pass for sky.
        if let ridge = ridgePath(rgba: rgba, hue: hue, sky: sky, w, h) {
            for y in 0..<h {
                let fy = Float(y)
                for x in 0..<w where fy > ridge[x] { sky[y * w + x] = 0 }
            }
        }
        // Only sky that reaches the top of the frame (snow patches inside a mountain don't).
        sky = connected(sky, w, h, fromTop: true)
        // Blue water passes for sky: cut at a sea or lake horizon, so a title stands on it.
        if let horizon = seaHorizon(rgba: rgba, sky: sky, w, h) {
            for y in 0..<h {
                let fy = Float(y)
                for x in 0..<w where fy > horizon[x] { sky[y * w + x] = 0 }
            }
        }
        return SkyMask(width: w, height: h, sky: sky)
    }

    /// A sea or lake horizon: a straight, nearly level line across the sky region with darker
    /// water under it (a cloud bank's edge has brighter cloud under it). A row per column, or nil.
    static func seaHorizon(rgba: [UInt8], sky: [UInt8], _ w: Int, _ h: Int) -> [Float]? {
        let strips = 12, sw = w / strips
        let win = max(3, h / 120)
        let first = max(Int(Double(h) * 0.15), win), last = min(Int(Double(h) * 0.92), h - win - 1)
        guard sw > 0, first < last else { return nil }
        var points: [(x: Float, y: Float)] = []
        var frac = [Float](repeating: 0, count: h)
        var prof = [Float](repeating: 0, count: h * 3)
        for s in 0..<strips {
            let x0 = s * sw, x1 = x0 + sw
            for y in 0..<h {
                var count = 0
                var r: Float = 0, g: Float = 0, b: Float = 0
                for x in x0..<x1 where sky[y * w + x] != 0 {
                    let i = (y * w + x) * 4
                    r += Float(rgba[i]); g += Float(rgba[i + 1]); b += Float(rgba[i + 2])
                    count += 1
                }
                frac[y] = Float(count) / Float(sw)
                let c = Float(max(count, 1))
                prof[y * 3] = r / c; prof[y * 3 + 1] = g / c; prof[y * 3 + 2] = b / c
            }
            var all: [Double] = []
            var bestY = -1
            var bestE: Float = 0
            for y in first..<last {
                var inside = true
                for k in (y - win)...(y + win) where frac[k] < 0.85 { inside = false; break }
                guard inside else { continue }
                var above: [Float] = [0, 0, 0], below: [Float] = [0, 0, 0]
                for k in 1...win {
                    for c in 0..<3 {
                        above[c] += prof[(y - k) * 3 + c]
                        below[c] += prof[(y + k) * 3 + c]
                    }
                }
                let step = (abs(above[0] - below[0]) + abs(above[1] - below[1]) + abs(above[2] - below[2])) / Float(win)
                all.append(Double(step))
                let darker = ((above[0] + above[1] + above[2]) - (below[0] + below[1] + below[2])) / Float(3 * win)
                if darker >= 8, step > bestE { bestE = step; bestY = y }
            }
            guard all.count >= 10, bestY >= 0 else { continue }
            let typical = Float(median(all))
            if bestE >= 18, bestE >= 3 * typical {
                points.append((Float(x0) + Float(sw) / 2, Float(bestY)))
            }
        }
        let needed = strips / 2
        guard points.count >= needed else { return nil }
        // The straight line through the most strips (any two points define a candidate).
        let tolerance = Float(h) * 0.012
        var bestInliers: [Int] = []
        for i in 0..<points.count {
            for j in (i + 1)..<points.count {
                let k = (points[j].y - points[i].y) / (points[j].x - points[i].x)
                if abs(k) * Float(w) > Float(h) * 0.06 { continue }
                let c = points[i].y - k * points[i].x
                let inliers = points.indices.filter { abs(points[$0].y - (k * points[$0].x + c)) < tolerance }
                if inliers.count > bestInliers.count { bestInliers = inliers }
            }
        }
        guard bestInliers.count >= needed else { return nil }
        // Least squares through the inliers.
        let n = Float(bestInliers.count)
        let mx = bestInliers.reduce(Float(0)) { $0 + points[$1].x } / n
        let my = bestInliers.reduce(Float(0)) { $0 + points[$1].y } / n
        var sxy: Float = 0, sxx: Float = 0
        for i in bestInliers {
            sxy += (points[i].x - mx) * (points[i].y - my)
            sxx += (points[i].x - mx) * (points[i].x - mx)
        }
        let slope = sxx > 0 ? sxy / sxx : 0
        return (0..<w).map { my + slope * (Float($0) - mx) }
    }

    /// The best left-to-right ridge line inside the sky region, as a row per column (a row past
    /// the bottom where there is no ridge), or nil when there's no convincing ridge.
    private static func ridgePath(rgba: [UInt8], hue: [Float], sky: [UInt8], _ w: Int, _ h: Int) -> [Float]? {
        let n = w * h
        // Lab (OpenCV 8-bit scale) of a slightly blurred copy.
        var chan: [[Float]] = [[Float](repeating: 0, count: n), [Float](repeating: 0, count: n), [Float](repeating: 0, count: n)]
        for i in 0..<n {
            chan[0][i] = Float(rgba[i * 4]); chan[1][i] = Float(rgba[i * 4 + 1]); chan[2][i] = Float(rgba[i * 4 + 2])
        }
        for c in 0..<3 { chan[c] = blur(chan[c], w, h, sigma: 1.5, size: 11) }
        var L = [Float](repeating: 0, count: n), A = L, B = L
        for i in 0..<n {
            let lab = Self.lab(chan[0][i].rounded(), chan[1][i].rounded(), chan[2][i].rounded())
            L[i] = lab.0; A[i] = lab.1; B[i] = lab.2
        }
        // Strong vertical colour change, favouring darker-below (mountains under sky).
        var g = [Float](repeating: 0, count: n)
        let top = Int(Double(h) * 0.08)
        for y in max(1, top)..<(h - 1) {
            for x in 0..<w {
                let i = y * w + x
                guard sky[i] != 0 else { continue }
                let up = i - w, dn = i + w
                let dy = abs(L[dn] - L[up]) + abs(A[dn] - A[up]) + abs(B[dn] - B[up])
                let darker: Float = (L[up] - L[dn]) > 1 ? 1 : 0
                g[i] = dy * (0.4 + 0.6 * darker)
            }
        }
        // Dynamic programming: the path may move at most 2 rows per column.
        let step = 2
        var prev = [Float](repeating: 0, count: h)
        for y in 0..<h { prev[y] = -g[y * w] }
        var back = [Int32](repeating: 0, count: n)   // indexed x * h + y
        var cur = [Float](repeating: 0, count: h)
        for x in 1..<w {
            for y in 0..<h {
                var best = prev[y], arg = y
                for d in 1...step {
                    if y - d >= 0, prev[y - d] < best { best = prev[y - d]; arg = y - d }
                    if y + d < h, prev[y + d] < best { best = prev[y + d]; arg = y + d }
                }
                cur[y] = -g[y * w + x] + best
                back[x * h + y] = Int32(arg)
            }
            swap(&prev, &cur)
        }
        var y = 0
        for r in 1..<h where prev[r] < prev[y] { y = r }
        var path = [Int](repeating: 0, count: w)
        for x in stride(from: w - 1, through: 0, by: -1) {
            path[x] = y
            y = Int(back[x * h + y])
        }

        // Strong along most of its length, with real sky above it.
        var skyValues: [Float] = []
        for i in 0..<n where sky[i] != 0 && g[i] > 0 { skyValues.append(g[i]) }
        let typical = skyValues.isEmpty ? 0 : Double(median(skyValues.map(Double.init)))
        let threshold = Float(max(4.0, typical * 3))
        var strong = 0
        for x in 0..<w where g[path[x] * w + x] > threshold { strong += 1 }
        let covered = Double(strong) / Double(w)
        if covered < 0.7 || median(path.map(Double.init)) < Double(h) * 0.12 { return nil }

        // A real ridge has land under it, not more of the clear sky above it. Check locally,
        // so a line that is a cloud underside in places only cuts where it's a real ridge.
        var key = [Int32](repeating: 0, count: n)
        var blue = [Bool](repeating: false, count: n)
        for i in 0..<n {
            let q0 = Int32(L[i] / 8), q1 = Int32(A[i] / 8), q2 = Int32(B[i] / 8)
            key[i] = q0 * 1024 + q1 * 32 + q2
            let r = Float(rgba[i * 4]), gg = Float(rgba[i * 4 + 1]), b = Float(rgba[i * 4 + 2])
            let mx = max(r, max(gg, b)), mn = min(r, min(gg, b))
            let s = mx > 0 ? (mx - mn) / mx * 255 : 0
            blue[i] = hue[i] > 170 && hue[i] < 260 && s > 38 && mx > 90
        }
        let hf = Double(h)
        var valid = [Bool](repeating: false, count: w)
        let win = 8, half = 28
        var counts = [Int32](repeating: 0, count: 32 * 1024)
        var x0 = 0
        while x0 < w {
            let a0 = max(0, x0 - half), a1 = min(w, x0 + win + half)
            var above: [Int32] = [], aboveBlue: [Int32] = []
            for x in a0..<a1 {
                let limit = Double(path[x]) - hf * 0.01
                var yy = 0
                while Double(yy) < limit && yy < h {
                    let i = yy * w + x
                    if sky[i] != 0 {
                        above.append(key[i])
                        if blue[i] { aboveBlue.append(key[i]) }
                    }
                    yy += 1
                }
            }
            if Double(aboveBlue.count) > 0.25 * Double(above.count) { above = aboveBlue }
            var below: [Int32] = []
            for x in max(0, x0 - 4)..<min(w, x0 + win + 4) {
                let lo = Double(path[x]) + hf * 0.015, hi = Double(path[x]) + hf * 0.07
                for yy in 0..<h where Double(yy) > lo && Double(yy) < hi && sky[yy * w + x] != 0 {
                    below.append(key[yy * w + x])
                }
            }
            let end = min(w, x0 + win)
            if below.count < 20 {
                for x in x0..<end { valid[x] = true }   // land right below: nothing left to cut
            } else if above.count >= 50 {
                for k in above { counts[Int(k)] += 1 }
                let minCount = 0.01 * Double(above.count)
                var common = 0
                for k in below where Double(counts[Int(k)]) > minCount { common += 1 }
                for k in above { counts[Int(k)] = 0 }
                let isRidge = Double(common) / Double(below.count) < 0.35
                for x in x0..<end { valid[x] = isRidge }
            }
            x0 += win
        }
        // Drop short runs either way.
        var runs: [Range<Int>] = []
        var start = 0
        for x in 1...w where x == w || valid[x] != valid[x - 1] {
            runs.append(start..<x)
            start = x
        }
        for run in runs where Double(run.count) < Double(w) * 0.08 {
            let flipped = !valid[run.lowerBound]
            for x in run { valid[x] = flipped }
        }
        let validCount = valid.filter { $0 }.count
        if Double(validCount) < 0.25 * Double(w) { return nil }

        var smooth = blur1D(path.map(Float.init), sigma: 1, size: 9)
        for x in 0..<w where !valid[x] { smooth[x] = Float(h + 1) }
        return smooth
    }

    // MARK: - Helpers

    private static func reflect(_ i: Int, _ n: Int) -> Int {
        guard n > 1 else { return 0 }
        var i = i
        while i < 0 || i >= n {
            if i < 0 { i = -i }
            if i >= n { i = 2 * n - 2 - i }
        }
        return i
    }

    private static func kernel(sigma: Double, size: Int) -> [Float] {
        let c = Double(size - 1) / 2
        var k = (0..<size).map { exp(-pow(Double($0) - c, 2) / (2 * sigma * sigma)) }
        let s = k.reduce(0, +)
        k = k.map { $0 / s }
        return k.map(Float.init)
    }

    private static func blur1D(_ v: [Float], sigma: Double, size: Int) -> [Float] {
        let k = kernel(sigma: sigma, size: size), r = size / 2, n = v.count
        var out = [Float](repeating: 0, count: n)
        for i in 0..<n {
            var s: Float = 0
            for j in 0..<size { s += k[j] * v[reflect(i + j - r, n)] }
            out[i] = s
        }
        return out
    }

    private static func blur(_ src: [Float], _ w: Int, _ h: Int, sigma: Double, size: Int) -> [Float] {
        let k = kernel(sigma: sigma, size: size), r = size / 2
        var tmp = [Float](repeating: 0, count: w * h)
        var out = tmp
        for y in 0..<h {
            let row = y * w
            for x in 0..<w {
                var s: Float = 0
                for j in 0..<size { s += k[j] * src[row + reflect(x + j - r, w)] }
                tmp[row + x] = s
            }
        }
        for y in 0..<h {
            for x in 0..<w {
                var s: Float = 0
                for j in 0..<size { s += k[j] * tmp[reflect(y + j - r, h) * w + x] }
                out[y * w + x] = s
            }
        }
        return out
    }

    /// Max (dilate) or min (erode) over a k x k box; pixels outside the image are ignored.
    private static func morph(_ src: [UInt8], _ w: Int, _ h: Int, _ k: Int, max useMax: Bool) -> [UInt8] {
        let r = k / 2
        var tmp = src, out = src
        for y in 0..<h {
            for x in 0..<w {
                var v: UInt8 = useMax ? 0 : 1
                for xx in max(0, x - r)...min(w - 1, x + r) {
                    let s = src[y * w + xx]
                    v = useMax ? Swift.max(v, s) : Swift.min(v, s)
                }
                tmp[y * w + x] = v
            }
        }
        for y in 0..<h {
            for x in 0..<w {
                var v: UInt8 = useMax ? 0 : 1
                for yy in max(0, y - r)...min(h - 1, y + r) {
                    let s = tmp[yy * w + x]
                    v = useMax ? Swift.max(v, s) : Swift.min(v, s)
                }
                out[y * w + x] = v
            }
        }
        return out
    }

    private static func dilate(_ s: [UInt8], _ w: Int, _ h: Int, _ k: Int) -> [UInt8] { morph(s, w, h, k, max: true) }
    private static func erode(_ s: [UInt8], _ w: Int, _ h: Int, _ k: Int) -> [UInt8] { morph(s, w, h, k, max: false) }

    /// The parts of `mask` (4-connected) that touch the top or the bottom row.
    private static func connected(_ mask: [UInt8], _ w: Int, _ h: Int, fromTop: Bool) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: w * h)
        var stack: [Int] = []
        let row = fromTop ? 0 : h - 1
        for x in 0..<w where mask[row * w + x] != 0 {
            out[row * w + x] = 1
            stack.append(row * w + x)
        }
        while let i = stack.popLast() {
            let x = i % w, y = i / w
            if x > 0, mask[i - 1] != 0, out[i - 1] == 0 { out[i - 1] = 1; stack.append(i - 1) }
            if x < w - 1, mask[i + 1] != 0, out[i + 1] == 0 { out[i + 1] = 1; stack.append(i + 1) }
            if y > 0, mask[i - w] != 0, out[i - w] == 0 { out[i - w] = 1; stack.append(i - w) }
            if y < h - 1, mask[i + w] != 0, out[i + w] == 0 { out[i + w] = 1; stack.append(i + w) }
        }
        return out
    }

    private static let linear: [Float] = (0..<256).map { c in
        let v = Float(c) / 255
        return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
    }

    /// sRGB (0...255) to Lab on OpenCV's 8-bit scale (L x 2.55, a + 128, b + 128).
    private static func lab(_ r: Float, _ g: Float, _ b: Float) -> (Float, Float, Float) {
        func lin(_ c: Float) -> Float { linear[Int(max(0, min(255, c)))] }
        let R = lin(r), G = lin(g), B = lin(b)
        let X = (0.412453 * R + 0.357580 * G + 0.180423 * B) / 0.950456
        let Y = 0.212671 * R + 0.715160 * G + 0.072169 * B
        let Z = (0.019334 * R + 0.119193 * G + 0.950227 * B) / 1.088754
        func f(_ t: Float) -> Float { t > 0.008856 ? cbrt(t) : 7.787 * t + 16.0 / 116.0 }
        let l: Float = Y > 0.008856 ? 116 * cbrt(Y) - 16 : 903.3 * Y
        return (l * 255 / 100, 500 * (f(X) - f(Y)) + 128, 200 * (f(Y) - f(Z)) + 128)
    }

    private static func median(_ v: [Double]) -> Double { percentile(v, 50) }

    /// numpy-style percentile (linear interpolation).
    static func percentile(_ v: [Double], _ p: Double) -> Double {
        guard !v.isEmpty else { return 0 }
        let s = v.sorted()
        let pos = p / 100 * Double(s.count - 1)
        let lo = Int(pos.rounded(.down)), hi = min(s.count - 1, lo + 1)
        return s[lo] + (s[hi] - s[lo]) * (pos - Double(lo))
    }
}

// MARK: - Core Image glue

#if canImport(CoreImage)
extension SkyMask {
    /// Analyses a canvas-sized frame. Returns the mask and the frame's pixels at analysis size.
    static func analyse(_ frame: CIImage, canvas: CGRect, context: CIContext) -> SkyMask? {
        let w = analysisWidth
        let h = Int((Double(w) * canvas.height / canvas.width).rounded())
        guard let pixels = rgba(of: frame, canvas: canvas, width: w, height: h, context: context) else { return nil }
        return compute(rgba: pixels, width: w, height: h)
    }

    /// 8-bit RGBA pixels of `image` (cropped to `canvas`) scaled to `width` x `height`, row 0 at the top.
    static func rgba(of image: CIImage, canvas: CGRect, width w: Int, height h: Int, context: CIContext) -> [UInt8]? {
        let sx = CGFloat(w) / canvas.width, sy = CGFloat(h) / canvas.height
        let small = image.cropped(to: canvas)
            .transformed(by: CGAffineTransform(translationX: -canvas.minX, y: -canvas.minY))
            .transformed(by: CGAffineTransform(scaleX: sx, y: sy))
        let rect = CGRect(x: 0, y: 0, width: w, height: h)
        guard let cg = context.createCGImage(small, from: rect) else { return nil }
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let ok: Bool = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let ctx = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(cg, in: rect)
            return true
        }
        return ok ? pixels : nil
    }

    /// One channel of a mask image (0...255) at analysis size, row 0 at the top.
    static func gray(of image: CIImage, canvas: CGRect, width w: Int, height h: Int, context: CIContext) -> [UInt8]? {
        guard let px = rgba(of: image, canvas: canvas, width: w, height: h, context: context) else { return nil }
        return (0..<(w * h)).map { px[$0 * 4] }
    }

    /// The mask as a soft, canvas-sized image: white = sky.
    /// The sky as a full-size mask. With a `guide` (the frame it came from) the edge is
    /// snapped to the picture's own edges, see `snap`.
    func image(canvas: CGRect, guide: CIImage?) -> CIImage? {
        guard let coarse = image(canvas: canvas) else { return nil }
        guard let guide else { return coarse }
        return Self.snap(coarse, to: guide, canvas: canvas)
    }

    /// Snaps a soft mask's edge to the edges in `guide` with a guided filter, so text tucked
    /// behind the land follows the exact ridge line, trees and rocks included.
    static func snap(_ coarse: CIImage, to guide: CIImage, canvas: CGRect) -> CIImage {
        guard let filter = CIFilter(name: "CIGuidedFilter") else { return coarse }
        // At half size: edges land within a pixel or two and it costs a quarter as much.
        let half = CGAffineTransform(scaleX: 0.5, y: 0.5)
        let small = canvas.applying(half)
        let luma = guide.applyingFilter("CIColorControls", parameters: [
            kCIInputSaturationKey: 0.0, kCIInputContrastKey: 1.0, kCIInputBrightnessKey: 0.0,
        ]).transformed(by: half).cropped(to: small)
        filter.setValue(coarse.transformed(by: half).cropped(to: small), forKey: kCIInputImageKey)
        filter.setValue(luma, forKey: "inputGuideImage")
        filter.setValue(4.0, forKey: kCIInputRadiusKey)
        filter.setValue(0.0004, forKey: "inputEpsilon")
        guard let output = filter.outputImage else { return coarse }
        let snapped = output.cropped(to: small).clampedToExtent()
            .transformed(by: CGAffineTransform(scaleX: 2, y: 2)).cropped(to: canvas)
        // Firm the edge up again (a slight anti-aliased ramp, not a blur).
        return snapped.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 2.2, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 2.2, y: 0, z: 0, w: 0),
            "inputBVector": CIVector(x: 2.2, y: 0, z: 0, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            "inputBiasVector": CIVector(x: -0.6, y: -0.6, z: -0.6, w: 0),
        ]).applyingFilter("CIColorClamp").cropped(to: canvas)
    }

    func image(canvas: CGRect) -> CIImage? {
        guard !sky.isEmpty else { return nil }
        let bytes = sky.map { $0 != 0 ? UInt8(255) : UInt8(0) }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let cg = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8,
                               bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                               bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                               provider: provider, decode: nil, shouldInterpolate: true,
                               intent: .defaultIntent) else { return nil }
        let scaled = CIImage(cgImage: cg)
            .transformed(by: CGAffineTransform(scaleX: canvas.width / CGFloat(width), y: canvas.height / CGFloat(height)))
            .transformed(by: CGAffineTransform(translationX: canvas.minX, y: canvas.minY))
        // Soften the stair-steps, then firm the edge back up.
        let soft = scaled.clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 2.5])
            .cropped(to: canvas)
        return soft.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 1.6, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 1.6, y: 0, z: 0, w: 0),
            "inputBVector": CIVector(x: 1.6, y: 0, z: 0, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            "inputBiasVector": CIVector(x: -0.3, y: -0.3, z: -0.3, w: 0),
        ]).applyingFilter("CIColorClamp")
    }
}
#endif
