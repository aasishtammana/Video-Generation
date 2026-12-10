import CoreImage
import CoreText
import UIKit

/// Draws the animated text: the opening title in any of its animations, its subtitle or
/// vertical tag, and the captions (day labels, POV, Top 5 places, journal dates).
///
/// Letters and lines are drawn once with UIKit and cached; each frame only moves, fades, blurs
/// and crops them with Core Image, so it is quick enough for live playback.
final class TextRenderer {
    private var cache: [String: CIImage] = [:]
    private var layouts: [String: TitleLayout] = [:]
    private var fits: [String: CGFloat] = [:]

    /// Where the title ended up on the last frame, for placing the tag and subtitle
    /// (canvas coordinates, y up).
    private var titleRect: CGRect?
    private var titleFontSize: CGFloat = 0

    /// Set by the renderer when the opening shot has a clear skyline: the baseline (canvas
    /// coordinates, y up) the Skyline rise title rises to from behind the land. Text that goes
    /// behind the subject is then returned in the `sky` layer, which the renderer clips to
    /// the sky so the land and people stay in front.
    var skylineBaseline: CGFloat?
    /// In skyline mode the title may have to shrink to fit in the sky above the ridge.
    var skylineMaxSize: CGFloat?

    /// One line of a title: its letters and where each starts.
    struct Line {
        var text: String
        var chars: [String]
        var offsets: [CGFloat]
        var totalWidth: CGFloat

        /// Width of letter i, without the letter spacing after it.
        func charWidth(_ i: Int, kern: CGFloat) -> CGFloat {
            (i + 1 < offsets.count ? offsets[i + 1] : totalWidth) - offsets[i] - kern
        }
    }

    private struct TitleLayout {
        /// The whole text on one line (its width is what the skyline measures).
        var one: Line
        /// One line, or two when a long name would be small on one.
        var lines: [Line]
        var fontName: String
        var size: CGFloat
        var kern: CGFloat
        var ascender: CGFloat
        /// Below the baseline, as a positive number.
        var descender: CGFloat
        var capHeight: CGFloat
        var shadow: Bool
        /// Fraction of the frame height, from the bottom.
        var centerFrac: CGFloat
        var maxWidth: CGFloat
        var totalWidth: CGFloat { one.totalWidth }
    }

    private struct Word {
        var start: Int
        var end: Int
        var text: String
        var x0: CGFloat
        var x1: CGFloat
    }

    /// Everything one line of a title needs to draw itself.
    private struct LineContext {
        var overlay: TextOverlay
        var layout: TitleLayout
        var line: Line
        var x: CGFloat
        var baseline: CGFloat
        var centerY: CGFloat
        var caps: CGRect
        var local: Double
        var beat: Double
        var keepsToEnd: Bool
        /// Letters (and words) in the lines before this one, and in the whole title.
        var first: Int
        var total: Int
        var k: Int
        var n: Int
        var last: Bool
        var wFirst: Int
        var wTotal: Int
        var color: UIColor
        var shadow: Bool
    }

    struct RGB {
        var r: CGFloat
        var g: CGFloat
        var b: CGFloat
        var ui: UIColor { UIColor(red: r, green: g, blue: b, alpha: 1) }
        var ci: CIColor { CIColor(red: r, green: g, blue: b) }
        var luma: CGFloat { 0.299 * r + 0.587 * g + 0.114 * b }
        var key: String { "\(Int(r * 255)),\(Int(g * 255)),\(Int(b * 255))" }
    }

    private static let boardYellow = RGB(r: 1, g: 0.83, b: 0.31)
    private static let stampRed = RGB(r: 0.91, g: 0.28, b: 0.23)
    private static let neonPink = RGB(r: 1, g: 0.31, b: 0.66)
    private static let popYellow = RGB(r: 1, g: 0.82, b: 0.25)
    private static let glyphs = Array("ABCDEFGHJKLMNPRSTUVWXYZ0123456789#%&").map { String($0) }

    static let pad: CGFloat = 30

    // MARK: Fonts

    static func font(_ name: String, _ size: CGFloat, fallback: UIFont.Weight = .heavy) -> UIFont {
        UIFont(name: name, size: size) ?? UIFont.systemFont(ofSize: size, weight: fallback)
    }

    private static func attributes(font: UIFont, kern: CGFloat, alpha: CGFloat = 1,
                                   color: UIColor = .white) -> [NSAttributedString.Key: Any] {
        [.font: font, .kern: kern, .foregroundColor: color.withAlphaComponent(alpha)]
    }

    private static func width(_ text: String, font: UIFont, kern: CGFloat) -> CGFloat {
        NSAttributedString(string: text, attributes: [.font: font, .kern: kern]).size().width
    }

    /// Dark ink, for text on paper (Journal, prints).
    static let ink = UIColor(red: 0.16, green: 0.15, blue: 0.2, alpha: 1)

    /// Set by the renderer: the frame drawn around the shots (some text sits on the paper).
    var frame: FrameKind = .none
    /// The user's title font and colour (nil = the style's own).
    var fontOverride: TitleFont? = nil
    var colorOverride: TitleColor? = nil

    private var titleColor: UIColor {
        guard let c = colorOverride?.rgb else { return .white }
        return UIColor(red: c.r, green: c.g, blue: c.b, alpha: 1)
    }

    /// The person's colour if they picked one, else the animation's own.
    private func accent(_ fallback: RGB) -> RGB {
        guard let c = colorOverride?.rgb else { return fallback }
        return RGB(r: c.r, g: c.g, b: c.b)
    }

    /// Cache-key part for the overrides.
    private var styleKey: String { "\(fontOverride?.rawValue ?? "-")|\(colorOverride?.rawValue ?? "-")|\(frame.rawValue)" }

