import CoreImage
import UIKit

/// Draws the animated titles: the intro title (letters rise in one by one),
/// the subtitle under it, and the "DAY 2 · PLACE" chapter labels.
final class TextRenderer {
    private var cache: [String: CIImage] = [:]
    private var layouts: [String: TitleLayout] = [:]

    private struct TitleLayout {
        var letters: [CIImage?]
        var offsets: [CGFloat]
        var totalWidth: CGFloat
        var font: UIFont
    }

    private static let shadowPad: CGFloat = 30

    // MARK: Fonts

    private static func font(_ name: String, _ size: CGFloat, fallback: UIFont.Weight) -> UIFont {
        UIFont(name: name, size: size) ?? UIFont.systemFont(ofSize: size, weight: fallback)
    }

    private static func attributes(font: UIFont, kern: CGFloat, alpha: CGFloat = 1) -> [NSAttributedString.Key: Any] {
        [.font: font, .kern: kern, .foregroundColor: UIColor.white.withAlphaComponent(alpha)]
    }

    // MARK: Drawing

    /// The string as a CIImage with a soft shadow; extent starts at the origin.
    private func image(_ text: String, attributes: [NSAttributedString.Key: Any], key: String) -> CIImage? {
        if let cached = cache[key] { return cached }
        let string = NSAttributedString(string: text, attributes: attributes)
        let size = string.size()
        let pad = Self.shadowPad
        let canvas = CGSize(width: ceil(size.width + pad * 2), height: ceil(size.height + pad * 2))
        guard canvas.width > 0, canvas.height > 0 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let rendered = UIGraphicsImageRenderer(size: canvas, format: format).image { context in
            context.cgContext.setShadow(offset: CGSize(width: 0, height: 3), blur: 16,
                                        color: UIColor.black.withAlphaComponent(0.45).cgColor)
            string.draw(at: CGPoint(x: pad, y: pad))
        }
        guard let cgImage = rendered.cgImage else { return nil }
        let result = CIImage(cgImage: cgImage)
        cache[key] = result
        return result
    }

    private func titleLayout(_ text: String) -> TitleLayout {
        if let layout = layouts[text] { return layout }
        var size: CGFloat = 150
        var font = Self.font("AvenirNext-Heavy", size, fallback: .black)
        let kernRatio: CGFloat = 0.06
        while size > 64 {
            font = Self.font("AvenirNext-Heavy", size, fallback: .black)
            let width = NSAttributedString(string: text, attributes: Self.attributes(font: font, kern: size * kernRatio)).size().width
            if width <= FX.width - 120 { break }
            size -= 6
        }
        let attrs = Self.attributes(font: font, kern: size * kernRatio)
        let characters = Array(text)
        var letters: [CIImage?] = []
        var offsets: [CGFloat] = []
        for i in characters.indices {
            let prefix = String(characters[0..<i])
            offsets.append(NSAttributedString(string: prefix, attributes: attrs).size().width)
            let character = String(characters[i])
            if character.trimmingCharacters(in: .whitespaces).isEmpty {
                letters.append(nil)
            } else {
                letters.append(image(character, attributes: attrs, key: "t|\(size)|\(character)"))
            }
        }
        let total = NSAttributedString(string: text, attributes: attrs).size().width
        let layout = TitleLayout(letters: letters, offsets: offsets, totalWidth: total, font: font)
        layouts[text] = layout
        return layout
    }

    // MARK: Animation

    /// Draws every overlay that is on screen at time `t` over `frame`.
    func draw(_ overlays: [TextOverlay], at t: Double, over frame: CIImage) -> CIImage {
        var out = frame
        for overlay in overlays {
            let local = t - overlay.start
            guard local >= 0, local < overlay.duration else { continue }
            switch overlay.style {
            case .title:
                out = drawTitle(overlay, local: local, over: out)
            case .subtitle:
                out = drawSubtitle(overlay, local: local, over: out)
            case .chapter:
                out = drawChapter(overlay, local: local, over: out)
            }
        }
        return out
    }

    private func exitAmount(_ overlay: TextOverlay, local: Double, length: Double = 0.3) -> Double {
        FX.clamp((local - (overlay.duration - length)) / length)
    }

    private func drawTitle(_ overlay: TextOverlay, local: Double, over frame: CIImage) -> CIImage {
        let layout = titleLayout(overlay.text)
        let baseY = FX.height * 0.53
        let startX = (FX.width - layout.totalWidth) / 2 - Self.shadowPad
        let exit = FX.easeIn(exitAmount(overlay, local: local))
        let drift = CGFloat(1 + 0.04 * local / max(overlay.duration, 0.1))
        var out = frame
        for (i, letterImage) in layout.letters.enumerated() {
            guard let letter = letterImage else { continue }
            let q = FX.clamp((local - Double(i) * 0.045) / 0.42)
            guard q > 0 else { continue }
            let rise = CGFloat(1 - FX.easeOutBack(q)) * -70
            let alpha = FX.clamp(q * 2.2) * (1 - exit)
            let lift = CGFloat(exit) * 50
            var placed = FX.translated(letter, x: startX + layout.offsets[i], y: baseY + rise + lift)
            placed = FX.scaled(placed, by: drift, around: CGPoint(x: FX.width / 2, y: baseY))
            out = FX.opacity(placed, alpha).composited(over: out)
        }
        return out
    }

    private func drawSubtitle(_ overlay: TextOverlay, local: Double, over frame: CIImage) -> CIImage {
        let font = Self.font("AvenirNext-DemiBold", 44, fallback: .semibold)
        guard let image = image(overlay.text, attributes: Self.attributes(font: font, kern: 12, alpha: 0.92),
                                key: "s|\(overlay.text)") else { return frame }
        let q = FX.easeOut(local / 0.5)
        let exit = FX.easeIn(exitAmount(overlay, local: local))
        let x = (FX.width - image.extent.width) / 2
        let y = FX.height * 0.53 - 90 + CGFloat(1 - q) * -24 + CGFloat(exit) * 40
        let placed = FX.translated(image, x: x, y: y)
        return FX.opacity(placed, q * (1 - exit)).composited(over: frame)
    }

    private func drawChapter(_ overlay: TextOverlay, local: Double, over frame: CIImage) -> CIImage {
        let font = Self.font("AvenirNext-Bold", 46, fallback: .bold)
        guard let image = image(overlay.text, attributes: Self.attributes(font: font, kern: 7),
                                key: "c|\(overlay.text)") else { return frame }
        let q = FX.easeOut(local / 0.35)
        let exit = FX.easeIn(exitAmount(overlay, local: local, length: 0.25))
        let x: CGFloat = 70 - Self.shadowPad + CGFloat(1 - q) * -50 + CGFloat(exit) * -30
        let y: CGFloat = FX.height * 0.74
        var out = FX.opacity(FX.translated(image, x: x, y: y), q * (1 - exit)).composited(over: frame)

        // Accent line that draws itself under the label.
        let lineQ = FX.easeInOut((local - 0.1) / 0.45)
        let lineWidth = (image.extent.width - Self.shadowPad * 2) * CGFloat(lineQ)
        if lineWidth > 1 {
            let line = CIImage(color: CIColor(red: 1, green: 1, blue: 1))
                .cropped(to: CGRect(x: x + Self.shadowPad, y: y + Self.shadowPad - 14, width: lineWidth, height: 5))
            out = FX.opacity(line, 0.9 * (1 - exit)).composited(over: out)
        }
        return out
    }
}
