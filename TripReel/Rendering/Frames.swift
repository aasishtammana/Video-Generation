import CoreImage
import UIKit

/// Where the frames put the picture (canvas coordinates, y up).
enum FrameGeometry {
    /// Journal: the photo window on the page.
    static let journalWindow = CGRect(x: 90, y: 470, width: 900, height: 1125)
    /// Film roll: the picture between the sprocket holes.
    static let filmWindow = CGRect(x: 120, y: 120, width: FX.width - 240, height: FX.height - 240)
    /// Prints: the photo on the print (before rotation), and the paper around it.
    static let printPhoto = CGRect(x: 108, y: 540, width: 864, height: 1080)
    static let printPaper = CGRect(x: 74, y: 370, width: 932, height: 1284)
    /// Split screen: three stacked panels, top first.
    static let splitPanels: [CGRect] = [
        CGRect(x: 0, y: 1300, width: FX.width, height: 620),
        CGRect(x: 0, y: 650, width: FX.width, height: 620),
        CGRect(x: 0, y: 0, width: FX.width, height: 620),
    ]
}

/// The frames drawn around the shots: letterbox bars, camcorder, film roll and journal page
/// (whole-frame), and prints and split screen (per shot, so transitions work between them).
final class Frames {
    private var overlays: [String: CIImage] = [:]
    private let text: TextRenderer

    init(text: TextRenderer) {
        self.text = text
    }

    // MARK: Whole-frame treatments

    /// Draws the frame around an already graded picture.
    /// - Parameters:
    ///   - shotDate: when the shot on screen was taken (camcorder timestamp).
    ///   - shotTime: seconds into that shot.
    func apply(_ kind: FrameKind, to image: CIImage, t: Double, frameIndex: Int, segmentIndex: Int,
               shotDate: Date, shotTime: Double) -> CIImage {
        switch kind {
        case .none, .prints, .split:
            return image
        case .letterbox:
            return letterbox(image, t: t)
        case .camcorder:
            return camcorder(image, t: t, frameIndex: frameIndex, date: shotDate.addingTimeInterval(shotTime))
        case .filmRoll:
            return filmRoll(image, frameIndex: frameIndex, segmentIndex: segmentIndex)
        case .journal:
            return journal(image, frameIndex: frameIndex)
        }
    }

    private func letterbox(_ image: CIImage, t: Double) -> CIImage {
        let bar = FX.height * 0.11 * CGFloat(FX.easeOut(t / 0.9))
        guard bar > 0.5 else { return image }
        let black = CIImage(color: CIColor(red: 0, green: 0, blue: 0))
        let top = black.cropped(to: CGRect(x: 0, y: FX.height - bar, width: FX.width, height: bar))
        let bottom = black.cropped(to: CGRect(x: 0, y: 0, width: FX.width, height: bar))
        return top.composited(over: bottom.composited(over: image)).cropped(to: FX.canvas)
    }

    private func camcorder(_ image: CIImage, t: Double, frameIndex: Int, date: Date) -> CIImage {
        // Tape: a touch of colour fringing, soft scanlines, and the odd tracking line.
        var out = FX.rgbSplit(image, offset: 3)
        if let lines = scanlines() {
            out = lines.composited(over: out)
        }
        if frameIndex % 53 < 3 {
            let y = CGFloat((frameIndex * 7919) % 1700) + 100
            let band = image.cropped(to: CGRect(x: 0, y: y, width: FX.width, height: 26))
            out = FX.translated(band, x: 18, y: 0).composited(over: out)
        }
        // On-screen display.
        var hud: [CIImage] = []
        if Int(t * 1.5) % 2 == 0, let rec = text.hudImage("REC", size: 64) {
            let dot = CIFilter(name: "CIRadialGradient", parameters: [
                "inputCenter": CIVector(x: 86, y: FX.height - 112),
                "inputRadius0": 15.0, "inputRadius1": 17.0,
                "inputColor0": CIColor(red: 0.95, green: 0.1, blue: 0.1, alpha: 1),
                "inputColor1": CIColor(red: 0, green: 0, blue: 0, alpha: 0),
            ])?.outputImage?.cropped(to: CGRect(x: 60, y: FX.height - 140, width: 52, height: 56))
            if let dot { hud.append(dot) }
            hud.append(FX.translated(rec, x: 110 - TextRenderer.pad, y: FX.height - 150 - TextRenderer.pad + 8))
        }
        hud.append(battery(at: CGPoint(x: FX.width - 160, y: FX.height - 132)))
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "MMM dd yyyy"
        let clock = DateFormatter()
        clock.locale = Locale(identifier: "en_US_POSIX")
        clock.dateFormat = "h:mm:ss a"
        if let d = text.hudImage(day.string(from: date).uppercased(), size: 62) {
            hud.append(FX.translated(d, x: 70 - TextRenderer.pad, y: 92 - TextRenderer.pad))
        }
        if let c = text.hudImage(clock.string(from: date), size: 62) {
            hud.append(FX.translated(c, x: FX.width - 70 - c.extent.width + TextRenderer.pad, y: 92 - TextRenderer.pad))
        }
        for layer in hud {
            out = layer.composited(over: out)
        }
        return out.cropped(to: FX.canvas)
    }