    private static func colorKey(_ color: UIColor) -> String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        return "\(Int(r * 255)),\(Int(g * 255)),\(Int(b * 255)),\(Int(a * 255))"
    }

    private struct TitleSpec {
        var fontName: String
        var maxSize: CGFloat
        var minSize: CGFloat
        var kernRatio: CGFloat
        var maxWidth: CGFloat
        var centerY: CGFloat      // fraction of the frame height, from the bottom
        var shadow: Bool
    }

    /// The look's title spec, with the lettering of the board and the stamp, and the user's font.
    private func spec(for look: TitleLook, motion: TitleMotion? = nil) -> TitleSpec {
        var spec = Self.spec(for: look)
        if motion == .flap {
            spec.fontName = "BebasNeue-Regular"; spec.maxSize = 150; spec.minSize = 40; spec.kernRatio = 0
        } else if motion == .stamp {
            spec.fontName = "Futura-CondensedExtraBold"; spec.maxSize = 180; spec.minSize = 56
            spec.kernRatio = 0.05; spec.maxWidth = FX.width - 300
        }
        // On the journal page the title has to fit in the strip above the photo.
        if frame == .journal { spec.maxSize = min(spec.maxSize, 180) }
        guard let font = fontOverride else { return spec }
        // The portal needs thick letters to see the shot through.
        if look == .portal && ![.anton, .bebas, .heavy, .futura].contains(font) { return spec }
        spec.fontName = font.fontName
        // The wide look keeps its spacing for capitals; handwriting and serifs never get spaced out.
        if look != .wide || font.prefersTitleCase { spec.kernRatio = font.kernRatio }
        if font == .thin || font == .typewriter { spec.maxSize = min(spec.maxSize, 200) }
        return spec
    }

    private static func spec(for look: TitleLook) -> TitleSpec {
        switch look {
        case .reveal:
            // Big enough to fill the frame: the trend look for a title behind the subject.
            return TitleSpec(fontName: "Anton-Regular", maxSize: 600, minSize: 80, kernRatio: 0.02,
                             maxWidth: FX.width - 120, centerY: 0.66, shadow: true)
        case .punch:
            return TitleSpec(fontName: "Anton-Regular", maxSize: 380, minSize: 70, kernRatio: 0.01,
                             maxWidth: FX.width - 140, centerY: 0.52, shadow: true)
        case .type:
            return TitleSpec(fontName: "BebasNeue-Regular", maxSize: 330, minSize: 80, kernRatio: 0.04,
                             maxWidth: FX.width - 160, centerY: 0.54, shadow: true)
        case .rise:
            return TitleSpec(fontName: "AvenirNext-Heavy", maxSize: 190, minSize: 64, kernRatio: 0.06,
                             maxWidth: FX.width - 140, centerY: 0.53, shadow: true)
        case .elegant:
            return TitleSpec(fontName: "Didot-Italic", maxSize: 190, minSize: 56, kernRatio: 0.02,
                             maxWidth: FX.width - 180, centerY: 0.44, shadow: true)
        case .wide:
            return TitleSpec(fontName: "AvenirNext-Regular", maxSize: 140, minSize: 44, kernRatio: 0.42,
                             maxWidth: FX.width - 120, centerY: 0.5, shadow: true)
        case .script:
            return TitleSpec(fontName: "GreatVibes-Regular", maxSize: 230, minSize: 70, kernRatio: 0,
                             maxWidth: FX.width - 140, centerY: 0.56, shadow: true)
        case .vcr:
            return TitleSpec(fontName: "VT323-Regular", maxSize: 170, minSize: 60, kernRatio: 0.03,
                             maxWidth: FX.width - 160, centerY: 0.5, shadow: true)
        case .portal:
            return TitleSpec(fontName: "Anton-Regular", maxSize: 1100, minSize: 200, kernRatio: 0.01,
                             maxWidth: FX.width - 140, centerY: 0.5, shadow: false)
        case .statement:
            return TitleSpec(fontName: "Anton-Regular", maxSize: 280, minSize: 90, kernRatio: 0.02,
                             maxWidth: FX.width - 110, centerY: 0.6, shadow: true)
        case .none:
            return TitleSpec(fontName: "Anton-Regular", maxSize: 200, minSize: 60, kernRatio: 0,
                             maxWidth: FX.width - 120, centerY: 0.5, shadow: true)
        }
    }

    // MARK: Drawing

    private func store(_ key: String, _ image: CIImage) {
        if cache.count > 700 { cache.removeAll() }
        cache[key] = image
    }

    /// The string as a CIImage with a soft shadow; extent starts at the origin. The text sits
    /// `pad` in from the top-left corner.
    private func image(_ text: String, attributes: [NSAttributedString.Key: Any], key: String,
                       shadow: Bool = true, pad: CGFloat = TextRenderer.pad,
                       glow: (color: UIColor, blur: CGFloat)? = nil) -> CIImage? {
        if let cached = cache[key] { return cached }
        let string = NSAttributedString(string: text, attributes: attributes)
        let size = string.size()
        let canvas = CGSize(width: ceil(size.width + pad * 2), height: ceil(size.height + pad * 2))
        guard canvas.width > 1, canvas.height > 1 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let rendered = UIGraphicsImageRenderer(size: canvas, format: format).image { context in
            if let glow {
                context.cgContext.setShadow(offset: .zero, blur: glow.blur, color: glow.color.cgColor)
            } else if shadow {
                context.cgContext.setShadow(offset: CGSize(width: 0, height: 3), blur: 18,
                                            color: UIColor.black.withAlphaComponent(0.4).cgColor)
            }
            string.draw(at: CGPoint(x: pad, y: pad))
        }
        guard let cgImage = rendered.cgImage else { return nil }
        let result = CIImage(cgImage: cgImage)
        store(key, result)
        return result
    }

    /// Anything drawn with UIKit (origin top-left), cached.
    private func drawn(_ key: String, size: CGSize, draw: (CGContext) -> Void) -> CIImage? {
        if let cached = cache[key] { return cached }
        guard size.width >= 1, size.height >= 1 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let rendered = UIGraphicsImageRenderer(size: size, format: format).image { draw($0.cgContext) }
        guard let cg = rendered.cgImage else { return nil }
        let result = CIImage(cgImage: cg)
        store(key, result)
        return result
    }

    /// Moves a text image (drawn `pad` in from its top-left) so its pen starts at `x` and its
    /// baseline sits at `baseline` (y up).
    private func put(_ image: CIImage, x: CGFloat, baseline: CGFloat, ascender: CGFloat,
                     pad: CGFloat = TextRenderer.pad) -> CIImage {
        FX.translated(image, x: x - pad, y: baseline - (image.extent.height - pad - ascender))
    }

    private func over(_ top: CIImage?, _ bottom: CIImage?) -> CIImage? {
        guard let top else { return bottom }
        guard let bottom else { return top }
        return top.composited(over: bottom)
    }

    private func rect(_ r: CGRect, color: CIColor) -> CIImage {
        CIImage(color: color).cropped(to: r)
    }

    private func roundedRect(_ r: CGRect, radius: CGFloat, color: CIColor) -> CIImage? {
        guard r.width > 0.5, r.height > 0.5 else { return nil }
        return CIFilter(name: "CIRoundedRectangleGenerator", parameters: [
            "inputExtent": CIVector(cgRect: r),
            "inputRadius": min(radius, min(r.width, r.height) / 2),
            "inputColor": color,
        ])?.outputImage?.cropped(to: r)
    }

    private static func ciColor(_ color: UIColor) -> CIColor { CIColor(color: color) }

    // MARK: Layout

    /// The largest size (stepping down from `size`) at which `text` fits in `maxWidth`.
    private func fitSize(_ fontName: String, _ size: CGFloat, _ text: String, kernPerSize: CGFloat,
                         maxWidth: CGFloat) -> CGFloat {
        let key = "\(fontName)|\(size)|\(kernPerSize)|\(maxWidth)|\(text)"
        if let known = fits[key] { return known }
        var s = size
        while s > 12 && Self.width(text, font: Self.font(fontName, s), kern: s * kernPerSize) > maxWidth { s -= 1 }
        if fits.count > 300 { fits.removeAll() }
        fits[key] = s
        return s
    }

    private func titleLayout(_ text: String, look: TitleLook, motion: TitleMotion? = nil) -> TitleLayout {
        let cap = look == .reveal ? skylineMaxSize : nil
        let key = "\(look)|\(motion?.rawValue ?? "-")|\(text)|\(cap ?? 0)|\(styleKey)"
        if let layout = layouts[key] { return layout }
        let spec = self.spec(for: look, motion: motion)
        let top = min(spec.maxSize, cap ?? spec.maxSize)
        func measure(_ t: String, _ size: CGFloat) -> CGFloat {
            Self.width(t, font: Self.font(spec.fontName, size), kern: size * spec.kernRatio)
        }
        var size = top
        while size > spec.minSize && measure(text, size) > spec.maxWidth { size -= 6 }
        // A long name still too wide at the style's smallest size keeps shrinking: never cut off.
        while size > 24 && measure(text, size) > spec.maxWidth { size -= 2 }
        var split: [String]? = nil
        // A long name that would be small on one line goes on two (not with the skyline title,
        // which sits on one line behind the ridge).
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        let words = trimmed.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        if cap == nil && size < spec.minSize * 1.25 && words.count > 1 {
            var best: (lines: [String], size: CGFloat)? = nil
            for k in 1..<words.count {
                let a = words[..<k].joined(separator: " "), b = words[k...].joined(separator: " ")
                var s2 = (top * 0.8).rounded()
                while s2 > 24 && max(measure(a, s2), measure(b, s2)) > spec.maxWidth { s2 -= 2 }
                if best == nil || s2 > best!.size { best = ([a, b], s2) }
            }
            if let best, best.size > size * 1.2 {
                size = best.size
                split = best.lines
            }
        }
        let font = Self.font(spec.fontName, size)
        let kern = size * spec.kernRatio
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .kern: kern]
        func line(_ t: String) -> Line {
            let chars = t.map { String($0) }
            var offsets: [CGFloat] = []
            var prefix = ""
            for ch in chars {
                offsets.append(prefix.isEmpty ? 0 : NSAttributedString(string: prefix, attributes: attrs).size().width)
                prefix += ch
            }
            return Line(text: t, chars: chars, offsets: offsets,
                        totalWidth: NSAttributedString(string: t, attributes: attrs).size().width)
        }
        let one = line(text)
        let layout = TitleLayout(one: one, lines: split.map { $0.map(line) } ?? [one],
                                 fontName: spec.fontName, size: size, kern: kern,
                                 ascender: font.ascender, descender: abs(font.descender),
                                 capHeight: font.capHeight, shadow: spec.shadow, centerFrac: spec.centerY,
                                 maxWidth: spec.maxWidth)
        if layouts.count > 200 { layouts.removeAll() }
        layouts[key] = layout
        return layout
    }

    /// Width and capital height of a title, as it will be drawn, and how many lines it takes.
    func titleMetrics(_ text: String, look: TitleLook) -> (width: CGFloat, capHeight: CGFloat, size: CGFloat, lines: Int) {
        let layout = titleLayout(text, look: look, motion: look == .reveal ? .skyline : nil)
        return (layout.totalWidth, layout.capHeight, layout.size, layout.lines.count)
    }

    private func words(of line: Line, kern: CGFloat) -> [Word] {
        var out: [Word] = []
        let n = line.chars.count
        var i = 0
        while i < n {
            while i < n && line.chars[i].trimmingCharacters(in: .whitespaces).isEmpty { i += 1 }
            if i >= n { break }
            var j = i
            while j < n && !line.chars[j].trimmingCharacters(in: .whitespaces).isEmpty { j += 1 }
            out.append(Word(start: i, end: j, text: line.chars[i..<j].joined(),
                            x0: line.offsets[i], x1: line.offsets[j - 1] + line.charWidth(j - 1, kern: kern)))
            i = j
        }
        return out
    }

    // MARK: Layers

    /// The text on screen at `t`, split into what goes behind the land (sky), behind the
    /// subject, and in front.
    func layers(_ overlays: [TextOverlay], at t: Double, beat: Double,
                reelDuration: Double) -> (sky: CIImage?, behind: CIImage?, front: CIImage?) {
        var sky: CIImage? = nil
        var behind: CIImage? = nil
        var front: CIImage? = nil
        // Titles first so tags and subtitles can line up with them.
        let ordered = overlays.sorted { a, b in
            if case .title = a.style, !isTitle(b) { return true }
            return false
        }
        for overlay in ordered {
            let local = t - overlay.start
            guard local >= 0, local < overlay.duration else { continue }
            let keepsToEnd = overlay.start + overlay.duration >= reelDuration - 0.05
            let layer: CIImage?
            switch overlay.style {
            case .title(let look):
                layer = drawTitle(overlay, look: look, local: local, beat: beat, keepsToEnd: keepsToEnd)
            case .subtitle:
                layer = drawSubtitle(overlay, local: local, keepsToEnd: keepsToEnd)
            case .tag:
                layer = drawTag(overlay, local: local, keepsToEnd: keepsToEnd)
            case .chapter:
                layer = drawChapter(overlay, local: local)
            case .pov:
                layer = drawPOV(overlay, local: local)
            case .countdown:
                layer = drawCountdown(overlay, local: local)
            case .note:
                layer = frame == .journal ? drawJournalNote(overlay, local: local) : nil   // prints draw their own
            }
            guard let layer else { continue }
            var isTag = false
            if case .tag = overlay.style { isTag = true }
            if overlay.behindSubject && skylineBaseline != nil {
                sky = over(layer, sky)
            } else if overlay.behindSubject && !isTag {
                behind = over(layer, behind)
            } else {
                front = over(layer, front)
            }
        }
        return (sky, behind, front)
    }

    private func isTitle(_ overlay: TextOverlay) -> Bool {
        if case .title = overlay.style { return true }
        return false
    }

    private func exitAmount(_ overlay: TextOverlay, local: Double, length: Double, keepsToEnd: Bool) -> Double {
        if keepsToEnd { return 0 }
        return FX.clamp((local - (overlay.duration - length)) / length)
    }

    // MARK: Small maths

    /// Repeatable noise in [0, 1) from whole numbers: the same frame always looks the same.
    static func hash(_ a: Int, _ b: Int = 0, _ c: Int = 0) -> Double {
        let ua = UInt32(truncatingIfNeeded: a), ub = UInt32(truncatingIfNeeded: b), uc = UInt32(truncatingIfNeeded: c)
        var h: UInt32 = (ua &* 374_761_393) ^ (ub &* 668_265_263) ^ (uc &* 1_274_126_177) ^ 0x5bd1_e995
        h = (h ^ (h >> 15)) &* 2_246_822_519
        h = (h ^ (h >> 13)) &* 3_266_489_917
        return Double(h ^ (h >> 16)) / 4_294_967_296
    }

    private static func easeOutBounce(_ x: Double) -> Double {
        let c = FX.clamp(x), n1 = 7.5625, d1 = 2.75
        if c < 1 / d1 { return n1 * c * c }
        if c < 2 / d1 { let t = c - 1.5 / d1; return n1 * t * t + 0.75 }
        if c < 2.5 / d1 { let t = c - 2.25 / d1; return n1 * t * t + 0.9375 }
        let t = c - 2.625 / d1
        return n1 * t * t + 0.984375
    }

    private static func lerp(_ a: CGFloat, _ b: CGFloat, _ q: Double) -> CGFloat { a + (b - a) * CGFloat(q) }

    /// `a` modulo `b`, for positive `b`, never negative.
    private static func mod(_ a: Double, _ b: Double) -> Double {
        let r = a.truncatingRemainder(dividingBy: b)
        return r < 0 ? r + b : r
    }

    // MARK: Titles

    private func drawTitle(_ overlay: TextOverlay, look: TitleLook, local: Double, beat: Double,
                           keepsToEnd: Bool) -> CIImage? {
        switch look {
        case .none, .portal: return nil   // the portal is drawn by the renderer, as a window
        case .statement: return drawStatement(overlay, local: local, keepsToEnd: keepsToEnd)
        default: break
        }
        let motion = overlay.titleMotion ?? .reveal
        if motion == .flap { return drawBoard(overlay, look: look, local: local, keepsToEnd: keepsToEnd) }
        if motion == .stamp { return drawStamp(overlay, look: look, local: local, keepsToEnd: keepsToEnd) }
        let layout = titleLayout(overlay.text, look: look, motion: motion)
        if motion == .skyline, let finalBase = skylineBaseline, layout.lines.count == 1 {
            titleFontSize = layout.size
            return drawSkylineRise(overlay, layout: layout, finalBase: finalBase, local: local, keepsToEnd: keepsToEnd)
        }
        let anim: TitleMotion = motion == .skyline ? .reveal : motion
        // On the Journal's cream page titles are inked, without a shadow.
        let onPaper = frame == .journal && colorOverride == nil
        let lines = layout.lines
        let n = lines.count
        let lineH = layout.capHeight * 1.3
        var centerY = FX.height * layout.centerFrac
        if frame == .journal { centerY = FX.height * 0.9 - CGFloat(n - 1) * lineH / 2 }
        let total = lines.reduce(0) { $0 + $1.chars.count }
        let wordCounts = lines.map { words(of: $0, kern: layout.kern).count }
        let wTotal = wordCounts.reduce(0, +)
        var first = 0, wFirst = 0
        var box: CGRect? = nil
        var out: CIImage? = nil
        for (k, line) in lines.enumerated() {
            let x = (FX.width - line.totalWidth) / 2
            let baseline = centerY - (layout.ascender - layout.descender) / 2 - (CGFloat(k) - CGFloat(n - 1) / 2) * lineH
            let caps = CGRect(x: x, y: baseline, width: line.totalWidth, height: layout.capHeight)
            box = box.map { $0.union(caps) } ?? caps
            let context = LineContext(overlay: overlay, layout: layout, line: line, x: x, baseline: baseline,
                                      centerY: centerY, caps: caps, local: local, beat: beat, keepsToEnd: keepsToEnd,
                                      first: first, total: total, k: k, n: n, last: k == n - 1,
                                      wFirst: wFirst, wTotal: wTotal,
                                      color: onPaper ? Self.ink : titleColor, shadow: onPaper ? false : layout.shadow)
            out = over(titleLine(anim, context), out)
            first += line.chars.count
            wFirst += wordCounts[k]
        }
        titleRect = box
        titleFontSize = layout.size
        return out
    }

    // MARK: Pieces of a title line

    private func fontOf(_ c: LineContext) -> UIFont {
        Self.font(c.layout.fontName, c.layout.size, fallback: c.layout.fontName.contains("Light") ? .ultraLight : .heavy)
    }

    /// Letter i of the line, in `color` (default: the title's).
    private func glyph(_ c: LineContext, _ ch: String, color: UIColor? = nil, shadow: Bool? = nil) -> CIImage? {
        let color = color ?? c.color
        let shadow = shadow ?? c.shadow
        let key = "G|\(c.layout.fontName)|\(c.layout.size)|\(Self.colorKey(color))|\(shadow)|\(ch)"
        return image(ch, attributes: Self.attributes(font: fontOf(c), kern: 0, color: color), key: key, shadow: shadow)
    }

    /// A run of text in the line's font and spacing.
    private func run(_ c: LineContext, _ text: String, color: UIColor? = nil, shadow: Bool? = nil,
                     kern: CGFloat? = nil) -> CIImage? {
        let color = color ?? c.color
        let shadow = shadow ?? c.shadow
        let kern = kern ?? c.layout.kern
        let key = "R|\(c.layout.fontName)|\(c.layout.size)|\(kern)|\(Self.colorKey(color))|\(shadow)|\(text)"
        return image(text, attributes: Self.attributes(font: fontOf(c), kern: kern, color: color), key: key, shadow: shadow)
    }

    /// The whole line as outlines (no fill).
    private func outlineRun(_ c: LineContext, _ text: String, lineWidth: CGFloat, color: UIColor? = nil,
                            shadow: (alpha: CGFloat, blur: CGFloat)? = nil) -> CIImage? {
        let color = color ?? c.color
        let key = "O|\(c.layout.fontName)|\(c.layout.size)|\(c.layout.kern)|\(lineWidth)|\(Self.colorKey(color))|\(shadow?.blur ?? 0)|\(text)"
        if let cached = cache[key] { return cached }
        let font = fontOf(c)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font, .kern: c.layout.kern, .foregroundColor: UIColor.clear,
            .strokeColor: color, .strokeWidth: lineWidth / max(1, c.layout.size) * 100,
        ]
        let string = NSAttributedString(string: text, attributes: attrs)
        let size = string.size()
        let pad = Self.pad
        let result = drawn(key, size: CGSize(width: ceil(size.width + pad * 2), height: ceil(size.height + pad * 2))) { cg in
            if let shadow {
                cg.setShadow(offset: .zero, blur: shadow.blur, color: UIColor.black.withAlphaComponent(shadow.alpha).cgColor)
            }
            string.draw(at: CGPoint(x: pad, y: pad))
        }
        return result
    }

    private func ascender(_ c: LineContext) -> CGFloat { c.layout.ascender }

    // MARK: The animations

    private func titleLine(_ motion: TitleMotion, _ c: LineContext) -> CIImage? {
        let local = c.local
        let L = c.layout
        let line = c.line
        let overlay = c.overlay
        let keepsToEnd = c.keepsToEnd
        let asc = L.ascender
        let colorCI = Self.ciColor(c.color)
        let mid = CGPoint(x: FX.width / 2, y: c.centerY)

        switch motion {
        case .reveal, .skyline:
            // Letters dissolve in out of order, out of a blur; the word then settles slowly.
            let exit = FX.easeIn(exitAmount(overlay, local: local, length: 0.4, keepsToEnd: keepsToEnd))
            let count = max(1, c.total)
            let settle = CGFloat(1.035 - 0.035 * FX.easeOut(local / 2.5))
            var out: CIImage? = nil
            for (i, ch) in line.chars.enumerated() where !ch.trimmingCharacters(in: .whitespaces).isEmpty {
                let order = ((c.first + i) * 7 + 3) % count
                let q = FX.clamp((local - Double(order) * 0.05) / 0.6)
                guard q > 0, let letter = glyph(c, ch) else { continue }
                let e = FX.easeOut(q)
                var placed = put(letter, x: c.x + line.offsets[i], baseline: c.baseline, ascender: asc)
                placed = FX.gaussian(placed, sigma: 14 * (1 - e) + 10 * exit)
                placed = FX.opacity(placed, e * (1 - exit))
                out = over(placed, out)
            }
            return out.map { FX.scaled($0, by: settle, around: mid) }

        case .punch:
            guard let word = run(c, line.text) else { return nil }
            let q = FX.clamp(local / 0.28)
            let exit = FX.easeIn(exitAmount(overlay, local: local, length: 0.18, keepsToEnd: keepsToEnd))
            var scale = 1.8 - 0.8 * FX.easeOutBack(q) + 0.3 * exit
            if local > 0.35 && c.beat > 0 {
                scale *= 1 + 0.05 * exp(-Self.mod(local, c.beat) / 0.08)
            }
            var placed = put(word, x: c.x, baseline: c.baseline, ascender: asc)
            placed = FX.scaled(placed, by: CGFloat(scale), around: mid)
            return FX.opacity(placed, FX.clamp(local / 0.1) * (1 - exit))

        case .type:
            let exit = FX.easeIn(exitAmount(overlay, local: local, length: 0.22, keepsToEnd: keepsToEnd))
            let typed = Double(c.total) * 0.06
            var out: CIImage? = nil
            var shown = 0
            for (i, ch) in line.chars.enumerated() {
                let appear = Double(c.first + i) * 0.06
                guard local >= appear else { break }
                shown = i + 1
                guard let letter = glyph(c, ch), !ch.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
                let q = FX.clamp((local - appear) / 0.05)
                out = over(FX.opacity(put(letter, x: c.x + line.offsets[i], baseline: c.baseline, ascender: asc),
                                      q * (1 - exit)), out)
            }
            let caps = c.caps
            // Underline grows once the word is typed.
            let lineQ = FX.easeInOut((local - typed) / 0.35)
            if c.last && lineQ > 0 {
                let bar = rect(CGRect(x: caps.minX, y: caps.minY - max(14, caps.height * 0.1),
                                      width: line.totalWidth * CGFloat(lineQ), height: max(6, caps.height * 0.035)),
                               color: colorCI)
                out = over(FX.opacity(bar, 1 - exit), out)
            }
            // Blinking cursor while typing.
            let typing = Int(local / 0.06)
            let here = (typing >= c.first && typing < c.first + line.chars.count) || (c.last && typing >= c.total)
            if here && local < typed + 0.3 && Int(local / 0.25) % 2 == 0 {
                let x = c.x + (shown < line.offsets.count ? line.offsets[shown] : line.totalWidth)
                let cursor = rect(CGRect(x: x + 6, y: caps.minY - caps.height * 0.08,
                                         width: max(8, caps.height * 0.05), height: caps.height * 1.16), color: colorCI)
                out = over(cursor, out)
            }
            return out

        case .rise:
            let exit = FX.easeIn(exitAmount(overlay, local: local, length: 0.3, keepsToEnd: keepsToEnd))
            let drift = CGFloat(1 + 0.04 * local / max(overlay.duration, 0.1))
            let stagger = min(0.045, 0.9 / Double(max(1, c.total)))
            var out: CIImage? = nil
            for (i, ch) in line.chars.enumerated() where !ch.trimmingCharacters(in: .whitespaces).isEmpty {
                let q = FX.clamp((local - Double(c.first + i) * stagger) / 0.42)
                guard q > 0, let letter = glyph(c, ch) else { continue }
                let rise = CGFloat(1 - FX.easeOutBack(q)) * -70
                let lift = CGFloat(exit) * 50
                var placed = put(letter, x: c.x + line.offsets[i], baseline: c.baseline + rise + lift, ascender: asc)
                placed = FX.scaled(placed, by: drift, around: mid)
                out = over(FX.opacity(placed, FX.clamp(q * 2.2) * (1 - exit)), out)
            }
            return out

        case .elegant, .wide:
            // Letter spacing relaxes while the line fades in out of a soft blur.
            let wide = motion == .wide
            let q = FX.easeOut(local / (wide ? 2.4 : 1.8))
            let exit = FX.easeIn(exitAmount(overlay, local: local, length: 0.5, keepsToEnd: keepsToEnd))
            let extra = CGFloat((1 - q) * (wide ? 26 : 22)).rounded()
            guard let word = run(c, line.text, kern: L.kern + extra) else { return nil }
            let width = word.extent.width - Self.pad * 2
            let x = (FX.width - width) / 2 + (wide ? extra / 2 : 0)
            var placed = put(word, x: x, baseline: c.baseline, ascender: asc)
            let sigma = wide ? 6 * (1 - FX.easeOut(local / 0.9)) + 6 * exit : 8 * (1 - q) + 6 * exit
            placed = FX.gaussian(placed, sigma: sigma)
            return FX.opacity(placed, FX.clamp(local / (wide ? 0.9 : 1.0)) * (1 - exit))

        case .script:
            // Written on left to right behind a soft-edged wipe.
            guard let word = run(c, line.text) else { return nil }
            let exit = FX.easeIn(exitAmount(overlay, local: local, length: 0.4, keepsToEnd: keepsToEnd))
            let placed = put(word, x: c.x, baseline: c.baseline, ascender: asc)
            let q = FX.easeInOut((local - Double(c.k) * 0.55) / 1.3)
            let edge = placed.extent.minX + (placed.extent.width + 160) * CGFloat(q)
            guard let wipe = CIFilter(name: "CILinearGradient", parameters: [
                "inputPoint0": CIVector(x: edge - 160, y: 0),
                "inputPoint1": CIVector(x: edge, y: 0),
                "inputColor0": CIColor(red: 1, green: 1, blue: 1, alpha: 1),
                "inputColor1": CIColor(red: 0, green: 0, blue: 0, alpha: 0),
            ])?.outputImage?.cropped(to: placed.extent) else { return FX.opacity(placed, 1 - exit) }
            let written = placed.applyingFilter("CIBlendWithAlphaMask", parameters: [
                "inputBackgroundImage": CIImage.empty(),
                "inputMaskImage": wipe,
            ])
            return FX.opacity(written, 1 - exit)

        case .vcr:
            // Camcorder on-screen text: types on fast, with a blinking block cursor.
            let exit = exitAmount(overlay, local: local, length: 0.2, keepsToEnd: keepsToEnd)
            guard exit < 0.5 else { return nil }
            var out: CIImage? = nil
            var shown = 0
            for (i, ch) in line.chars.enumerated() {
                guard local >= Double(c.first + i) * 0.05 else { break }
                shown = i + 1
                guard let letter = glyph(c, ch), !ch.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
                out = over(put(letter, x: c.x + line.offsets[i], baseline: c.baseline, ascender: asc), out)
            }
            let typing = Int(local / 0.05)
            let here = (typing >= c.first && typing < c.first + line.chars.count) || (c.last && typing >= c.total)
            if here && Int(local / 0.4) % 2 == 0 {
                let x = c.x + (shown < line.offsets.count ? line.offsets[shown] : line.totalWidth) + 8
                out = over(rect(CGRect(x: x, y: c.caps.minY, width: c.caps.height * 0.55, height: c.caps.height),
                                color: colorCI), out)
            }
            return out

        case .mask:
            // Words rise from behind a hard line at the baseline, then leave upwards.
            let exit = FX.easeIn(exitAmount(overlay, local: local, length: 0.35, keepsToEnd: keepsToEnd))
            let lineQ = FX.easeInOut(local / 0.35)
            let lineA = (1 - FX.clamp((local - 0.9) / 0.4)) * (1 - exit)
            var out: CIImage? = nil
            let lw = line.totalWidth * CGFloat(lineQ)
            let gap = max(6, L.capHeight * 0.08), th = max(3, L.capHeight * 0.025)
            let stagger = min(0.028, 0.6 / Double(max(1, c.total)))
            var words: CIImage? = nil
            for w in self.words(of: line, kern: L.kern) {
                let q = FX.clamp((local - 0.12 - Double(c.first + w.start) * stagger) / 0.65)
                guard q > 0, let img = run(c, w.text) else { continue }
                let dy = CGFloat(1 - FX.easeOutExpo(q)) * (L.capHeight + L.descender) * 1.15
                    - CGFloat(exit) * (L.ascender + L.descender)
                words = over(put(img, x: c.x + w.x0, baseline: c.baseline - dy, ascender: asc), words)
            }
            if let words {
                let clip = CGRect(x: 0, y: c.baseline - L.descender * 0.85, width: FX.width,
                                  height: L.ascender + L.descender * 0.85)
                out = words.cropped(to: clip)
            }
            if lineA > 0 && lw > 1 {
                let bar = rect(CGRect(x: FX.width / 2 - lw / 2, y: c.baseline - gap - th, width: lw, height: th), color: colorCI)
                out = over(FX.opacity(bar, 0.85 * lineA), out)
            }
            return out

        case .scramble:
            // Random letters run through each place and lock in, left to right.
            let exit = exitAmount(overlay, local: local, length: 0.35, keepsToEnd: keepsToEnd)
            let step = Int(local / 0.055)
            let total = max(1, c.total)
            let stagger = min(0.045, 0.9 / Double(total))
            var out: CIImage? = nil
            for (i, ch) in line.chars.enumerated() where !ch.trimmingCharacters(in: .whitespaces).isEmpty {
                let g = c.first + i
                guard local >= Double(g) * stagger * 0.45 else { continue }
                let leave = exit > 0 ? FX.clamp(exit * 2 - Double(total - 1 - g) / Double(total)) : 0
                guard leave < 1 else { continue }
                let settle = 0.3 + Double(g) * stagger + Self.hash(g, 7) * 0.12
                if local < settle || leave > 0 {
                    // A random letter, squeezed if it's wider than the one it stands in for.
                    let r = Self.glyphs[min(Self.glyphs.count - 1, Int(Self.hash(g, step, 1) * Double(Self.glyphs.count)))]
                    guard let img = glyph(c, r) else { continue }
                    let slot = line.charWidth(i, kern: L.kern)
                    let rw = Self.width(r, font: fontOf(c), kern: 0)
                    let sx = rw > slot * 1.05 ? slot * 1.05 / rw : 1
                    let cx = c.x + line.offsets[i] + slot / 2
                    var placed = put(img, x: cx - rw / 2, baseline: c.baseline, ascender: asc)
                    if sx < 1 {
                        placed = placed.transformed(by: CGAffineTransform(translationX: -cx, y: 0)
                            .concatenating(CGAffineTransform(scaleX: sx, y: 1))
                            .concatenating(CGAffineTransform(translationX: cx, y: 0)))
                    }
                    out = over(FX.opacity(placed, 0.85 * (1 - leave)), out)
                    continue
                }
                guard let letter = glyph(c, ch) else { continue }
                var placed = put(letter, x: c.x + line.offsets[i], baseline: c.baseline, ascender: asc)
                let flash = FX.clamp(1 - (local - settle) / 0.2)
                if flash > 0, let glow = image(ch, attributes: Self.attributes(font: fontOf(c), kern: 0, color: c.color),
                                               key: "F|\(L.fontName)|\(L.size)|\(Self.colorKey(c.color))|\(ch)",
                                               pad: 60, glow: (UIColor.white.withAlphaComponent(0.9), 34)) {
                    let halo = FX.opacity(put(glow, x: c.x + line.offsets[i], baseline: c.baseline, ascender: asc, pad: 60), flash)
                    placed = placed.composited(over: halo)
                }
                out = over(placed, out)
            }
            return out

        case .drop:
            // Letters fall in from above and bounce to rest; they fall away at the end.
            let exit = exitAmount(overlay, local: local, length: 0.45, keepsToEnd: keepsToEnd)
            let height = min(FX.height - c.baseline, FX.height * 0.45)
            let stagger = min(0.05, 0.9 / Double(max(1, c.total)))
            var out: CIImage? = nil
            for (i, ch) in line.chars.enumerated() where !ch.trimmingCharacters(in: .whitespaces).isEmpty {
                let g = c.first + i
                let q = FX.clamp((local - Double(g) * stagger) / 0.75)
                guard q > 0, let letter = glyph(c, ch) else { continue }
                let fall = CGFloat(1 - Self.easeOutBounce(q))
                let spin = CGFloat(Self.hash(g, 3) - 0.5) * 0.6
                let leaving = exit > 0 ? FX.clamp(exit * 1.6 - Self.hash(g, 5) * 0.6) : 0
                let cw = line.charWidth(i, kern: L.kern)
                let cx = c.x + line.offsets[i] + cw / 2
                let cy = c.baseline + L.capHeight / 2 + fall * height - CGFloat(FX.easeIn(leaving)) * (c.baseline + L.capHeight)
                var placed = put(letter, x: cx - cw / 2, baseline: cy - L.capHeight / 2, ascender: asc)
                placed = FX.turned(placed, by: -(spin * fall + spin * 2 * CGFloat(leaving)), around: CGPoint(x: cx, y: cy))
                out = over(FX.opacity(placed, FX.clamp(q * 5) * (1 - FX.clamp(leaving * 1.3 - 0.3))), out)
            }
            return out

        case .split:
            // The top and bottom halves slide in from opposite sides and lock together.
            guard let word = run(c, line.text) else { return nil }
            let delay = Double(c.k) * 0.12
            let q = FX.clamp((local - delay) / 0.75)
            let exit = FX.easeIn(exitAmount(overlay, local: local, length: 0.35, keepsToEnd: keepsToEnd))
            let travel = FX.width * 0.75
            let off = CGFloat(1 - FX.easeOutExpo(q)) * travel
            let prev = CGFloat(1 - FX.easeOutExpo(FX.clamp((local - delay - 1.0 / 30) / 0.75))) * travel
            let smear = abs(prev - off)
            let cut = c.baseline + L.capHeight * 0.5
            let flash = FX.clamp(1 - abs(local - delay - 0.42) / 0.16) * (1 - exit)
            let placed = put(word, x: c.x, baseline: c.baseline, ascender: asc)
            func half(_ y0: CGFloat, _ y1: CGFloat, _ dx: CGFloat, _ dir: CGFloat) -> CIImage? {
                let copies = smear > 6 ? 4 : 1
                var out: CIImage? = nil
                let alpha = min(1, copies > 1 ? 1.6 / Double(copies) : 1) * FX.clamp(q * 4) * (1 - exit * 0.6)
                for k in 0..<copies {
                    let shift = copies > 1 ? dir * smear * CGFloat(k) / CGFloat(copies - 1) : 0
                    out = over(FX.opacity(FX.translated(placed, x: dx + shift, y: 0), alpha), out)
                }
                return out?.cropped(to: CGRect(x: -FX.width, y: y0, width: FX.width * 3, height: y1 - y0))
            }
            var out = half(cut, c.baseline + L.ascender + 10, -off + CGFloat(exit) * FX.width * 0.8, -1)
            out = over(half(c.baseline - L.descender - 10, cut, off - CGFloat(exit) * FX.width * 0.8, 1), out)
            if flash > 0 {
                let t = max(3, L.capHeight * 0.016)
                out = over(FX.opacity(rect(CGRect(x: c.x - 24, y: cut - t / 2, width: line.totalWidth + 48, height: t),
                                           color: colorCI), flash), out)
            }
            return out

        case .echo:
            // Outlined copies stack out above and below the title and pulse on the beat.
            guard let word = run(c, line.text),
                  let outline = outlineRun(c, line.text, lineWidth: max(2, L.size * 0.016)) else { return nil }
            let q = FX.clamp(local / 0.28)
            let exit = FX.easeIn(exitAmount(overlay, local: local, length: 0.3, keepsToEnd: keepsToEnd))
            let spread = FX.easeOutBack(FX.clamp((local - 0.12) / 0.5))
            let pulse = c.beat > 0 && local > 0.6 ? exp(-Self.mod(local - 0.6, c.beat) / 0.12) : 0
            let step = L.capHeight * CGFloat((0.95 + 0.14 * pulse) * spread * (1 - exit))
            let scale = CGFloat(1.25 - 0.25 * FX.easeOut(q))
            var out: CIImage? = nil
            if step >= 2 {
                for j in 1...4 {
                    let a = (0.78 - Double(j) * 0.16) * FX.clamp(q * 2) * (1 - exit)
                    guard a > 0 else { continue }
                    if c.k == 0 {
                        out = over(FX.opacity(put(outline, x: c.x, baseline: c.baseline + CGFloat(j) * step, ascender: asc), a), out)
                    }
                    if c.last {
                        out = over(FX.opacity(put(outline, x: c.x, baseline: c.baseline - CGFloat(j) * step, ascender: asc), a), out)
                    }
                }
            }
            out = over(FX.opacity(put(word, x: c.x, baseline: c.baseline, ascender: asc), FX.clamp(q * 3) * (1 - exit)), out)
            return out.map { FX.scaled($0, by: scale, around: CGPoint(x: FX.width / 2, y: c.baseline + L.capHeight / 2)) }

        case .zoom:
            // Starts huge (past the edges of the screen) and pulls back into place.
            guard let word = run(c, line.text) else { return nil }
            let q = FX.clamp(local / 0.75)
            let exit = FX.easeIn(exitAmount(overlay, local: local, length: 0.3, keepsToEnd: keepsToEnd))
            func at(_ u: Double) -> Double { 4.2 - 3.2 * FX.easeOutExpo(FX.clamp(u / 0.75)) }
            let drift = 1 + 0.03 * FX.clamp((local - 0.75) / 3)
            let s = at(local) * drift * (1 + exit * 0.8)
            let prev = at(local - 1.0 / 30) * drift
            let alpha = FX.clamp(local / 0.12) * (1 - exit)
            let placed = put(word, x: c.x, baseline: c.baseline, ascender: asc)
            let copies = q < 1 && abs(prev - s) > 0.01 ? 5 : 1
            var out: CIImage? = nil
            for k in 0..<copies {
                let sc = copies > 1 ? s + (prev - s) * Double(k) / Double(copies - 1) : s
                let a = min(1, alpha * (copies > 1 ? 2 / Double(copies) : 1))
                out = over(FX.opacity(FX.scaled(placed, by: CGFloat(sc), around: mid), a), out)
            }
            return out?.cropped(to: FX.canvas)

        case .wordpop:
            // One word at a time on the beat, with a highlight box hopping to the newest word.
            let stepT = max(0.22, min(0.45, c.beat > 0 ? c.beat : 0.3))
            let exit = FX.easeIn(exitAmount(overlay, local: local, length: 0.25, keepsToEnd: keepsToEnd))
            let ws = words(of: line, kern: L.kern)
            let active = min(c.wTotal - 1, Int(local / stepT))
            let box = accent(Self.popYellow)
            let ink: UIColor = box.luma > 0.55 ? UIColor(white: 0.08, alpha: 1) : .white
            var out: CIImage? = nil
            for (j, w) in ws.enumerated() {
                let gi = c.wFirst + j
                let t0 = Double(gi) * stepT
                let q = FX.clamp((local - t0) / 0.24)
                guard q > 0 else { continue }
                let on = gi == active
                if on {
                    let qe = FX.easeOut((local - t0) / 0.14)
                    let fromX0 = j > 0 ? ws[j - 1].x0 : w.x0, fromX1 = j > 0 ? ws[j - 1].x1 : w.x0
                    let bx0 = Self.lerp(fromX0, w.x0, qe), bx1 = Self.lerp(fromX1, w.x1, qe)
                    let padX = L.size * 0.09, padY = L.capHeight * 0.2
                    let r = CGRect(x: c.x + bx0 - padX, y: c.baseline - padY, width: bx1 - bx0 + 2 * padX,
                                   height: L.capHeight + 2 * padY)
                    if let fill = roundedRect(r, radius: L.capHeight * 0.14, color: box.ci) {
                        let shade = FX.translated(FX.gaussian(FX.colorMatrix(fill, r: 0, g: 0, b: 0), sigma: 9), x: 0, y: -3)
                        out = over(FX.opacity(fill.composited(over: FX.opacity(shade, 0.4)), 1 - exit), out)
                    }
                }
                guard let img = run(c, w.text, color: on ? ink : c.color, shadow: !on && c.shadow) else { continue }
                let s = CGFloat(0.55 + 0.45 * FX.easeOutBack(q))
                let center = CGPoint(x: c.x + (w.x0 + w.x1) / 2, y: c.baseline + L.capHeight / 2)
                let placed = FX.scaled(put(img, x: c.x + w.x0, baseline: c.baseline, ascender: asc), by: s, around: center)
                out = over(FX.opacity(placed, FX.clamp(q * 4) * (1 - exit)), out)
            }
            return out

        case .glitch:
            // Torn into slices with a red / cyan split, settles, and twitches now and then.
            let exit = exitAmount(overlay, local: local, length: 0.3, keepsToEnd: keepsToEnd)
            guard exit < 1 else { return nil }
            var amt = 1 - FX.clamp((local - 0.15) / 0.55)
            let burst = Self.mod(local - 1.2, 1.3)
            if local > 1.2 && burst < 0.14 { amt = max(amt, 0.6 * (1 - burst / 0.14)) }
            amt = max(amt, exit)
            let step = Int(local / 0.045)
            if local < 0.04 || (amt > 0.5 && Self.hash(step, 11) < 0.25) { return nil }
            let split = CGFloat(amt) * L.size * 0.06
            var out: CIImage? = nil
            if split > 0.5,
               let red = run(c, line.text, color: UIColor(red: 1, green: 40 / 255, blue: 90 / 255, alpha: 1), shadow: false),
               let cyan = run(c, line.text, color: UIColor(red: 40 / 255, green: 230 / 255, blue: 1, alpha: 1), shadow: false) {
                out = over(FX.opacity(put(red, x: c.x - split, baseline: c.baseline, ascender: asc), 0.85), out)
                out = over(FX.opacity(put(cyan, x: c.x + split, baseline: c.baseline, ascender: asc), 0.85), out)
            }
            guard let word = run(c, line.text, shadow: c.shadow && amt < 0.3) else { return out }
            let placed = put(word, x: c.x, baseline: c.baseline, ascender: asc)
            let alpha = 1 - exit * 0.6
            if amt < 0.05 { return over(FX.opacity(placed, alpha), out) }
            let top = c.baseline + L.ascender, bandH = (L.ascender + L.descender) / 7
            for b in 0..<7 {
                let dx = CGFloat(Self.hash(step, b, 1) - 0.5) * CGFloat(amt) * L.size * 0.5
                    * (Self.hash(step, b, 2) < 0.5 ? 1 : 0.15)
                let band = CGRect(x: -FX.width, y: top - CGFloat(b + 1) * bandH - 0.5, width: FX.width * 3, height: bandH + 0.5)
                out = over(FX.opacity(FX.translated(placed, x: dx, y: 0).cropped(to: band), alpha), out)
            }
            return out

        case .neon:
            // A neon sign: dim tubes, then each letter flickers on; one buzzes now and then.
            let exit = exitAmount(overlay, local: local, length: 0.3, keepsToEnd: keepsToEnd)
            guard exit < 1 else { return nil }
            let rgb = accent(Self.neonPink)
            let glow = rgb.ui
            let core = UIColor(red: rgb.r + (1 - rgb.r) * 0.75, green: rgb.g + (1 - rgb.g) * 0.75,
                               blue: rgb.b + (1 - rgb.b) * 0.75, alpha: 1)
            let frameNo = Int(local / 0.04)
            let big = min(70, L.size * 0.3), small = min(26, L.size * 0.09)
            let glowPad = ceil(big * 1.3 + 12)
            var out: CIImage? = nil
            for (i, ch) in line.chars.enumerated() where !ch.trimmingCharacters(in: .whitespaces).isEmpty {
                let g = c.first + i
                let strike = 0.1 + Self.hash(g, 21) * 0.8
                var lit = local >= strike
                if lit && local - strike < 0.22 { lit = Self.hash(g, frameNo, 4) > 0.45 }
                let buzz = 1.9 + Self.hash(g, 9) * 3
                if Self.hash(g, 8) < 0.3 && local > buzz && local < buzz + 0.12 { lit = frameNo % 2 == 1 }
                if exit > 0 && Self.hash(g, frameNo, 6) < exit * 1.3 { lit = false }
                let x = c.x + line.offsets[i]
                if let tube = glyph(c, ch, color: glow, shadow: false) {
                    out = over(FX.opacity(put(tube, x: x, baseline: c.baseline, ascender: asc),
                                          0.2 * FX.clamp(local / 0.2) * (1 - exit)), out)
                }
                guard lit else { continue }
                let key = "NE|\(L.fontName)|\(L.size)|\(rgb.key)|\(ch)"
                let font = fontOf(c)
                let string = NSAttributedString(string: ch, attributes: [.font: font])
                let size = string.size()
                let litImage = drawn(key, size: CGSize(width: ceil(size.width + glowPad * 2),
                                                       height: ceil(size.height + glowPad * 2))) { cg in
                    cg.setShadow(offset: .zero, blur: big, color: glow.cgColor)
                    NSAttributedString(string: ch, attributes: [.font: font, .foregroundColor: glow])
                        .draw(at: CGPoint(x: glowPad, y: glowPad))
                    cg.setShadow(offset: .zero, blur: small, color: glow.cgColor)
                    NSAttributedString(string: ch, attributes: [.font: font, .foregroundColor: core])
                        .draw(at: CGPoint(x: glowPad, y: glowPad))
                }
                if let litImage {
                    out = over(put(litImage, x: x, baseline: c.baseline, ascender: asc, pad: glowPad), out)
                }
            }
            return out

        case .outline:
            // Outlines draw on letter by letter, then the colour fills them from the bottom.
            let exit = FX.easeIn(exitAmount(overlay, local: local, length: 0.35, keepsToEnd: keepsToEnd))
            let stagger = min(0.04, 0.8 / Double(max(1, c.total)))
            let fill = FX.easeInOut((local - (0.55 + Double(c.total) * stagger)) / 0.6)
            let lineWidth = max(3, L.size * 0.024)
            var out: CIImage? = nil
            for (i, ch) in line.chars.enumerated() where !ch.trimmingCharacters(in: .whitespaces).isEmpty {
                let q = FX.clamp((local - Double(c.first + i) * stagger) / 0.9)
                guard q > 0, let stroke = outlineRun(c, ch, lineWidth: lineWidth, shadow: (0.35, 8)) else { continue }
                var placed = put(stroke, x: c.x + line.offsets[i], baseline: c.baseline, ascender: asc)
                let e = FX.easeInOut(q)
                if e < 1 {
                    // The stroke appears along a soft diagonal sweep across the letter.
                    let box = placed.extent
                    let reach = (box.width + box.height) * CGFloat(e) * 1.1
                    if let sweep = CIFilter(name: "CILinearGradient", parameters: [
                        "inputPoint0": CIVector(x: box.minX + reach - 40, y: box.minY + reach - 40),
                        "inputPoint1": CIVector(x: box.minX + reach + 20, y: box.minY + reach + 20),
                        "inputColor0": CIColor(red: 1, green: 1, blue: 1, alpha: 1),
                        "inputColor1": CIColor(red: 0, green: 0, blue: 0, alpha: 0),
                    ])?.outputImage?.cropped(to: box) {
                        placed = placed.applyingFilter("CIBlendWithAlphaMask", parameters: [
                            "inputBackgroundImage": CIImage.empty(),
                            "inputMaskImage": sweep,
                        ])
                    }
                }
                out = over(FX.opacity(placed, 1 - exit), out)
            }
            if fill > 0, let word = run(c, line.text) {
                let h = (L.ascender + L.descender) * CGFloat(fill)
                let filled = put(word, x: c.x, baseline: c.baseline, ascender: asc)
                    .cropped(to: CGRect(x: -FX.width, y: c.baseline - L.descender, width: FX.width * 3, height: h))
                out = over(FX.opacity(filled, 1 - exit), out)
            }
            return out

        case .flap, .stamp:
            return nil   // drawn as a whole (board tiles, stamp box)
        }
    }

    // MARK: Departure board

    /// Each letter on its own split-flap tile, flipping through letters until it lands, left to right.
    private func drawBoard(_ overlay: TextOverlay, look: TitleLook, local: Double, keepsToEnd: Bool) -> CIImage? {
        let spec = self.spec(for: look, motion: .flap)
        let text = overlay.text.trimmingCharacters(in: .whitespaces)
        let words = text.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        let tileW: CGFloat = 0.66, gapW: CGFloat = 0.07
        func fitFor(_ lines: [String]) -> CGFloat {
            let longest = CGFloat(lines.map { $0.count }.max() ?? 1)
            return (spec.maxWidth / (longest * (tileW + gapW) - gapW)).rounded(.down)
        }
        var lines = [text]
        var size = min(spec.maxSize, fitFor(lines))
        if size < 110 && words.count > 1 {
            var best: (lines: [String], size: CGFloat)? = nil
            for k in 1..<words.count {
                let two = [words[..<k].joined(separator: " "), words[k...].joined(separator: " ")]
                let s2 = min(spec.maxSize, fitFor(two))
                if best == nil || s2 > best!.size { best = (two, s2) }
            }
            if let best, best.size > size * 1.2 {
                lines = best.lines
                size = best.size
            }
        }
        size = max(24, size)
        let tw = (size * tileW).rounded(), gap = size * gapW, th = (size * 1.08).rounded()
        let font = Self.font(spec.fontName, size)
        let n = lines.count, lineGap = th * 0.16
        let blockH = CGFloat(n) * th + CGFloat(n - 1) * lineGap
        // Canvas coordinates, y up: the top of the block.
        let top = frame == .journal ? FX.height * 0.9 : FX.height * spec.centerY + blockH / 2
        let ink = accent(Self.boardYellow).ui
        let exit = FX.easeIn(exitAmount(overlay, local: local, length: 0.3, keepsToEnd: keepsToEnd))
        struct Tile { var ch: String; var x: CGFloat; var y: CGFloat; var g: Int }
        var tiles: [Tile] = []
        var g = 0
        var box: CGRect? = nil
        for (k, line) in lines.enumerated() {
            let chars = line.map { String($0) }
            let width = CGFloat(chars.count) * (tw + gap) - gap
            let x0 = (FX.width - width) / 2
            let y = top - CGFloat(k) * (th + lineGap) - th
            for (i, ch) in chars.enumerated() {
                tiles.append(Tile(ch: ch, x: x0 + CGFloat(i) * (tw + gap), y: y, g: g))
                g += 1
            }
            let r = CGRect(x: x0, y: y, width: width, height: th)
            box = box.map { $0.union(r) } ?? r
        }
        titleRect = box
        titleFontSize = size
        let fd = 0.07
        let tileColor = UIColor(red: 24 / 255, green: 24 / 255, blue: 28 / 255, alpha: 1)
        let pad = Self.pad
        // The tile under its letters, with a soft shadow.
        guard let back = drawn("BB|\(tw)|\(th)", size: CGSize(width: tw + pad * 2, height: th + pad * 2), draw: { cg in
            cg.setShadow(offset: CGSize(width: 0, height: 3), blur: 18, color: UIColor.black.withAlphaComponent(0.4).cgColor)
            tileColor.setFill()
            UIBezierPath(roundedRect: CGRect(x: pad, y: pad, width: tw, height: th), cornerRadius: tw * 0.1).fill()
        }) else { return nil }
        let capHeight = font.capHeight
        // A tile with its letter, without the shadow (extent 0,0,tw,th).
        func face(_ ch: String) -> CIImage? {
            drawn("BF|\(spec.fontName)|\(size)|\(Self.colorKey(ink))|\(ch)", size: CGSize(width: tw, height: th)) { cg in
                tileColor.setFill()
                UIBezierPath(roundedRect: CGRect(x: 0, y: 0, width: tw, height: th), cornerRadius: tw * 0.1).fill()
                UIColor.white.withAlphaComponent(0.05).setFill()
                cg.fill(CGRect(x: 0, y: 0, width: tw, height: th / 2))
                guard !ch.trimmingCharacters(in: .whitespaces).isEmpty else { return }
                let string = NSAttributedString(string: ch, attributes: [.font: font, .foregroundColor: ink])
                let w = string.size().width
                string.draw(at: CGPoint(x: (tw - w) / 2, y: th / 2 + capHeight / 2 - font.ascender))
            }
        }
        /// The upper or lower half of a tile, squashed toward the hinge by `sy`.
        func half(_ ch: String, _ t: Tile, upper: Bool, _ sy: CGFloat) -> CIImage? {
            guard let f = face(ch) else { return nil }
            let r = upper ? CGRect(x: 0, y: th / 2, width: tw, height: th / 2) : CGRect(x: 0, y: 0, width: tw, height: th / 2)
            var piece = f.cropped(to: r)
            if sy < 0.999 {
                piece = piece.transformed(by: CGAffineTransform(translationX: 0, y: -th / 2)
                    .concatenating(CGAffineTransform(scaleX: 1, y: max(0.001, sy)))
                    .concatenating(CGAffineTransform(translationX: 0, y: th / 2)))
            }
            return FX.translated(piece, x: t.x, y: t.y)
        }
        var out: CIImage? = nil
        let count = max(1, tiles.count)
        for t in tiles {
            let appear = FX.clamp((local - Double(t.g) * min(0.03, 0.5 / Double(count))) / 0.2)
            guard appear > 0 else { continue }
            let blank = t.ch.trimmingCharacters(in: .whitespaces).isEmpty
            let land = 0.3 + Double(t.g) * min(0.07, 1.2 / Double(count)) + Self.hash(t.g, 31) * 0.12
            let flips = blank ? 0 : 5 + Int(Self.hash(t.g, 32) * 6)
            let start = land - Double(flips) * fd
            func seq(_ j: Int) -> String {
                j >= flips ? t.ch : Self.glyphs[min(25, Int(Self.hash(t.g, j, 33) * 26))]
            }
            var tile: CIImage? = FX.translated(back, x: t.x - pad, y: t.y - pad)
            if flips == 0 || local >= land {
                tile = over(half(t.ch, t, upper: true, 1), tile)
                tile = over(half(t.ch, t, upper: false, 1), tile)
            } else if local < start {
                tile = over(half(" ", t, upper: true, 1), tile)
                tile = over(half(" ", t, upper: false, 1), tile)
            } else {
                let f = Int((local - start) / fd)
                let p = CGFloat((local - start) / fd - Double(f))
                let cur = seq(f), next = seq(f + 1)
                tile = over(half(next, t, upper: true, 1), tile)
                tile = over(half(cur, t, upper: false, 1), tile)
                if p < 0.5 {
                    tile = over(half(cur, t, upper: true, 1 - 2 * p), tile)
                } else {
                    tile = over(half(next, t, upper: false, 2 * p - 1), tile)
                }
            }
            let hinge = max(2, th * 0.024)
            tile = over(rect(CGRect(x: t.x, y: t.y + th / 2 - hinge / 2, width: tw, height: hinge),
                             color: CIColor(red: 0, green: 0, blue: 0, alpha: 0.6)), tile)
            if let tile { out = over(FX.opacity(tile, 0.96 * appear * (1 - exit)), out) }
        }
        return out
    }

    // MARK: Passport stamp

    /// The name in a double-ruled box, slammed down at an angle in worn ink.
    private func drawStamp(_ overlay: TextOverlay, look: TitleLook, local: Double, keepsToEnd: Bool) -> CIImage? {
        let L = titleLayout(overlay.text, look: look, motion: .stamp)
        let lines = L.lines
        let n = lines.count
        let lineH = L.capHeight * 1.35
        let contentW = lines.map { $0.totalWidth - L.kern }.max() ?? 0
        let contentH = L.capHeight + CGFloat(n - 1) * lineH
        let padX = L.size * 0.42, padY = L.capHeight * 0.62
        let bw = contentW + 2 * padX, bh = contentH + 2 * padY
        // Canvas y (up) of the stamp's middle.
        let centerY = frame == .journal ? FX.height * 0.9 - bh / 2 : FX.height * L.centerFrac
        titleRect = CGRect(x: (FX.width - bw) / 2, y: centerY - bh / 2, width: bw, height: bh)
        titleFontSize = L.size
        let ink = accent(Self.stampRed)
        let pad = ceil(L.size * 0.2)
        let cw = ceil(bw + 2 * pad), chh = ceil(bh + 2 * pad)
        let font = Self.font(L.fontName, L.size)
        let key = "ST|\(overlay.text)|\(L.size)|\(ink.key)|\(styleKey)"
        guard let layer = drawn(key, size: CGSize(width: cw, height: chh), draw: { cg in
            ink.ui.setStroke()
            let outer = UIBezierPath(roundedRect: CGRect(x: pad, y: pad, width: bw, height: bh), cornerRadius: L.size * 0.12)
            outer.lineWidth = L.size * 0.06
            outer.stroke()
            let inset = L.size * 0.15
            let inner = UIBezierPath(roundedRect: CGRect(x: pad + inset, y: pad + inset, width: bw - 2 * inset,
                                                         height: bh - 2 * inset), cornerRadius: L.size * 0.07)
            inner.lineWidth = L.size * 0.022
            inner.stroke()
            for (k, l) in lines.enumerated() {
                let string = NSAttributedString(string: l.text, attributes: [.font: font, .kern: L.kern,
                                                                             .foregroundColor: ink.ui])
                let baseline = pad + padY + L.capHeight + CGFloat(k) * lineH
                string.draw(at: CGPoint(x: pad + (bw - (l.totalWidth - L.kern)) / 2, y: baseline - font.ascender))
            }
            // Worn ink: small gaps where the stamp didn't take.
            cg.setBlendMode(.destinationOut)
            for i in 0..<160 {
                let alpha = 0.3 + Self.hash(i, 42) * 0.7
                cg.setFillColor(UIColor(white: 0, alpha: alpha).cgColor)
                let r = 1 + CGFloat(Self.hash(i, 41)) * L.size * 0.03
                let x = CGFloat(Self.hash(i, 43)) * cw, y = CGFloat(Self.hash(i, 44)) * chh
                cg.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
            }
            cg.setBlendMode(.normal)
        }) else { return nil }
        let hit = 0.2
        let q = FX.clamp(local / hit)
        let after = local - hit
        let exit = FX.easeIn(exitAmount(overlay, local: local, length: 0.3, keepsToEnd: keepsToEnd))
        let scale = q < 1 ? 1.9 - 0.9 * FX.easeIn(q) : 1 - 0.035 * exp(-after / 0.06)
        let angle = 0.12 + 0.2 * (1 - q)
        let shake = q >= 1 ? exp(-after / 0.08) * sin(after * 95) * Double(L.size) * 0.04 : 0
        let center = CGPoint(x: FX.width / 2 + CGFloat(shake), y: centerY)
        let placed = FX.translated(layer, x: center.x - cw / 2, y: center.y - chh / 2)
        let shade = FX.translated(FX.gaussian(FX.colorMatrix(placed, r: 0, g: 0, b: 0), sigma: 5), x: 0, y: -2)
        let stamp = placed.composited(over: FX.opacity(shade, 0.3))
        let turned = FX.turned(stamp, by: CGFloat(angle), scale: CGFloat(scale), around: center)
        return FX.opacity(turned, FX.clamp(q * 3) * 0.94 * (1 - exit))
    }

    // MARK: Good Vibes statement

    /// A small italic line over a big bold one ("no signal, / GOOD VIBES"); the big letters
    /// rise one by one. Stays for the whole reel, behind the subject.
    private func drawStatement(_ overlay: TextOverlay, local: Double, keepsToEnd: Bool) -> CIImage? {
        let parts = overlay.text.components(separatedBy: "\n")
        let big = parts.last ?? overlay.text
        let small = parts.count > 1 ? parts[0] : ""
        let L = titleLayout(big, look: .statement)
        let lines = L.lines
        let n = lines.count, lineH = L.capHeight * 1.22
        let centerY = FX.height * L.centerFrac
        let exit = FX.easeIn(exitAmount(overlay, local: local, length: 0.4, keepsToEnd: keepsToEnd))
        let font = Self.font(L.fontName, L.size)
        var out: CIImage? = nil
        var box: CGRect? = nil
        var first = 0
        for (k, line) in lines.enumerated() {
            let x = (FX.width - line.totalWidth) / 2
            let baseline = centerY - (L.ascender - L.descender) / 2 - (CGFloat(k) - CGFloat(n - 1) / 2) * lineH
            let caps = CGRect(x: x, y: baseline, width: line.totalWidth, height: L.capHeight)
            box = box.map { $0.union(caps) } ?? caps
            for (i, ch) in line.chars.enumerated() where !ch.trimmingCharacters(in: .whitespaces).isEmpty {
                let q = FX.easeOutExpo((local - 0.25 - Double(first + i) * 0.06) / 0.7)
                guard q > 0, let letter = image(ch, attributes: Self.attributes(font: font, kern: 0, color: titleColor),
                                                key: "V|\(L.fontName)|\(L.size)|\(styleKey)|\(ch)") else { continue }
                let rise = CGFloat(1 - q) * -L.capHeight * 0.6
                let placed = put(letter, x: x + line.offsets[i], baseline: baseline + rise, ascender: L.ascender)
                out = over(FX.opacity(placed, FX.clamp(q * 1.6) * (1 - exit)), out)
            }
            first += line.chars.count
        }
        titleRect = box
        titleFontSize = L.size
        if !small.isEmpty, let box {
            let start = max(44, min(84, L.size * 0.36)).rounded()
            let size = fitSize("PlayfairDisplay-Italic", start, small, kernPerSize: 0.5 / start, maxWidth: FX.width - 140)
            let smallFont = Self.font("PlayfairDisplay-Italic", size, fallback: .regular)
            if let line = image(small, attributes: Self.attributes(font: smallFont, kern: 0.5), key: "VS|\(size)|\(small)") {
                let q = FX.easeOut(local / 0.6)
                let width = line.extent.width - Self.pad * 2
                let base = box.maxY + size * 0.35 + CGFloat(1 - q) * -30
                let placed = put(line, x: (FX.width - width) / 2, baseline: base, ascender: smallFont.ascender)
                out = over(FX.opacity(placed, q * (1 - exit)), out)
            }
        }
        return out
    }

    // MARK: Captions

    /// "POV: ..." in a white rounded box with black text, the classic Reels caption.
    private func drawPOV(_ overlay: TextOverlay, local: Double) -> CIImage? {
        let key = "P|\(overlay.text)"
        let box: CIImage
        if let cached = cache[key] {
            box = cached
        } else {
            let font = UIFont.systemFont(ofSize: 58, weight: .semibold)
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .center
            paragraph.lineSpacing = 4
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.black,
                                                        .paragraphStyle: paragraph]
            let string = NSAttributedString(string: overlay.text, attributes: attrs)
            let maxWidth = FX.width - 220
            let bounds = string.boundingRect(with: CGSize(width: maxWidth, height: 1000),
                                             options: [.usesLineFragmentOrigin], context: nil).integral
            let padX: CGFloat = 34, padY: CGFloat = 22
            let size = CGSize(width: bounds.width + padX * 2, height: bounds.height + padY * 2)
            guard let drawnBox = drawn(key, size: size, draw: { _ in
                UIColor.white.setFill()
                UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 22).fill()
                string.draw(with: CGRect(x: padX, y: padY, width: bounds.width, height: bounds.height),
                            options: [.usesLineFragmentOrigin], context: nil)
            }) else { return nil }
            box = drawnBox
        }
        let q = FX.easeOutBack(local / 0.3)
        let exit = FX.easeIn(FX.clamp((local - (overlay.duration - 0.15)) / 0.15))
        let x = (FX.width - box.extent.width) / 2
        let y = FX.height * 0.7
        let placed = FX.translated(box, x: x, y: y)
        let scaled = FX.scaled(placed, by: CGFloat(0.85 + 0.15 * q),
                               around: CGPoint(x: FX.width / 2, y: y + box.extent.height / 2))
        return FX.opacity(scaled, FX.clamp(local / 0.12) * (1 - exit))
    }

    /// Top 5: a huge number and the place, sliding in from the left ("3|KYOTO").
    private func drawCountdown(_ overlay: TextOverlay, local: Double) -> CIImage? {
        let parts = overlay.text.components(separatedBy: "|")
        let number = parts.first ?? ""
        let place = parts.count > 1 ? parts[1] : ""
        let q = FX.easeOutExpo(local / 0.5)
        let exit = FX.easeIn(FX.clamp((local - (overlay.duration - 0.2)) / 0.2))
        let slide = CGFloat(1 - q) * -160 + CGFloat(exit) * -80
        var out: CIImage? = nil
        let numberFont = Self.font("Anton-Regular", 340)
        if let digits = image(number, attributes: Self.attributes(font: numberFont, kern: 0), key: "N|\(number)") {
            out = FX.translated(digits, x: 84 - Self.pad + slide, y: FX.height * 0.12 - Self.pad)
        }
        if !place.isEmpty {
            let size = fitSize("BebasNeue-Regular", 78, place, kernPerSize: 5 / 78, maxWidth: FX.width - 184)
            let font = Self.font("BebasNeue-Regular", size)
            if let label = image(place, attributes: Self.attributes(font: font, kern: 5 * size / 78), key: "O|\(size)|\(place)") {
                let placed = FX.translated(label, x: 92 - Self.pad + slide * 0.6, y: FX.height * 0.12 - Self.pad - 70)
                out = over(placed, out)
            }
        }
        return out.map { FX.opacity($0, FX.clamp(q * 2) * (1 - exit)) }
    }

    /// Journal: the date written under the photo window.
    private func drawJournalNote(_ overlay: TextOverlay, local: Double) -> CIImage? {
        let size = fitSize("GreatVibes-Regular", 74, overlay.text, kernPerSize: 0, maxWidth: FX.width - 160)
        guard let note = noteImage(overlay.text, size: size) else { return nil }
        let q = FX.easeOut(local / 0.5)
        let exit = FX.easeIn(FX.clamp((local - (overlay.duration - 0.2)) / 0.2))
        let window = FrameGeometry.journalWindow
        let x = (FX.width - note.extent.width) / 2
        let y = window.minY - note.extent.height - 6
        return FX.opacity(FX.translated(note, x: x, y: y), q * (1 - exit))
    }

    /// Camcorder on-screen text: white VT323 with a hard dark shadow.
    func hudImage(_ text: String, size: CGFloat) -> CIImage? {
        let key = "H|\(size)|\(text)"
        if let cached = cache[key] { return cached }
        let font = Self.font("VT323-Regular", size, fallback: .bold)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .kern: 2, .foregroundColor: UIColor.white]
        let string = NSAttributedString(string: text, attributes: attrs)
        let pad = Self.pad
        let canvas = CGSize(width: ceil(string.size().width + pad * 2), height: ceil(string.size().height + pad * 2))
        return drawn(key, size: canvas) { cg in
            cg.setShadow(offset: CGSize(width: 3, height: 3), blur: 0, color: UIColor.black.withAlphaComponent(0.7).cgColor)
            string.draw(at: CGPoint(x: pad, y: pad))
        }
    }

    /// A handwritten note in dark ink (for prints and the journal page).
    func noteImage(_ text: String, size: CGFloat) -> CIImage? {
        let font = Self.font("GreatVibes-Regular", size, fallback: .regular)
        return image(text, attributes: Self.attributes(font: font, kern: 0, color: Self.ink),
                     key: "I|\(size)|\(text)", shadow: false)
    }

    // MARK: Text Portal

    /// The portal word (one or two lines), placed in canvas coordinates.
    private func portalWord(_ overlay: TextOverlay) -> CIImage? {
        let L = titleLayout(overlay.text, look: .portal)
        let lines = L.lines
        let n = lines.count, lineH = L.capHeight * 1.18
        let font = Self.font(L.fontName, L.size)
        var out: CIImage? = nil
        for (k, line) in lines.enumerated() {
            guard let img = image(line.text, attributes: Self.attributes(font: font, kern: L.kern),
                                  key: "PW|\(L.fontName)|\(L.size)|\(line.text)", shadow: false) else { continue }
            // The capitals centred on the screen.
            let baseline = FX.height / 2 - L.capHeight / 2 - (CGFloat(k) - CGFloat(n - 1) / 2) * lineH
            out = over(put(img, x: (FX.width - line.totalWidth) / 2, baseline: baseline, ascender: L.ascender), out)
        }
        return out
    }

    /// The portal word as a white-on-black mask in canvas coordinates at `local` seconds,
    /// or nil once the camera has flown through. The letters pop in, hold while the shot plays
    /// inside them, then the camera flies into the thickest stroke.
    func portalMask(_ overlay: TextOverlay, local: Double) -> CIImage? {
        guard let placed = portalWord(overlay) else { return nil }
        let target = portalTarget(word: placed, key: "\(overlay.text)|\(styleKey)") ?? FX.center
        let duration = overlay.duration
        let flyStart = max(0.7, duration - 0.75)
        let pop = FX.easeOut(local / 0.3)
        let fly = FX.clamp((local - flyStart) / max(0.3, duration - flyStart))
        let flyEase = fly <= 0 ? 0 : pow(2, 10 * fly - 10)          // ease-in expo
        if fly >= 1 { return nil }
        let zoom = CGFloat(1.12 - 0.12 * pop) * CGFloat(1 + 70 * flyEase)
        // Zoom about the stroke point while drifting it to the centre of the screen.
        let m = CGFloat(FX.easeInOut(fly * 3))
        let anchor = CGPoint(x: target.x + (FX.center.x - target.x) * m, y: target.y + (FX.center.y - target.y) * m)
        let transform = CGAffineTransform(translationX: -target.x, y: -target.y)
            .concatenating(CGAffineTransform(scaleX: zoom, y: zoom))
            .concatenating(CGAffineTransform(translationX: anchor.x, y: anchor.y))
        let mask = FX.opacity(placed.transformed(by: transform), pop)
        return mask.composited(over: CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: FX.canvas))
            .cropped(to: FX.canvas)
    }

    private var portalTargets: [String: CGPoint] = [:]

    /// The point deepest inside the letters' strokes (canvas coordinates), found with a two-pass
    /// distance transform on a small copy, preferring points near the middle.
    private func portalTarget(word: CIImage, key: String) -> CGPoint? {
        if let cached = portalTargets[key] { return cached }
        let scale: CGFloat = 0.125
        let e = word.extent
        guard !e.isInfinite, e.width > 1, e.height > 1 else { return nil }
        let w = max(4, Int(e.width * scale)), h = max(4, Int(e.height * scale))
        let small = word.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY)
            .concatenating(CGAffineTransform(scaleX: scale, y: scale)))
        let context = CIContext(options: [.cacheIntermediates: false])
        guard let px = SkyMask.rgba(of: small, canvas: CGRect(x: 0, y: 0, width: CGFloat(w), height: CGFloat(h)),
                                    width: w, height: h, context: context) else { return nil }
        var d = [Float](repeating: 0, count: w * h)
        for i in 0..<(w * h) { d[i] = px[i * 4 + 3] > 128 ? 1e6 : 0 }
        for y in 0..<h {
            for x in 0..<w where d[y * w + x] > 0 {
                var v = d[y * w + x]
                if x > 0 { v = min(v, d[y * w + x - 1] + 1) }
                if y > 0 { v = min(v, d[(y - 1) * w + x] + 1) }
                if x > 0 && y > 0 { v = min(v, d[(y - 1) * w + x - 1] + 1.41) }
                if x < w - 1 && y > 0 { v = min(v, d[(y - 1) * w + x + 1] + 1.41) }
                d[y * w + x] = v
            }
        }
        for y in stride(from: h - 1, through: 0, by: -1) {
            for x in stride(from: w - 1, through: 0, by: -1) where d[y * w + x] > 0 {
                var v = d[y * w + x]
                if x < w - 1 { v = min(v, d[y * w + x + 1] + 1) }
                if y < h - 1 { v = min(v, d[(y + 1) * w + x] + 1) }
                if x < w - 1 && y < h - 1 { v = min(v, d[(y + 1) * w + x + 1] + 1.41) }
                if x > 0 && y < h - 1 { v = min(v, d[(y + 1) * w + x - 1] + 1.41) }
                d[y * w + x] = v
            }
        }
        var best: (score: Float, x: Int, y: Int)? = nil
        for y in 0..<h {
            for x in 0..<w where d[y * w + x] > 0 && d[y * w + x] < 1e5 {
                let off = hypot(Float(x - w / 2), Float(y - h / 2))
                let score = d[y * w + x] - 0.08 * off
                if best == nil || score > best!.score { best = (score, x, y) }
            }
        }
        guard let b = best else { return nil }
        // Bitmap rows run top-down; the image's y runs bottom-up.
        let point = CGPoint(x: (CGFloat(b.x) + 0.5) / scale + e.minX, y: (CGFloat(h - 1 - b.y) + 0.5) / scale + e.minY)
        portalTargets[key] = point
        return point
    }

    // MARK: Skyline rise

    /// The Chandrashila move: the word comes up from behind the ridge, fast then settling
    /// (exponential ease) with a vertical motion blur while it moves. The renderer clips it to
    /// the sky, so the land and the people in front hide the bottom of the letters.
    private func drawSkylineRise(_ overlay: TextOverlay, layout: TitleLayout, finalBase: CGFloat, local: Double,
                                 keepsToEnd: Bool) -> CIImage? {
        let font = Self.font(layout.fontName, layout.size)
        guard let word = image(overlay.text, attributes: Self.attributes(font: font, kern: layout.kern, color: titleColor),
                               key: "SK|\(layout.fontName)|\(layout.size)|\(styleKey)|\(overlay.text)",
                               shadow: layout.shadow) else { return nil }
        let riseLength = 1.3
        let x = FX.clamp(local / riseLength)
        let q = FX.easeOutExpo(x)
        let travel = 1.2 * layout.capHeight
        let base = finalBase - travel * CGFloat(1 - q)
        let left = (FX.width - layout.totalWidth) / 2
        titleRect = CGRect(x: left, y: finalBase, width: layout.totalWidth, height: layout.capHeight)
        let exit = FX.easeIn(exitAmount(overlay, local: local, length: 0.4, keepsToEnd: keepsToEnd))
        var placed = put(word, x: left, baseline: base, ascender: layout.ascender)
        // Speed of the ease (px per frame) sets the blur.
        let speed = x < 1 ? Double(travel) * 10 * log(2) * pow(2, -10 * x) / riseLength / 30 : 0
        placed = FX.motionBlur(placed, radius: min(45, speed * 0.5), angle: Double.pi / 2)
        placed = FX.gaussian(placed, sigma: 10 * exit)
        return FX.opacity(placed, FX.clamp(q * 2.5) * (1 - exit))
    }

    /// The altitude/place tag over the right end of a skyline title; it rises from behind the
    /// land a moment after the title.
    private func drawSkylineTag(_ overlay: TextOverlay, title: CGRect, local: Double, keepsToEnd: Bool) -> CIImage? {
        let size = (max(36, min(140, titleFontSize * 0.3)) / 2).rounded() * 2
        let font = Self.font("BebasNeue-Regular", size)
        let attrs = Self.attributes(font: font, kern: size * 0.06)
        guard let image = image(overlay.text, attributes: attrs, key: "K|\(size)|\(overlay.text)") else { return nil }
        let textWidth = NSAttributedString(string: overlay.text, attributes: attrs).size().width
        let q = FX.easeOutExpo(local / 1.0)
        let exit = FX.easeIn(exitAmount(overlay, local: local, length: 0.4, keepsToEnd: keepsToEnd))
        let finalBase = title.maxY + title.height * 0.12
        let base = finalBase - title.height * 0.5 * CGFloat(1 - q)
        let x = title.maxX - textWidth + size * 0.05
        return FX.opacity(put(image, x: x, baseline: base, ascender: font.ascender), FX.clamp(q * 2.5) * (1 - exit))
    }

    private func drawSubtitle(_ overlay: TextOverlay, local: Double, keepsToEnd: Bool) -> CIImage? {
        // Scales with the title (about a quarter of its letter height), within readable limits.
        var size = (max(40, min(64, (titleRect?.height ?? 160) * 0.26)) / 2).rounded() * 2
        // In the title's family: tape text on the camcorder, an italic serif under handwriting.
        var fontName = "AvenirNext-DemiBold"
        var kern = size * 0.28
        if fontOverride == .vcr || (fontOverride == nil && frame == .camcorder) {
            fontName = "VT323-Regular"; size = (size * 1.35).rounded(); kern = size * 0.08
        } else if [.script, .didot, .playfair].contains(fontOverride)
                    || (fontOverride == nil && (frame == .journal || frame == .prints)) {
            fontName = "PlayfairDisplay-Italic"; size = (size * 1.15).rounded(); kern = size * 0.04
        }
        // A long line shrinks to fit the width.
        let kps = kern / size
        size = fitSize(fontName, size, overlay.text, kernPerSize: kps, maxWidth: FX.width - 120)
        kern = size * kps
        let onPaper = frame == .journal && colorOverride == nil
        let font = Self.font(fontName, size, fallback: .semibold)
        guard let image = image(overlay.text, attributes: Self.attributes(font: font, kern: kern, alpha: 0.95,
                                                                          color: onPaper ? Self.ink : titleColor),
                                key: "S|\(fontName)|\(styleKey)|\(onPaper)|\(size)|\(overlay.text)",
                                shadow: !onPaper) else { return nil }
        let q = FX.easeOut(local / 0.5)
        let exit = FX.easeIn(exitAmount(overlay, local: local, length: 0.3, keepsToEnd: keepsToEnd))
        let x = (FX.width - image.extent.width) / 2
        var below = (titleRect?.minY ?? FX.height * 0.5) - image.extent.height + Self.pad - 34
        // Journal: under the photo there's room, above it there isn't.
        if frame == .journal { below = FX.height * 0.07 - Self.pad }
        let y = below + CGFloat(1 - q) * -24 + CGFloat(exit) * 40
        return FX.opacity(FX.translated(image, x: x, y: y), q * (1 - exit))
    }

    /// Small vertical text standing at the right end of a Cinematic title.
    private func drawTag(_ overlay: TextOverlay, local: Double, keepsToEnd: Bool) -> CIImage? {
        guard let title = titleRect else { return nil }
        if skylineBaseline != nil {
            return drawSkylineTag(overlay, title: title, local: local, keepsToEnd: keepsToEnd)
        }
        // As long as the title's letters are tall, read bottom-to-top.
        let reference = NSAttributedString(string: overlay.text,
                                           attributes: Self.attributes(font: Self.font("BebasNeue-Regular", 100), kern: 2))
            .size().width
        let size = (max(34, min(120, 100 * title.height / max(reference, 1))) / 2).rounded() * 2
        let font = Self.font("BebasNeue-Regular", size)
        guard let image = image(overlay.text, attributes: Self.attributes(font: font, kern: 2),
                                key: "T|\(size)|\(overlay.text)") else { return nil }
        // Rotate to read bottom-to-top.
        let rotated = image.transformed(by: CGAffineTransform(rotationAngle: .pi / 2))
        let normalised = rotated.transformed(by: CGAffineTransform(translationX: -rotated.extent.minX,
                                                                    y: -rotated.extent.minY))
        let q = FX.easeOut(local / 0.5)
        let exit = FX.easeIn(exitAmount(overlay, local: local, length: 0.4, keepsToEnd: keepsToEnd))
        let x = title.maxX - Self.pad + 4
        // A title that fills the width leaves no room beside it: stand the tag above its end.
        if x + normalised.extent.width - Self.pad > FX.width - 28 {
            return drawSkylineTag(overlay, title: title, local: local, keepsToEnd: keepsToEnd)
        }
        let y = title.minY - Self.pad + CGFloat(1 - q) * -30
        return FX.opacity(FX.translated(normalised, x: x, y: y), q * (1 - exit))
    }

    private func drawChapter(_ overlay: TextOverlay, local: Double) -> CIImage? {
        let size = fitSize("AvenirNext-Bold", 54, overlay.text, kernPerSize: 8 / 54, maxWidth: FX.width - 140)
        let font = Self.font("AvenirNext-Bold", size, fallback: .bold)
        guard let image = image(overlay.text, attributes: Self.attributes(font: font, kern: 8),
                                key: "C|\(size)|\(overlay.text)") else { return nil }
        let q = FX.easeOut(local / 0.35)
        let exit = FX.easeIn(FX.clamp((local - (overlay.duration - 0.25)) / 0.25))
        let x: CGFloat = 70 - Self.pad + CGFloat(1 - q) * -50 + CGFloat(exit) * -30
        let y: CGFloat = FX.height * 0.74
        var out = FX.opacity(FX.translated(image, x: x, y: y), q * (1 - exit))

        // Accent line that draws itself under the label.
        let lineQ = FX.easeInOut((local - 0.1) / 0.45)
        let lineWidth = (image.extent.width - Self.pad * 2) * CGFloat(lineQ)
        if lineWidth > 1 {
            let line = CIImage(color: CIColor(red: 1, green: 1, blue: 1))
                .cropped(to: CGRect(x: x + Self.pad, y: y + Self.pad - 14, width: lineWidth, height: 5))
            out = FX.opacity(line, 0.9 * (1 - exit)).composited(over: out)
        }
        return out
    }
}
