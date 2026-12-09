import CoreImage
import CoreGraphics
import Foundation

/// Core Image building blocks for the reel: placing shots in the 9:16 frame,
/// camera moves, transitions and colour looks.
enum FX {
    static let width: CGFloat = 1080
    static let height: CGFloat = 1920
    static let canvas = CGRect(x: 0, y: 0, width: width, height: height)
    static let center = CGPoint(x: width / 2, y: height / 2)

    // MARK: Easing

    static func clamp(_ x: Double, _ lo: Double = 0, _ hi: Double = 1) -> Double { min(hi, max(lo, x)) }
    static func easeIn(_ x: Double) -> Double { let c = clamp(x); return c * c * c }
    static func easeOut(_ x: Double) -> Double { let c = 1 - clamp(x); return 1 - c * c * c }
    static func easeInOut(_ x: Double) -> Double {
        let c = clamp(x)
        return c < 0.5 ? 4 * c * c * c : 1 - pow(-2 * c + 2, 3) / 2
    }
    static func easeOutExpo(_ x: Double) -> Double {
        let c = clamp(x)
        return c >= 1 ? 1 : 1 - pow(2, -10 * c)
    }
    static func easeOutBack(_ x: Double) -> Double {
        let c = clamp(x)
        let s = 1.70158
        let t = c - 1
        return 1 + (s + 1) * t * t * t + s * t * t
    }

    // MARK: Placement

    /// Scales `image` to cover the canvas (times `zoom`) and slides it so that
    /// `frac` (0...1 on each axis) of the spare room is to the left / below.
    static func place(_ image: CIImage, zoom: CGFloat, frac: CGPoint) -> CIImage {
        let e = image.extent
        guard e.width > 0, e.height > 0, !e.isInfinite else { return image }
        let s = max(width / e.width, height / e.height) * zoom
        let w = e.width * s, h = e.height * s
        let tx = -(w - width) * min(1, max(0, frac.x))
        let ty = -(h - height) * min(1, max(0, frac.y))
        let transform = CGAffineTransform(translationX: -e.minX, y: -e.minY)
            .concatenating(CGAffineTransform(scaleX: s, y: s))
            .concatenating(CGAffineTransform(translationX: tx, y: ty))
        return image.transformed(by: transform)
    }

    /// The `frac` that puts the normalised point `focus` as close to the centre as the image allows.
    static func frac(centering focus: CGPoint, extent e: CGRect, zoom: CGFloat) -> CGPoint {
        guard e.width > 0, e.height > 0 else { return CGPoint(x: 0.5, y: 0.5) }
        let s = max(width / e.width, height / e.height) * zoom
        let w = e.width * s, h = e.height * s
        let fx = w - width > 1 ? (focus.x * w - width / 2) / (w - width) : 0.5
        let fy = h - height > 1 ? (focus.y * h - height / 2) / (h - height) : 0.5
        return CGPoint(x: min(1, max(0, fx)), y: min(1, max(0, fy)))
    }

    /// Spare room (in canvas pixels) at a given zoom.
    static func room(extent e: CGRect, zoom: CGFloat) -> CGSize {
        guard e.width > 0, e.height > 0 else { return .zero }
        let s = max(width / e.width, height / e.height) * zoom
        return CGSize(width: max(0, e.width * s - width), height: max(0, e.height * s - height))
    }

    // MARK: Canvas transforms

    static func scaled(_ image: CIImage, by s: CGFloat, around p: CGPoint = center) -> CIImage {
        guard abs(s - 1) > 0.0001 else { return image }
        let t = CGAffineTransform(translationX: -p.x, y: -p.y)
            .concatenating(CGAffineTransform(scaleX: s, y: s))
            .concatenating(CGAffineTransform(translationX: p.x, y: p.y))
        return image.transformed(by: t)
    }

    static func rotated(_ image: CIImage, by angle: CGFloat, scale s: CGFloat) -> CIImage {
        let t = CGAffineTransform(translationX: -center.x, y: -center.y)
            .concatenating(CGAffineTransform(rotationAngle: angle))
            .concatenating(CGAffineTransform(scaleX: s, y: s))
            .concatenating(CGAffineTransform(translationX: center.x, y: center.y))
        return image.clampedToExtent().transformed(by: t).cropped(to: canvas)
    }

    /// Rotates and scales a layer (transparent outside it) about `p`.
    static func turned(_ image: CIImage, by angle: CGFloat, scale s: CGFloat = 1, around p: CGPoint) -> CIImage {
        let t = CGAffineTransform(translationX: -p.x, y: -p.y)
            .concatenating(CGAffineTransform(rotationAngle: angle))
            .concatenating(CGAffineTransform(scaleX: s, y: s))
            .concatenating(CGAffineTransform(translationX: p.x, y: p.y))
        return image.transformed(by: t)
    }