    private func scanlines() -> CIImage? {
        if let cached = overlays["scan"] { return cached }
        let stripes = CIFilter(name: "CIStripesGenerator", parameters: [
            "inputColor0": CIColor(red: 0, green: 0, blue: 0, alpha: 0.13),
            "inputColor1": CIColor(red: 0, green: 0, blue: 0, alpha: 0),
            "inputWidth": 2.0,
            "inputSharpness": 0.6,
        ])?.outputImage?
            .transformed(by: CGAffineTransform(rotationAngle: .pi / 2))
            .cropped(to: FX.canvas)
        overlays["scan"] = stripes
        return stripes
    }

    private func battery(at p: CGPoint) -> CIImage {
        let white = CIImage(color: CIColor(red: 1, green: 1, blue: 1))
        let w: CGFloat = 84, h: CGFloat = 40, s: CGFloat = 5
        var out = white.cropped(to: CGRect(x: p.x, y: p.y, width: w, height: s))
        for r in [CGRect(x: p.x, y: p.y + h - s, width: w, height: s),
                  CGRect(x: p.x, y: p.y, width: s, height: h),
                  CGRect(x: p.x + w - s, y: p.y, width: s, height: h),
                  CGRect(x: p.x + w, y: p.y + 12, width: 8, height: h - 24),
                  CGRect(x: p.x + 11, y: p.y + 11, width: (w - 22) * 0.7, height: h - 22)] {
            out = white.cropped(to: r).composited(over: out)
        }
        return out
    }

    private func filmRoll(_ image: CIImage, frameIndex: Int, segmentIndex: Int) -> CIImage {
        let window = FrameGeometry.filmWindow
        // Gate weave and exposure flicker.
        let f = Double(frameIndex)
        let dx = CGFloat(2.2 * sin(f * 0.9)), dy = CGFloat(1.6 * sin(f * 1.3 + 1))
        let flicker = CGFloat(1 + 0.035 * sin(f * 2.1) * sin(f * 0.37))
        let s = max(window.width / FX.width, window.height / FX.height)
        var picture = image.transformed(by: CGAffineTransform(translationX: -FX.width / 2, y: -FX.height / 2)
            .concatenating(CGAffineTransform(scaleX: s, y: s))
            .concatenating(CGAffineTransform(translationX: window.midX + dx, y: window.midY + dy)))
        picture = FX.colorMatrix(picture, r: flicker, g: flicker, b: flicker).cropped(to: window.offsetBy(dx: dx, dy: dy))
        let base = CIImage(color: CIColor(red: 0.02, green: 0.02, blue: 0.02)).cropped(to: FX.canvas)
        var out = picture.composited(over: base)
        if let strip = filmStrip(number: segmentIndex) {
            out = FX.translated(strip, x: dx * 0.5, y: dy * 0.5).composited(over: out)
        }
        return out.cropped(to: FX.canvas)
    }

