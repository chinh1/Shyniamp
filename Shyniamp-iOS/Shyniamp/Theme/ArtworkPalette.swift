import SwiftUI
import UIKit

/// Mirrors Art.java palette extraction, chromeColors, discTint, discSeekColor, and tileColor.
enum ArtworkPalette {
    static let defaultBase = UIColor(red: 0x23/255.0, green: 0x23/255.0, blue: 0x2E/255.0, alpha: 1)

    static func extractBase(from image: UIImage?) -> UIColor {
        guard let image, let cg = image.cgImage else { return defaultBase }
        let sampleSize = 36
        guard let ctx = CGContext(
            data: nil,
            width: sampleSize,
            height: sampleSize,
            bitsPerComponent: 8,
            bytesPerRow: sampleSize * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return defaultBase }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: sampleSize, height: sampleSize))
        guard let ptr = ctx.data else { return defaultBase }
        let pixels = ptr.bindMemory(to: UInt8.self, capacity: sampleSize * sampleSize * 4)

        // Quantize into 16-level buckets per channel and score by Art.paletteBase formula:
        // 0.05 <= L <= 0.90 && S >= 0.15 -> max(S * population * (1 - |L - 0.5|))
        struct Bucket {
            var count: Int = 0
            var rSum: Double = 0
            var gSum: Double = 0
            var bSum: Double = 0
        }
        var buckets: [Int: Bucket] = [:]
        for i in stride(from: 0, to: sampleSize * sampleSize * 4, by: 4) {
            let a = pixels[i + 3]
            if a < 128 { continue }
            let r = Int(pixels[i])
            let g = Int(pixels[i + 1])
            let b = Int(pixels[i + 2])
            let key = ((r >> 4) << 8) | ((g >> 4) << 4) | (b >> 4)
            var bucket = buckets[key] ?? Bucket()
            bucket.count += 1
            bucket.rSum += Double(r) / 255.0
            bucket.gSum += Double(g) / 255.0
            bucket.bSum += Double(b) / 255.0
            buckets[key] = bucket
        }

        var bestScore: Double = -1
        var bestColor: UIColor?
        var domCount = 0
        var domColor: UIColor?

        for bucket in buckets.values {
            let c = Double(bucket.count)
            let r = bucket.rSum / c
            let g = bucket.gSum / c
            let b = bucket.bSum / c
            let color = UIColor(red: r, green: g, blue: b, alpha: 1)
            if bucket.count > domCount {
                domCount = bucket.count
                domColor = color
            }
            let hsl = rgbToHsl(r: r, g: g, b: b)
            guard hsl.l >= 0.05 && hsl.l <= 0.90 && hsl.s >= 0.15 else { continue }
            let score = hsl.s * c * (1.0 - abs(hsl.l - 0.5))
            if score > bestScore {
                bestScore = score
                bestColor = color
            }
        }
        return bestColor ?? domColor ?? defaultBase
    }

    static func chromeColors(from rawBase: UIColor, dark: Bool) -> (Color, Color, Color) {
        var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0, a: CGFloat = 0
        rawBase.getHue(&h, saturation: &s, brightness: &v, alpha: &a)
        let scaled = UIColor(hue: h, saturation: s * 0.85, brightness: v, alpha: 1)
        if dark {
            let top = capLuminance(blend(scaled, with: .white, fraction: 0.15), maxLum: 0.28)
            let mid = capLuminance(scaled, maxLum: 0.22)
            let bot = capLuminance(blend(scaled, with: .black, fraction: 0.62), maxLum: 0.16)
            return (Color(uiColor: top), Color(uiColor: mid), Color(uiColor: bot))
        } else {
            let top = floorLuminance(blend(scaled, with: .white, fraction: 0.55), minLum: 0.88)
            let mid = floorLuminance(blend(scaled, with: .white, fraction: 0.45), minLum: 0.82)
            let bot = floorLuminance(blend(scaled, with: .white, fraction: 0.35), minLum: 0.76)
            return (Color(uiColor: top), Color(uiColor: mid), Color(uiColor: bot))
        }
    }

    /// Computes a gentle overall average color across the artwork (great for monochrome/cream covers like Modern Times).
    static func extractAverageColor(from image: UIImage?) -> UIColor {
        guard let image, let cg = image.cgImage else { return defaultBase }
        let sampleSize = 18
        guard let ctx = CGContext(
            data: nil,
            width: sampleSize,
            height: sampleSize,
            bitsPerComponent: 8,
            bytesPerRow: sampleSize * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return defaultBase }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: sampleSize, height: sampleSize))
        guard let ptr = ctx.data else { return defaultBase }
        let pixels = ptr.bindMemory(to: UInt8.self, capacity: sampleSize * sampleSize * 4)
        var rSum: Double = 0, gSum: Double = 0, bSum: Double = 0, count: Double = 0
        for i in stride(from: 0, to: sampleSize * sampleSize * 4, by: 4) {
            if pixels[i + 3] < 128 { continue }
            rSum += Double(pixels[i]) / 255.0
            gSum += Double(pixels[i + 1]) / 255.0
            bSum += Double(pixels[i + 2]) / 255.0
            count += 1
        }
        guard count > 0 else { return defaultBase }
        return UIColor(red: rSum / count, green: gSum / count, blue: bSum / count, alpha: 1)
    }

    /// Full-bleed Apple Music-style album page wash preserving the artwork's true warmth and hue.
    static func albumPageColors(from image: UIImage?, dark: Bool) -> (Color, Color, Color) {
        let dom = extractBase(from: image)
        let avg = extractAverageColor(from: image)
        let mixed = blend(avg, with: dom, fraction: 0.52)
        var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0, a: CGFloat = 0
        mixed.getHue(&h, saturation: &s, brightness: &v, alpha: &a)

        if dark {
            let toned = UIColor(hue: h, saturation: min(0.68, max(0.18, s * 1.15)), brightness: max(0.32, min(0.68, v)), alpha: 1)
            let top = capLuminance(blend(toned, with: .black, fraction: 0.14), maxLum: 0.30)
            let mid = capLuminance(blend(toned, with: .black, fraction: 0.42), maxLum: 0.20)
            let bot = capLuminance(blend(toned, with: .black, fraction: 0.70), maxLum: 0.11)
            return (Color(uiColor: top), Color(uiColor: mid), Color(uiColor: bot))
        } else {
            let boosted = UIColor(hue: h, saturation: min(0.46, max(0.08, s * 1.18)), brightness: max(0.84, min(0.97, v)), alpha: 1)
            let top = floorLuminance(blend(boosted, with: .white, fraction: 0.20), minLum: 0.79)
            let mid = floorLuminance(blend(boosted, with: .white, fraction: 0.38), minLum: 0.85)
            let bot = floorLuminance(blend(boosted, with: .white, fraction: 0.62), minLum: 0.90)
            return (Color(uiColor: top), Color(uiColor: mid), Color(uiColor: bot))
        }
    }

    static func tileColor(for seed: String) -> Color {
        var hash: Int32 = 0
        for scalar in seed.unicodeScalars {
            hash = hash &* 31 &+ Int32(scalar.value)
        }
        let hue = CGFloat(abs(Int(hash)) % 360) / 360.0
        let raw = UIColor(hue: hue, saturation: 0.38, brightness: 0.74, alpha: 1)
        return Color(uiColor: capLuminance(raw, maxLum: 0.30))
    }

    static func tileInitial(for title: String) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let ch = trimmed.first else { return "♪" }
        return String(ch).uppercased()
    }

    // MARK: Color Math Helpers

    private static func blend(_ a: UIColor, with b: UIColor, fraction: CGFloat) -> UIColor {
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        a.getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        b.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        let t = max(0, min(1, fraction))
        return UIColor(
            red: r1 + (r2 - r1) * t,
            green: g1 + (g2 - g1) * t,
            blue: b1 + (b2 - b1) * t,
            alpha: 1
        )
    }

    private static func luminance(_ c: UIColor) -> Double {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getRed(&r, green: &g, blue: &b, alpha: &a)
        return 0.2126 * Double(r) + 0.7152 * Double(g) + 0.0722 * Double(b)
    }

    private static func capLuminance(_ c: UIColor, maxLum: Double) -> UIColor {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getRed(&r, green: &g, blue: &b, alpha: &a)
        let lum = 0.2126 * Double(r) + 0.7152 * Double(g) + 0.0722 * Double(b)
        guard lum > maxLum, lum > 0 else { return c }
        let s = CGFloat(maxLum / lum)
        return UIColor(red: r * s, green: g * s, blue: b * s, alpha: 1)
    }

    private static func floorLuminance(_ c: UIColor, minLum: Double) -> UIColor {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getRed(&r, green: &g, blue: &b, alpha: &a)
        let lum = 0.2126 * Double(r) + 0.7152 * Double(g) + 0.0722 * Double(b)
        guard lum < minLum else { return c }
        let need = CGFloat((minLum - lum) / max(1.0 - lum, 0.001))
        return blend(c, with: .white, fraction: need)
    }

    private static func rgbToHsl(r: Double, g: Double, b: Double) -> (h: Double, s: Double, l: Double) {
        let maxC = max(r, max(g, b))
        let minC = min(r, min(g, b))
        let l = (maxC + minC) / 2.0
        guard maxC != minC else { return (0, 0, l) }
        let d = maxC - minC
        let s = l > 0.5 ? d / (2.0 - maxC - minC) : d / (maxC + minC)
        var h: Double
        if maxC == r { h = (g - b) / d + (g < b ? 6 : 0) }
        else if maxC == g { h = (b - r) / d + 2 }
        else { h = (r - g) / d + 4 }
        h /= 6.0
        return (h, s, l)
    }
}