    static func translated(_ image: CIImage, x: CGFloat, y: CGFloat) -> CIImage {
        image.transformed(by: CGAffineTransform(translationX: x, y: y))
    }

    static func black() -> CIImage {
        CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: canvas)
    }

    /// Fills any gaps with black and trims to the canvas.
    static func finish(_ image: CIImage) -> CIImage {
        image.composited(over: black()).cropped(to: canvas)
    }

    // MARK: Blurs

    static func zoomBlur(_ image: CIImage, amount: Double) -> CIImage {
        guard amount > 0.5 else { return image }
        return image.clampedToExtent()
            .applyingFilter("CIZoomBlur", parameters: [
                "inputCenter": CIVector(x: center.x, y: center.y),
                "inputAmount": amount,
            ])
            .cropped(to: canvas)
    }

    static func motionBlur(_ image: CIImage, radius: Double, angle: Double) -> CIImage {
        guard radius > 0.5 else { return image }
        return image.clampedToExtent()
            .applyingFilter("CIMotionBlur", parameters: [
                "inputRadius": radius,
                "inputAngle": angle,
            ])
            .cropped(to: canvas)
    }

    static func gaussian(_ image: CIImage, sigma: Double) -> CIImage {
        guard sigma > 0.1 else { return image }
        return image.clampedToExtent().applyingGaussianBlur(sigma: sigma).cropped(to: image.extent)
    }

    // MARK: Colour

    /// out = in * gain + lift, per channel (rgb), alpha untouched.
    static func colorMatrix(_ image: CIImage, r: CGFloat, g: CGFloat, b: CGFloat, lift: CGFloat = 0) -> CIImage {
        image.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: r, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: g, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: b, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            "inputBiasVector": CIVector(x: lift, y: lift, z: lift, w: 0),
        ])
    }

    static func opacity(_ image: CIImage, _ alpha: Double) -> CIImage {
        if alpha >= 0.999 { return image }
        return image.applyingFilter("CIColorMatrix", parameters: [
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(max(0, alpha))),
        ])
    }

    /// Mixes the frame towards white by `amount` (0...1).
    static func flash(_ image: CIImage, amount: Double) -> CIImage {
        let a = CGFloat(clamp(amount))
        guard a > 0.001 else { return image }
        return colorMatrix(image, r: 1 - a, g: 1 - a, b: 1 - a, lift: a)
    }

    /// Mixes the frame towards black by `amount` (0...1).
    static func fadeToBlack(_ image: CIImage, amount: Double) -> CIImage {
        let k = CGFloat(1 - clamp(amount))
        guard k < 0.999 else { return image }
        return colorMatrix(image, r: k, g: k, b: k)
    }

    /// A warm glow that sweeps across the frame (film light leak), strongest mid-way.
    static func lightLeak(_ image: CIImage, progress p: Double) -> CIImage {
        let strength = sin(Double.pi * clamp(p))
        guard strength > 0.01 else { return image }
        let x = -200 + (width + 400) * CGFloat(easeInOut(p))
        let y = height * 0.62
        let glow = CIFilter(name: "CIRadialGradient", parameters: [
            "inputCenter": CIVector(x: x, y: y),
            "inputRadius0": 80.0,
            "inputRadius1": 900.0,
            "inputColor0": CIColor(red: 1.0 * strength, green: 0.55 * strength, blue: 0.2 * strength, alpha: 1),
            "inputColor1": CIColor(red: 0, green: 0, blue: 0, alpha: 1),
        ])?.outputImage?.cropped(to: canvas)
        guard let glow else { return image }
        let lifted = glow.applyingFilter("CIAdditionCompositing", parameters: ["inputBackgroundImage": image])
        return flash(lifted, amount: 0.12 * strength)
    }

    /// Red/blue channel split, the "glitch" look.
    static func rgbSplit(_ image: CIImage, offset: CGFloat) -> CIImage {
        guard offset > 0.5 else { return image }
        func channel(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CIImage {
            image.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: r, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: g, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: b, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            ])
        }
        let red = translated(channel(1, 0, 0), x: offset, y: 0)
        let green = channel(0, 1, 0)
        let blue = translated(channel(0, 0, 1), x: -offset, y: offset * 0.3)
        let rg = red.applyingFilter("CIAdditionCompositing", parameters: ["inputBackgroundImage": green])
        let rgb = blue.applyingFilter("CIAdditionCompositing", parameters: ["inputBackgroundImage": rg])
        return finish(rgb)
    }

    static func applyLook(_ look: Look, to image: CIImage, frame: Int) -> CIImage {
        var out = image
        switch look {
        case .natural:
            out = out.applyingFilter("CIVibrance", parameters: ["inputAmount": 0.25])
            out = out.applyingFilter("CIColorControls", parameters: [
                "inputContrast": 1.04, "inputSaturation": 1.03, "inputBrightness": 0.0,
            ])
        case .warm:
            // Gentle: cutting blue much further turns skies teal.
            out = colorMatrix(out, r: 1.05, g: 1.01, b: 0.965, lift: 0.008)
            out = out.applyingFilter("CIVibrance", parameters: ["inputAmount": 0.3])
            out = out.applyingFilter("CIColorControls", parameters: [
                "inputContrast": 1.07, "inputSaturation": 1.05, "inputBrightness": 0.0,
            ])
        case .film:
            out = out.applyingFilter("CIColorControls", parameters: [
                "inputContrast": 0.96, "inputSaturation": 0.85, "inputBrightness": 0.0,
            ])
            out = colorMatrix(out, r: 0.95, g: 0.93, b: 0.88, lift: 0.045)
            out = grain(out, frame: frame, strength: 0.05)
        case .mono:
            out = out.applyingFilter("CIColorControls", parameters: [
                "inputContrast": 1.12, "inputSaturation": 0.0, "inputBrightness": 0.0,
            ])
            out = grain(out, frame: frame, strength: 0.035)
        case .vivid:
            out = out.applyingFilter("CIVibrance", parameters: ["inputAmount": 0.55])
            out = out.applyingFilter("CIColorControls", parameters: [
                "inputContrast": 1.09, "inputSaturation": 1.12, "inputBrightness": 0.0,
            ])
        case .tealOrange:
            // Shadows towards teal, highlights towards orange (per-channel curves).
            out = out.applyingFilter("CIColorPolynomial", parameters: [
                "inputRedCoefficients": CIVector(x: -0.01, y: 0.95, z: 0.12, w: -0.04),
                "inputGreenCoefficients": CIVector(x: 0.012, y: 0.99, z: 0.0, w: -0.01),
                "inputBlueCoefficients": CIVector(x: 0.04, y: 1.02, z: -0.12, w: 0.0),
                "inputAlphaCoefficients": CIVector(x: 0, y: 1, z: 0, w: 0),
            ])
            out = out.applyingFilter("CIColorControls", parameters: [
                "inputContrast": 1.1, "inputSaturation": 1.08, "inputBrightness": -0.01,
            ])
        case .faded:
            out = out.applyingFilter("CIColorControls", parameters: [
                "inputContrast": 0.9, "inputSaturation": 0.78, "inputBrightness": 0.0,
            ])
            out = colorMatrix(out, r: 0.97, g: 0.94, b: 0.86, lift: 0.06)
            out = grain(out, frame: frame, strength: 0.045)
        case .moody:
            out = out.applyingFilter("CIColorControls", parameters: [
                "inputContrast": 1.14, "inputSaturation": 0.72, "inputBrightness": -0.03,
            ])
            out = colorMatrix(out, r: 0.95, g: 0.99, b: 1.04, lift: 0.0)
        }
        out = out.applyingFilter("CIVignetteEffect", parameters: [
            "inputCenter": CIVector(x: center.x, y: center.y),
            "inputRadius": 1150.0,
            "inputIntensity": 0.35,
            "inputFalloff": 0.6,
        ])
        return out.cropped(to: canvas)
    }

    private static func grain(_ image: CIImage, frame: Int, strength: CGFloat) -> CIImage {
        guard let noise = CIFilter(name: "CIRandomGenerator")?.outputImage else { return image }
        // Shift the noise every frame so the grain dances.
        let dx = CGFloat((frame * 7919) % 997)
        let dy = CGFloat((frame * 104729) % 991)
        let mono = noise
            .transformed(by: CGAffineTransform(translationX: dx, y: dy))
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: strength, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: strength, y: 0, z: 0, w: 0),
                "inputBVector": CIVector(x: strength, y: 0, z: 0, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputBiasVector": CIVector(x: -strength / 2, y: -strength / 2, z: -strength / 2, w: 0),
            ])
            .cropped(to: canvas)
        return mono.applyingFilter("CIAdditionCompositing", parameters: ["inputBackgroundImage": image])
    }
}