    /// Sprocket holes down both sides, edge print and frame numbers.
    private func filmStrip(number: Int) -> CIImage? {
        let key = "film|\(number)"
        if let cached = overlays[key] { return cached }
        let size = CGSize(width: FX.width, height: FX.height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let rendered = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(white: 0.86, alpha: 0.92).setFill()
            var y: CGFloat = 18
            while y < size.height {
                for x in [CGFloat(36), size.width - 36 - 44] {
                    UIBezierPath(roundedRect: CGRect(x: x, y: y, width: 44, height: 60), cornerRadius: 9).fill()
                }
                y += 104
            }
            let orange = UIColor(red: 1.0, green: 0.58, blue: 0.18, alpha: 0.9)
            let font = UIFont(name: "VT323-Regular", size: 34) ?? UIFont.monospacedSystemFont(ofSize: 28, weight: .bold)
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: orange, .kern: 3]
            let edge = "KODAK  PORTRA 400  ▸  \(20 + number)  ▸  \(20 + number)A"
            context.cgContext.saveGState()
            context.cgContext.translateBy(x: 100, y: size.height - 150)
            context.cgContext.rotate(by: -.pi / 2)
            NSAttributedString(string: edge, attributes: attrs).draw(at: .zero)
            context.cgContext.restoreGState()
            context.cgContext.saveGState()
            context.cgContext.translateBy(x: size.width - 100, y: 150)
            context.cgContext.rotate(by: .pi / 2)
            NSAttributedString(string: "\(20 + number)A  ◂  SAFETY FILM", attributes: attrs).draw(at: .zero)
            context.cgContext.restoreGState()
        }
        guard let cg = rendered.cgImage else { return nil }
        let image = CIImage(cgImage: cg)
        if overlays.count > 60 { overlays.removeAll() }
        overlays[key] = image
        return image
    }

    private func journal(_ image: CIImage, frameIndex: Int) -> CIImage {
        let window = FrameGeometry.journalWindow
        let paper = CIImage(color: CIColor(red: 0.955, green: 0.935, blue: 0.885)).cropped(to: FX.canvas)
        let s = max(window.width / FX.width, window.height / FX.height)
        let picture = image.transformed(by: CGAffineTransform(translationX: -FX.width / 2, y: -FX.height / 2)
            .concatenating(CGAffineTransform(scaleX: s, y: s))
            .concatenating(CGAffineTransform(translationX: window.midX, y: window.midY)))
            .cropped(to: window)
        let shadow = FX.gaussian(CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 0.28))
            .cropped(to: window.offsetBy(dx: 6, dy: -10)), sigma: 12)
        return picture.composited(over: shadow.composited(over: paper)).cropped(to: FX.canvas)
    }

    // MARK: Per-shot frames

    /// Photo Dump: the shot as a print, tilted a little, on a blurred, darkened copy of itself.
    /// Returns the background and the print separately so a new print can drop onto the last.
    func printParts(_ picture: CIImage, segmentIndex: Int, note: String?) -> (background: CIImage, print: CIImage) {
        // Cheap heavy blur: shrink, blur, grow.
        let small = picture.transformed(by: CGAffineTransform(scaleX: 0.2, y: 0.2))
        let background = FX.colorMatrix(
            FX.gaussian(small.cropped(to: small.extent), sigma: 9).transformed(by: CGAffineTransform(scaleX: 5, y: 5)),
            r: 0.5, g: 0.5, b: 0.5).cropped(to: FX.canvas)

        let photoRect = FrameGeometry.printPhoto, paperRect = FrameGeometry.printPaper
        // The middle 4:5 of the frame, scaled into the photo area.
        let s = photoRect.width / FX.width
        let photo = picture.transformed(by: CGAffineTransform(translationX: -FX.width / 2, y: -FX.height / 2)
            .concatenating(CGAffineTransform(scaleX: s, y: s))
            .concatenating(CGAffineTransform(translationX: photoRect.midX, y: photoRect.midY)))
            .cropped(to: photoRect)
        let paper = CIImage(color: CIColor(red: 0.975, green: 0.965, blue: 0.945)).cropped(to: paperRect)
        let shadow = FX.gaussian(CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 0.5))
            .cropped(to: paperRect.offsetBy(dx: 10, dy: -16)), sigma: 20)
        var print = photo.composited(over: paper.composited(over: shadow))
        if let note, let ink = text.noteImage(note, size: 70) {
            let x = paperRect.midX - ink.extent.width / 2
            let y = paperRect.minY + 30 - TextRenderer.pad
            print = FX.translated(ink, x: x, y: y).composited(over: print)
        }
        let tilt = Self.tilt(segmentIndex)
        print = FX.turned(print, by: tilt, around: CGPoint(x: paperRect.midX, y: paperRect.midY))
        return (background, print)
    }

    /// A small, repeatable tilt for each print (radians).
    static func tilt(_ i: Int) -> CGFloat {
        let steps: [CGFloat] = [-3.5, 2.5, -1.5, 4, -4.5, 1.5, 3, -2.5]
        return steps[i % steps.count] * .pi / 180
    }

    /// Split screen: wide, mid and close crops of the shot in three panels that slide in one by one.
    /// - Parameter previous: the shot before, whose panels stay until the new ones cover them.
    func split(_ picture: CIImage, local: Double, segmentIndex: Int, previous: CIImage? = nil) -> CIImage {
        let zooms: [CGFloat] = [1.0, 1.6, 2.3]
        var out = CIImage(color: CIColor(red: 0.04, green: 0.04, blue: 0.04)).cropped(to: FX.canvas)
        if let previous, segmentIndex > 0 {
            out = split(previous, local: 10, segmentIndex: segmentIndex - 1)
        }
        // The opening shot starts with its panels in place: a reel's first frame is its hook.
        let local = segmentIndex == 0 ? max(local, 1) : local
        for (k, panel) in FrameGeometry.splitPanels.enumerated() {
            let q = FX.easeOutExpo((local - Double(k) * 0.12) / 0.45)
            guard q > 0 else { continue }
            let z = zooms[k]
            let fromRight = (segmentIndex + k) % 2 == 0
            let slide = (fromRight ? 1 : -1) * FX.width * CGFloat(1 - q)
            let content = picture.transformed(by: CGAffineTransform(translationX: -FX.width / 2, y: -FX.height / 2)
                .concatenating(CGAffineTransform(scaleX: z, y: z))
                .concatenating(CGAffineTransform(translationX: panel.midX + slide, y: panel.midY)))
                .cropped(to: panel.offsetBy(dx: slide, dy: 0))
            out = content.composited(over: out)
        }
        return out.cropped(to: FX.canvas)
    }
}
