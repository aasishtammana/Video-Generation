import CoreImage
import UIKit

/// Draws the animated text: the opening title in one of five looks, its subtitle or
/// vertical tag, and the "DAY 2 · PLACE" chapter labels.
final class TextRenderer {
    private var cache: [String: CIImage] = [:]
    private var layouts: [String: TitleLayout] = [:]

    /// Where the title ended up on the last frame, for placing the tag and subtitle.
    private var titleRect: CGRect?
    private var titleFontSize: CGFloat = 0

    /// Set by the renderer when the opening shot has a clear skyline: the baseline (canvas
    /// coordinates, y up) the Cinematic title rises to from behind the land. Text that goes
    /// behind the subject is then returned in the `sky` layer, which the renderer clips to
    /// the sky so the land and people stay in front.
    var skylineBaseline: CGFloat?
    /// In skyline mode the title may have to shrink to fit in the sky above the ridge.
    var skylineMaxSize: CGFloat?

    private struct TitleLayout {
        var letters: [CIImage?]
        var offsets: [CGFloat]
        var word: CIImage?
        var totalWidth: CGFloat
        var height: CGFloat
        var fontName: String
        var size: CGFloat
        var kern: CGFloat
        var ascender: CGFloat
        var capHeight: CGFloat
    }

    static let pad: CGFloat = 30

    // MARK: Fonts

    static func font(_ name: String, _ size: CGFloat, fallback: UIFont.Weight = .heavy) -> UIFont {
        UIFont(name: name, size: size) ?? UIFont.systemFont(ofSize: size, weight: fallback)
    }

    private static func attributes(font: UIFont, kern: CGFloat, alpha: CGFloat = 1,
                                   color: UIColor = .white) -> [NSAttributedString.Key: Any] {
        [.font: font, .kern: kern, .foregroundColor: color.withAlphaComponent(alpha)]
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

    private var titleCIColor: CIColor {
        guard let c = colorOverride?.rgb else { return CIColor(red: 1, green: 1, blue: 1) }
        return CIColor(red: c.r, green: c.g, blue: c.b)
    }

    /// Cache-key part for the overrides.
    private var styleKey: String { "\(fontOverride?.rawValue ?? "-")|\(colorOverride?.rawValue ?? "-")" }

    /// The look's title spec with the user's font, if they picked one.
    private func spec(for look: TitleLook) -> TitleSpec {
        var spec = Self.spec(for: look)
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

    private struct TitleSpec {
        var fontName: String
        var maxSize: CGFloat
        var minSize: CGFloat
        var kernRatio: CGFloat
        var maxWidth: CGFloat
        var centerY: CGFloat      // fraction of the frame height, from the bottom
        var shadow: Bool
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

    /// The string as a CIImage with a soft shadow; extent starts at the origin.
    private func image(_ text: String, attributes: [NSAttributedString.Key: Any], key: String,
                       shadow: Bool = true) -> CIImage? {
        if let cached = cache[key] { return cached }
        let string = NSAttributedString(string: text, attributes: attributes)
        let size = string.size()
        let pad = Self.pad
        let canvas = CGSize(width: ceil(size.width + pad * 2), height: ceil(size.height + pad * 2))
        guard canvas.width > 1, canvas.height > 1 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let rendered = UIGraphicsImageRenderer(size: canvas, format: format).image { context in
            if shadow {
                context.cgContext.setShadow(offset: CGSize(width: 0, height: 3), blur: 18,
                                            color: UIColor.black.withAlphaComponent(0.4).cgColor)
            }
            string.draw(at: CGPoint(x: pad, y: pad))
        }
        guard let cgImage = rendered.cgImage else { return nil }
        let result = CIImage(cgImage: cgImage)
        if cache.count > 400 { cache.removeAll() }
        cache[key] = result
        return result
    }

    private func titleLayout(_ text: String, look: TitleLook) -> TitleLayout {
        let cap = look == .reveal ? skylineMaxSize : nil
        let key = "\(look)|\(text)|\(cap ?? 0)|\(styleKey)"
        if let layout = layouts[key] { return layout }
        let spec = self.spec(for: look)
        var size = min(spec.maxSize, cap ?? spec.maxSize)
        var font = Self.font(spec.fontName, size)
        while size > spec.minSize {
            font = Self.font(spec.fontName, size)
            let width = NSAttributedString(string: text, attributes: Self.attributes(font: font, kern: size * spec.kernRatio))
                .size().width
            if width <= spec.maxWidth { break }
            size -= 6
        }
        let kern = size * spec.kernRatio
        let attrs = Self.attributes(font: font, kern: kern, color: titleColor)
        let characters = Array(text)
        var letters: [CIImage?] = []
        var offsets: [CGFloat] = []
        var height: CGFloat = 0
        for i in characters.indices {
            offsets.append(NSAttributedString(string: String(characters[0..<i]), attributes: attrs).size().width)
            let character = String(characters[i])
            if character.trimmingCharacters(in: .whitespaces).isEmpty {
                letters.append(nil)
            } else {
                let letter = image(character, attributes: attrs, key: "L|\(spec.fontName)|\(size)|\(styleKey)|\(character)",
                                   shadow: spec.shadow)
                height = max(height, letter?.extent.height ?? 0)
                letters.append(letter)
            }
        }
        let word = image(text, attributes: attrs, key: "W|\(spec.fontName)|\(size)|\(styleKey)|\(text)", shadow: spec.shadow)
        let total = NSAttributedString(string: text, attributes: attrs).size().width
        let layout = TitleLayout(letters: letters, offsets: offsets, word: word, totalWidth: total,
                                 height: height > 0 ? height : (word?.extent.height ?? 0),
                                 fontName: spec.fontName, size: size, kern: kern,
                                 ascender: font.ascender, capHeight: font.capHeight)
        layouts[key] = layout
        return layout
    }

    /// Width and capital height of a title, as it will be drawn.
    func titleMetrics(_ text: String, look: TitleLook) -> (width: CGFloat, capHeight: CGFloat, size: CGFloat) {
        let layout = titleLayout(text, look: look)
        return (layout.totalWidth, layout.capHeight, layout.size)
    }

    // MARK: Layers

    /// The text on screen at `t`, split into what goes behind the subject and what goes in front.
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
                sky = sky.map { layer.composited(over: $0) } ?? layer
            } else if overlay.behindSubject && !isTag {
                behind = behind.map { layer.composited(over: $0) } ?? layer
            } else {
                front = front.map { layer.composited(over: $0) } ?? layer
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

    // MARK: Titles

    private func drawTitle(_ overlay: TextOverlay, look: TitleLook, local: Double, beat: Double,
                           keepsToEnd: Bool) -> CIImage? {
        switch look {
        case .none, .portal: return nil   // the portal is drawn by the renderer, as a window
        case .statement: return drawStatement(overlay, local: local, keepsToEnd: keepsToEnd)
        default: break
        }
        let layout = titleLayout(overlay.text, look: look)
        let spec = self.spec(for: look)
        var centerY = FX.height * spec.centerY
        if frame == .journal { centerY = FX.height * 0.9 }        // on the paper, above the photo
        let originX = (FX.width - layout.totalWidth) / 2 - Self.pad
        let originY = centerY - layout.height / 2
        // The box the capital letters fill (Core Image coordinates: y grows upwards).
        let baseline = originY + layout.height - Self.pad - layout.ascender
        let caps = CGRect(x: originX + Self.pad, y: baseline, width: layout.totalWidth, height: layout.capHeight)
        titleRect = caps

        titleFontSize = layout.size
        if look == .reveal, let finalBase = skylineBaseline {
            return drawSkylineRise(overlay, layout: layout, finalBase: finalBase, local: local, keepsToEnd: keepsToEnd)
        }

        switch look {
        case .reveal:
            // Letters dissolve in out of order, out of a blur; the word then settles slowly.
            let exit = FX.easeIn(exitAmount(overlay, local: local, length: 0.4, keepsToEnd: keepsToEnd))
            let count = max(1, layout.letters.count)
            let settle = CGFloat(1.035 - 0.035 * FX.easeOut(local / 2.5))
            var out: CIImage? = nil
            for (i, letterImage) in layout.letters.enumerated() {
                guard let letter = letterImage else { continue }
                let order = (i * 7 + 3) % count
                let q = FX.clamp((local - Double(order) * 0.05) / 0.6)
                guard q > 0 else { continue }
                let e = FX.easeOut(q)
                var placed = FX.translated(letter, x: originX + layout.offsets[i], y: originY)
                placed = FX.gaussian(placed, sigma: 14 * (1 - e) + 10 * exit)
                placed = FX.opacity(placed, e * (1 - exit))
                out = out.map { placed.composited(over: $0) } ?? placed
            }
            return out.map { FX.scaled($0, by: settle, around: CGPoint(x: FX.width / 2, y: centerY)) }

        case .punch:
            guard let word = layout.word else { return nil }
            let q = FX.clamp(local / 0.28)
            let exit = FX.easeIn(exitAmount(overlay, local: local, length: 0.18, keepsToEnd: keepsToEnd))
            var scale = 1.8 - 0.8 * FX.easeOutBack(q) + 0.3 * exit
            if local > 0.35 && beat > 0 {
                let since = local.truncatingRemainder(dividingBy: beat)
                scale *= 1 + 0.05 * exp(-since / 0.08)
            }
            var placed = FX.translated(word, x: originX, y: originY)
            placed = FX.scaled(placed, by: CGFloat(scale), around: CGPoint(x: FX.width / 2, y: centerY))
            return FX.opacity(placed, FX.clamp(local / 0.1) * (1 - exit))

        case .type:
            let exit = FX.easeIn(exitAmount(overlay, local: local, length: 0.22, keepsToEnd: keepsToEnd))
            var out: CIImage? = nil
            var shown = 0
            for (i, letterImage) in layout.letters.enumerated() {
                let appear = Double(i) * 0.06
                guard local >= appear else { break }
                shown = i + 1
                guard let letter = letterImage else { continue }
                let q = FX.clamp((local - appear) / 0.05)
                let placed = FX.opacity(FX.translated(letter, x: originX + layout.offsets[i], y: originY), q * (1 - exit))
                out = out.map { placed.composited(over: $0) } ?? placed
            }
            // Underline grows once the word is typed.
            let typed = Double(layout.letters.count) * 0.06
            let lineQ = FX.easeInOut((local - typed) / 0.35)
            if lineQ > 0 {
                let width = layout.totalWidth * CGFloat(lineQ)
                let line = CIImage(color: titleCIColor)
                    .cropped(to: CGRect(x: caps.minX, y: caps.minY - max(14, caps.height * 0.1),
                                        width: width, height: max(6, caps.height * 0.035)))
                let faded = FX.opacity(line, 1 - exit)
                out = out.map { faded.composited(over: $0) } ?? faded
            }
            // Blinking cursor while typing.
            if shown < layout.letters.count || local < typed + 0.3 {
                let x = originX + Self.pad + (shown < layout.offsets.count ? layout.offsets[shown] : layout.totalWidth)
                if Int(local / 0.25) % 2 == 0 {
                    let cursor = CIImage(color: titleCIColor)
                        .cropped(to: CGRect(x: x + 6, y: caps.minY - caps.height * 0.08,
                                            width: max(8, caps.height * 0.05), height: caps.height * 1.16))
                    out = out.map { cursor.composited(over: $0) } ?? cursor
                }
            }
            return out

        case .rise:
            let exit = FX.easeIn(exitAmount(overlay, local: local, length: 0.3, keepsToEnd: keepsToEnd))
            let drift = CGFloat(1 + 0.04 * local / max(overlay.duration, 0.1))
            var out: CIImage? = nil
            for (i, letterImage) in layout.letters.enumerated() {
                guard let letter = letterImage else { continue }
                let q = FX.clamp((local - Double(i) * 0.045) / 0.42)
                guard q > 0 else { continue }
                let rise = CGFloat(1 - FX.easeOutBack(q)) * -70
                let lift = CGFloat(exit) * 50
                var placed = FX.translated(letter, x: originX + layout.offsets[i], y: originY + rise + lift)
                placed = FX.scaled(placed, by: drift, around: CGPoint(x: FX.width / 2, y: centerY))
                placed = FX.opacity(placed, FX.clamp(q * 2.2) * (1 - exit))
                out = out.map { placed.composited(over: $0) } ?? placed
            }
            return out

        case .elegant:
            // Letter spacing relaxes while the word fades in out of a soft blur.
            let q = FX.easeOut(local / 1.8)
            let exit = FX.easeIn(exitAmount(overlay, local: local, length: 0.5, keepsToEnd: keepsToEnd))
            let extraKern = CGFloat((1 - q) * 22).rounded()
            let font = Self.font(layout.fontName, layout.size)
            guard let word = image(overlay.text, attributes: Self.attributes(font: font, kern: layout.kern + extraKern,
                                                                             color: titleColor),
                                   key: "E|\(layout.fontName)|\(styleKey)|\(layout.size)|\(extraKern)|\(overlay.text)") else { return nil }
            let x = (FX.width - word.extent.width) / 2
            var placed = FX.translated(word, x: x, y: originY)
            placed = FX.gaussian(placed, sigma: 8 * (1 - q) + 6 * exit)
            return FX.opacity(placed, FX.clamp(local / 1.0) * (1 - exit))

        case .wide:
            // Thin capitals, very widely spaced, closing in slowly while they fade up.
            let q = FX.easeOut(local / 2.4)
            let exit = FX.easeIn(exitAmount(overlay, local: local, length: 0.5, keepsToEnd: keepsToEnd))
            let extraKern = CGFloat((1 - q) * 26).rounded()
            let font = Self.font(layout.fontName, layout.size, fallback: .ultraLight)
            guard let word = image(overlay.text, attributes: Self.attributes(font: font, kern: layout.kern + extraKern,
                                                                             color: titleColor),
                                   key: "D|\(layout.fontName)|\(styleKey)|\(layout.size)|\(extraKern)|\(overlay.text)") else { return nil }
            let x = (FX.width - word.extent.width) / 2 + extraKern / 2
            var placed = FX.translated(word, x: x, y: originY)
            placed = FX.gaussian(placed, sigma: 6 * (1 - FX.easeOut(local / 0.9)) + 6 * exit)
            return FX.opacity(placed, FX.clamp(local / 0.9) * (1 - exit))

        case .script:
            // Written on left to right behind a soft-edged wipe.
            let onPaper = frame == .journal
            let font = Self.font(layout.fontName, layout.size, fallback: .regular)
            let ink = onPaper && colorOverride == nil ? Self.ink : titleColor
            let attrs = Self.attributes(font: font, kern: layout.kern, color: ink)
            guard let word = image(overlay.text, attributes: attrs,
                                   key: "S|\(onPaper)|\(layout.fontName)|\(styleKey)|\(layout.size)|\(overlay.text)",
                                   shadow: !onPaper) else { return nil }
            let exit = FX.easeIn(exitAmount(overlay, local: local, length: 0.4, keepsToEnd: keepsToEnd))
            let placed = FX.translated(word, x: originX, y: originY)
            let q = FX.easeInOut(local / 1.3)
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
            for (i, letterImage) in layout.letters.enumerated() {
                guard local >= Double(i) * 0.05 else { break }
                shown = i + 1
                guard let letter = letterImage else { continue }
                let placed = FX.translated(letter, x: originX + layout.offsets[i], y: originY)
                out = out.map { placed.composited(over: $0) } ?? placed
            }
            if Int(local / 0.4) % 2 == 0 {
                let x = originX + Self.pad + (shown < layout.offsets.count ? layout.offsets[shown] : layout.totalWidth) + 8
                let cursor = CIImage(color: titleCIColor)
                    .cropped(to: CGRect(x: x, y: caps.minY, width: caps.height * 0.55, height: caps.height))
                out = out.map { cursor.composited(over: $0) } ?? cursor
            }
            return out

        case .none, .portal, .statement:
            return nil
        }
    }

    // MARK: Good Vibes statement

    /// A small italic line over a big bold one ("no signal, / GOOD VIBES"); the big letters
    /// rise one by one. Stays for the whole reel, behind the subject.
    private func drawStatement(_ overlay: TextOverlay, local: Double, keepsToEnd: Bool) -> CIImage? {
        let parts = overlay.text.components(separatedBy: "\n")
        let big = parts.last ?? overlay.text
        let small = parts.count > 1 ? parts[0] : ""
        let layout = titleLayout(big, look: .statement)
        let centerY = FX.height * self.spec(for: .statement).centerY
        let originX = (FX.width - layout.totalWidth) / 2 - Self.pad
        let originY = centerY - layout.height / 2
        let baseline = originY + layout.height - Self.pad - layout.ascender
        titleRect = CGRect(x: originX + Self.pad, y: baseline, width: layout.totalWidth, height: layout.capHeight)
        titleFontSize = layout.size
        let exit = FX.easeIn(exitAmount(overlay, local: local, length: 0.4, keepsToEnd: keepsToEnd))
        var out: CIImage? = nil
        for (i, letterImage) in layout.letters.enumerated() {
            guard let letter = letterImage else { continue }
            let q = FX.easeOutExpo((local - 0.25 - Double(i) * 0.06) / 0.7)
            guard q > 0 else { continue }
            let rise = CGFloat(1 - q) * -layout.capHeight * 0.6
            let placed = FX.opacity(FX.translated(letter, x: originX + layout.offsets[i], y: originY + rise),
                                    FX.clamp(q * 1.6) * (1 - exit))
            out = out.map { placed.composited(over: $0) } ?? placed
        }
        if !small.isEmpty {
            let size = max(44, min(84, layout.size * 0.36)).rounded()
            let font = Self.font("PlayfairDisplay-Italic", size, fallback: .regular)
            if let line = image(small, attributes: Self.attributes(font: font, kern: 0.5), key: "V|\(size)|\(small)") {
                let q = FX.easeOut(local / 0.6)
                let x = (FX.width - line.extent.width) / 2
                let lineBase = baseline + layout.capHeight + size * 0.35
                let y = lineBase - (line.extent.height - Self.pad - font.ascender) + CGFloat(1 - q) * -30
                let placed = FX.opacity(FX.translated(line, x: x, y: y), q * (1 - exit))
                out = out.map { placed.composited(over: $0) } ?? placed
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
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = false
            let rendered = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                UIColor.white.setFill()
                UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 22).fill()
                string.draw(with: CGRect(x: padX, y: padY, width: bounds.width, height: bounds.height),
                            options: [.usesLineFragmentOrigin], context: nil)
            }
            guard let cg = rendered.cgImage else { return nil }
            box = CIImage(cgImage: cg)
            cache[key] = box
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
            let placed = FX.translated(digits, x: 84 - Self.pad + slide, y: FX.height * 0.12 - Self.pad)
            out = placed
        }
        if !place.isEmpty {
            let font = Self.font("BebasNeue-Regular", 78)
            if let label = image(place, attributes: Self.attributes(font: font, kern: 5), key: "O|\(place)") {
                let placed = FX.translated(label, x: 92 - Self.pad + slide * 0.6, y: FX.height * 0.12 - Self.pad - 70)
                out = out.map { placed.composited(over: $0) } ?? placed
            }
        }
        return out.map { FX.opacity($0, FX.clamp(q * 2) * (1 - exit)) }
    }

    /// Journal: the date written under the photo window.
    private func drawJournalNote(_ overlay: TextOverlay, local: Double) -> CIImage? {
        guard let note = noteImage(overlay.text, size: 74) else { return nil }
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
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let rendered = UIGraphicsImageRenderer(size: canvas, format: format).image { context in
            context.cgContext.setShadow(offset: CGSize(width: 3, height: 3), blur: 0,
                                        color: UIColor.black.withAlphaComponent(0.7).cgColor)
            string.draw(at: CGPoint(x: pad, y: pad))
        }
        guard let cg = rendered.cgImage else { return nil }
        let image = CIImage(cgImage: cg)
        cache[key] = image
        return image
    }

    /// A handwritten note in dark ink (for prints and the journal page).
    func noteImage(_ text: String, size: CGFloat) -> CIImage? {
        let font = Self.font("GreatVibes-Regular", size, fallback: .regular)
        return image(text, attributes: Self.attributes(font: font, kern: 0, color: Self.ink),
                     key: "I|\(size)|\(text)", shadow: false)
    }

    // MARK: Text Portal

    /// The portal word as a white-on-black mask in canvas coordinates at `local` seconds,
    /// or nil once the camera has flown through. The letters pop in, hold while the shot plays
    /// inside them, then the camera flies into the thickest stroke.
    func portalMask(_ overlay: TextOverlay, local: Double) -> CIImage? {
        let layout = titleLayout(overlay.text, look: .portal)
        guard let word = layout.word else { return nil }
        let originX = (FX.width - layout.totalWidth) / 2 - Self.pad
        let originY = FX.height / 2 - word.extent.height / 2
        let placed = FX.translated(word, x: originX, y: originY)
        let target = portalTarget(word: word, key: overlay.text).map {
            CGPoint(x: $0.x + originX, y: $0.y + originY)
        } ?? FX.center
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

    /// The point deepest inside the letters' strokes (word-image coordinates, y up), found with a
    /// two-pass distance transform on a small copy, preferring points near the middle.
    private func portalTarget(word: CIImage, key: String) -> CGPoint? {
        if let cached = portalTargets[key] { return cached }
        let scale: CGFloat = 0.125
        let w = max(4, Int(word.extent.width * scale)), h = max(4, Int(word.extent.height * scale))
        let small = word.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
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
        // Bitmap rows run top-down; the word image's y runs bottom-up.
        let point = CGPoint(x: (CGFloat(b.x) + 0.5) / scale, y: (CGFloat(h - 1 - b.y) + 0.5) / scale)
        portalTargets[key] = point
        return point
    }

    /// The Chandrashila move: the word comes up from behind the ridge, fast then settling
    /// (exponential ease) with a vertical motion blur while it moves. The renderer clips it to
    /// the sky, so the land and the people in front hide the bottom of the letters.
    private func drawSkylineRise(_ overlay: TextOverlay, layout: TitleLayout, finalBase: CGFloat, local: Double,
                                 keepsToEnd: Bool) -> CIImage? {
        guard let word = layout.word else { return nil }
        let riseLength = 1.3
        let x = FX.clamp(local / riseLength)
        let q = FX.easeOutExpo(x)
        let travel = 1.2 * layout.capHeight
        let base = finalBase - travel * CGFloat(1 - q)
        let originX = (FX.width - layout.totalWidth) / 2 - Self.pad
        let originY = base - (word.extent.height - Self.pad - layout.ascender)
        titleRect = CGRect(x: originX + Self.pad, y: finalBase, width: layout.totalWidth, height: layout.capHeight)
        let exit = FX.easeIn(exitAmount(overlay, local: local, length: 0.4, keepsToEnd: keepsToEnd))
        var placed = FX.translated(word, x: originX, y: originY)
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
        let x = title.maxX - textWidth - Self.pad + size * 0.05
        let y = base - (image.extent.height - Self.pad - font.ascender)
        return FX.opacity(FX.translated(image, x: x, y: y), FX.clamp(q * 2.5) * (1 - exit))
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
        let font = Self.font("AvenirNext-Bold", 54, fallback: .bold)
        guard let image = image(overlay.text, attributes: Self.attributes(font: font, kern: 8),
                                key: "C|\(overlay.text)") else { return nil }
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
